param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'connect', 'disconnect')]
    [string]$Action
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

# 常见安装路径，按顺序探测
$exeCandidates = @(
    'C:\Program Files (x86)\Sangfor\SSL\EasyConnect\EasyConnect.exe',
    'C:\Program Files\Sangfor\SSL\EasyConnect\EasyConnect.exe'
)

function Find-EasyConnectExe {
    foreach ($candidate in $exeCandidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    # 从卸载注册表反查
    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($entry in (Get-ItemProperty $roots -ErrorAction SilentlyContinue)) {
        if ($entry.DisplayName -match 'EasyConnect' -and $entry.UninstallString) {
            $dir = Split-Path -Parent $entry.UninstallString
            $exe = Join-Path $dir 'EasyConnect.exe'
            if (Test-Path -LiteralPath $exe) { return $exe }
        }
    }
    return $null
}

# 判断已连接：Sangfor 虚拟网卡拿到 IPv4 地址是最强信号
function Get-VpnInfo {
    $result = [ordered]@{
        installed = $false
        running   = $false
        connected = $false
        exe       = $null
        adapter   = $null
        ip        = $null
        windows   = @()
        reason    = ''
    }
    $exe = Find-EasyConnectExe
    if (-not $exe) {
        $result.reason = '未找到 EasyConnect 安装'
        return [pscustomobject]$result
    }
    $result.installed = $true
    $result.exe = $exe

    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
    $result.running = $procs.Count -gt 0

    $windows = @()
    foreach ($p in $procs) {
        if ($p.MainWindowTitle) { $windows += $p.MainWindowTitle }
    }
    $result.windows = $windows

    # Sangfor 虚拟网卡：名称/描述含 Sangfor、SSL、VPN、EasyConnect、Sangfor SSL VPN Adapter 等
    $adapterPattern = 'Sangfor|SSL|VPN|EasyConnect|深信服|Sangfor Secure|SVPN|TAP|Sangfor.*Adapter'
    $adapters = @()
    try {
        $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -match $adapterPattern -or
            $_.InterfaceDescription -match $adapterPattern
        })
    } catch { }

    foreach ($adapter in $adapters) {
        if ($adapter.Status -ne 'Up') { continue }
        $ips = @()
        try {
            $ips = @(Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notmatch '^169\.254' } |
                Select-Object -ExpandProperty IPAddress)
        } catch { }
        if ($ips.Count -gt 0) {
            $result.connected = $true
            $result.adapter = $adapter.Name
            $result.ip = $ips[0]
            $result.reason = '虚拟网卡已获取 IP'
            break
        }
    }

    # 兜底：窗口标题里出现"已连接/连接成功/断开"等字样
    if (-not $result.connected) {
        foreach ($title in $windows) {
            if ($title -match '已连接|连接成功|连接中|SSL VPN|资源列表') {
                $result.connected = $true
                $result.reason = '窗口标题显示已连接'
                break
            }
        }
    }
    if (-not $result.reason) {
        $result.reason = if ($result.running) { '客户端已运行，未检测到连接' } else { '客户端未运行' }
    }
    return [pscustomobject]$result
}

# 向进程拥有的所有顶层窗口发送 WM_CLOSE（正常退出，不触发守护进程自动拉起）
function Send-WmCloseToProcess {
    param([Parameter(Mandatory = $true)][int]$ProcessId)

    if (-not ('EcWin32' -as [type])) {
        Add-Type -Namespace EcWin32 -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, System.IntPtr lParam);
public delegate bool EnumWindowsProc(System.IntPtr hWnd, System.IntPtr lParam);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr hWnd, out uint processId);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PostMessage(System.IntPtr hWnd, uint msg, System.IntPtr wParam, System.IntPtr lParam);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr hWnd);
'@ -ErrorAction SilentlyContinue
    }
    $sent = 0
    try {
        $callback = [EcWin32.Native+EnumWindowsProc]{
            param($hWnd, $lParam)
            $pidOfWindow = [uint32]0
            [EcWin32.Native]::GetWindowThreadProcessId($hWnd, [ref]$pidOfWindow) | Out-Null
            if ($pidOfWindow -eq [uint32]$ProcessId) {
                [EcWin32.Native]::PostMessage($hWnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                $script:sentCount++
            }
            return $true
        }
        $script:sentCount = 0
        [EcWin32.Native]::EnumWindows($callback, [IntPtr]::Zero) | Out-Null
        $sent = $script:sentCount
    } catch { }
    return $sent
}

# 加载 UI Automation 程序集，返回主窗口的 AutomationElement
function Get-MainWindowElement {
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -match 'EasyConnect' -and $_.MainWindowHandle -ne 0
    })
    if ($procs.Count -eq 0) { return $null }
    Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
    Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue
    try {
        return [System.Windows.Automation.AutomationElement]::FromHandle($procs[0].MainWindowHandle)
    } catch { return $null }
}

# 在窗口里按名称查找按钮并调用 Invoke（对 CEF/Electron 自绘窗口也尝试）
function Invoke-ButtonByName {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [string[]]$Names
    )
    $condition = [System.Windows.Automation.Condition]::TrueCondition
    $all = $Window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)
    foreach ($element in $all) {
        try {
            $name = $element.Current.Name
            $controlType = $element.Current.ControlType.ProgrammaticName
            if ($controlType -notmatch 'Button|Hyperlink|MenuItem') { continue }
            foreach ($wanted in $Names) {
                if ($name -and $name -match $wanted) {
                    $invoke = $element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                    if ($invoke) {
                        $invoke.Invoke()
                        return "已点击：$name"
                    }
                }
            }
        } catch { }
    }
    return $null
}

# 激活窗口
function Activate-Window {
    param($Window)
    try { $Window.SetFocus() } catch { }
    Add-Type -Namespace Native -Name Win32 -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr hWnd);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@ -ErrorAction SilentlyContinue
    try {
        $handle = [IntPtr]$Window.Current.NativeWindowHandle
        [Native.Win32]::ShowWindow($handle, 9) | Out-Null
        [Native.Win32]::SetForegroundWindow($handle) | Out-Null
    } catch { }
}

function Wait-ForWindow {
    param([int]$TimeoutSec = 20)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $el = Get-MainWindowElement
        if ($el) { return $el }
        Start-Sleep -Milliseconds 500
    }
    return $null
}

function Wait-ForState {
    param([bool]$Connected, [int]$TimeoutSec = 60)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $info = Get-VpnInfo
        if ($info.connected -eq $Connected) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Write-Result {
    param([bool]$Ok, [string]$Message, $State)
    $payload = [ordered]@{
        ok      = $Ok
        message = $Message
        state   = $State
    }
    $payload | ConvertTo-Json -Depth 6 -Compress
}

try {
    switch ($Action) {
        'status' {
            $info = Get-VpnInfo
            Write-Result -Ok $true -Message $info.reason -State $info
        }
        'connect' {
            $exe = Find-EasyConnectExe
            if (-not $exe) {
                Write-Result -Ok $false -Message '未找到 EasyConnect 安装，请确认已安装客户端' -State (Get-VpnInfo)
                break
            }
            $info = Get-VpnInfo
            if ($info.connected) {
                Write-Result -Ok $true -Message '已经处于连接状态' -State $info
                break
            }
            $window = Get-MainWindowElement
            if (-not $window) {
                Start-Process -FilePath $exe | Out-Null
                $window = Wait-ForWindow -TimeoutSec 20
            }
            if (-not $window) {
                Write-Result -Ok $false -Message '客户端窗口未出现，请手动打开 EasyConnect 后重试' -State (Get-VpnInfo)
                break
            }
            Activate-Window -Window $window
            Start-Sleep -Milliseconds 800
            # 记住密码后，点击"连接"
            $clicked = Invoke-ButtonByName -Window $window -Names @('^连接$', '连接VPN', '立即连接', '^登录$', '^connect$')
            if (-not $clicked) {
                # 回车兜底：很多客户端默认焦点在连接按钮
                Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
                [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
                $clicked = '已按回车（默认连接）'
            }
            $ok = Wait-ForState -Connected $true -TimeoutSec 60
            if ($ok) {
                Write-Result -Ok $true -Message "连接成功（$clicked）" -State (Get-VpnInfo)
            } else {
                Write-Result -Ok $false -Message "已发送连接操作（$clicked），但 60 秒内未检测到连接成功，可能需要在客户端完成验证" -State (Get-VpnInfo)
            }
        }
        'disconnect' {
            $info = Get-VpnInfo
            if (-not $info.connected -and -not $info.running) {
                Write-Result -Ok $true -Message '当前未连接' -State $info
                break
            }
            # EasyConnect 常驻系统托盘，用户的退出方式是托盘右键 -> 退出（正常退出）。
            # 关键：必须用优雅关闭（WM_CLOSE），不能强杀进程——强杀会被守护服务检测到并自动拉起。
            $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
            if ($procs.Count -eq 0) {
                Write-Result -Ok $true -Message 'EasyConnect 未运行' -State (Get-VpnInfo)
                break
            }
            $steps = @()

            # 第一轮：给每个进程的所有顶层窗口发 WM_CLOSE（包括隐藏的托盘窗口）
            foreach ($p in $procs) {
                $n = Send-WmCloseToProcess -ProcessId $p.Id
                if ($n -gt 0) { $steps += "通知客户端退出($($p.Id))" }
                try { if ($p.MainWindowHandle -ne 0 -and $p.CloseMainWindow()) { $steps += '关闭主窗口' } } catch { }
            }

            # 等待进程自己正常退出（给守护服务时间识别为"正常退出"，不会重新拉起）
            $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline) {
                $alive = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
                if ($alive.Count -eq 0) { break }
                Start-Sleep -Milliseconds 500
            }

            $remaining = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
            if ($remaining.Count -gt 0) {
                # 优雅关闭没能让它退出：用 taskkill 不带 /F，同样发 WM_CLOSE（仍属正常退出路径）
                foreach ($p in $remaining) {
                    try {
                        & taskkill.exe /PID $p.Id 2>&1 | Out-Null
                        $steps += "请求退出($($p.Id))"
                    } catch { }
                }
                Start-Sleep -Seconds 3
                $remaining = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
            }

            if ($remaining.Count -gt 0) {
                Write-Result -Ok $false -Message '客户端没有响应退出请求。请在系统托盘图标上右键 -> 退出（这样守护服务不会重新拉起）' -State (Get-VpnInfo)
                break
            }

            # 确认没有在 5 秒内被守护服务重新拉起
            Start-Sleep -Seconds 5
            $restarted = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'EasyConnect' })
            if ($restarted.Count -gt 0) {
                Write-Result -Ok $false -Message '客户端退出后被守护服务自动拉起了。这通常是客户端自身的"断线重连"设置导致，请在客户端设置里关闭自动重连后重试' -State (Get-VpnInfo)
                break
            }

            $ok = Wait-ForState -Connected $false -TimeoutSec 30
            if ($ok) {
                Write-Result -Ok $true -Message "已正常退出 EasyConnect（$($steps -join '、')），连接已断开" -State (Get-VpnInfo)
            } else {
                Write-Result -Ok $true -Message "已正常退出 EasyConnect（$($steps -join '、')），虚拟网卡可能还在释放，请稍候确认" -State (Get-VpnInfo)
            }
        }
    }
} catch {
    # 异常可能来自探测函数本身，catch 里不再调用探测逻辑，避免二次抛错
    $fallback = [ordered]@{
        installed = $false
        running   = $false
        connected = $false
        exe       = $null
        adapter   = $null
        ip        = $null
        windows   = @()
        reason    = '状态读取失败'
    }
    Write-Result -Ok $false -Message ("操作失败：$($_.Exception.Message)") -State $fallback
}
