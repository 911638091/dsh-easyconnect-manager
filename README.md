# EasyConnect 管理器

[English](./README.en.md) | 简体中文

一个用于管理本机深信服 **EasyConnect VPN** 的 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 插件。

集成方式极简：在左下角账户（设置）**上方**放一个小操作栏，点一下即可连接 / 断开 VPN，不占用侧边栏图标，也不占中间面板。

![侧栏位置示意图](./docs/sidebar.svg)

宽侧栏显示「VPN 已连接 / 一键连接 VPN」文字加状态点，窄侧栏只保留状态点。

## 特性

- **不占地方**：只在侧栏底部账户区上方加一行，宽侧栏显示文字 + 状态点，窄侧栏只留状态点。
- **一键切换**：绿点代表已连接，点一下断开；灰点代表未连接，点一下连接。
- **状态自更新**：每 10 秒轮询一次，操作结果以短提示显示在按钮上。
- **优雅断开**：走 Windows 正常退出流程（`WM_CLOSE` / 非强制 `taskkill`），不会触发深信服守护服务的自动拉起。这一点是刻意的——强杀进程会导致守护服务立刻把客户端重新拉起，看起来像"断不开"。
- **零依赖**：不需要 `node_modules`，只用 Node 内置模块、PowerShell 和 Windows UI Automation。

## 环境要求

| 项目 | 要求 |
| --- | --- |
| 操作系统 | **仅 Windows**（依赖 PowerShell 与 UI Automation） |
| DSH | `>=0.2.0` |
| 客户端 | 已安装深信服 EasyConnect 客户端 |
| 前置设置 | 在 EasyConnect 里保存好服务器地址与账号，并勾选「记住密码」 |

首次连接时，如果服务器要求短信验证码、硬件 Key 等二次验证，需要你在 EasyConnect 客户端窗口里手动完成一次，之后靠「记住密码」就能一键直连。

## 安装

### 方式一：从 GitHub 安装（推荐）

```sh
dsh plugin --profile <profile> add github:911638091/dsh-easyconnect-manager
```

`<profile>` 换成你自己的 profile 名，例如 `desktop`。装完启动：

```sh
dsh --profile <profile>
```

> 本插件是纯 JavaScript，没有 TypeScript 构建步骤，因此**不需要**为 git 依赖授予 `allowBuilds` 构建权限。

### 方式二：本地目录链接

```sh
git clone https://github.com/911638091/dsh-easyconnect-manager.git
dsh plugin --profile <profile> add ./dsh-easyconnect-manager
```

### 方式三：开发时用 patch 覆盖层（不安装）

不想装进 profile、只想临时试一下：

```yaml
# my-overlay.yml
- insert:
    - id: easyconnect-manager
      name: '/absolute/path/to/dsh-easyconnect-manager/index.js'
```

```sh
dsh web --patch ./my-overlay.yml
```

### 卸载

```sh
dsh plugin --profile <profile> remove dsh-easyconnect-manager
```

## 工作原理

插件由三部分组成，各管一段：

```
┌──────────────────────┐   POST /__easyconnect__   ┌───────────────────────┐
│  client.js           │ ────────────────────────► │  index.js (Host 半)   │
│  侧栏按钮            │ ◄──────────────────────── │  同源本地路由         │
│  React，10s 轮询     │        JSON 结果          │  解析请求 → 执行脚本  │
└──────────────────────┘                           └───────────┬───────────┘
                                                               │
                                                  execFile powershell.exe
                                                               ▼
                                                   ┌───────────────────────┐
                                                   │ scripts/easyconnect.ps1│
                                                   │ status/connect/       │
                                                   │ disconnect            │
                                                   └───────────────────────┘
```

1. **Host 半（`index.js`）** 注册一个同源本地路由 `/__easyconnect__`，复用 DSH 自身的连接信任检查（`ctx.connection.requestRejection`，兼顾 DNS 重绑定防护与登录 cookie），只接受 `POST` + `application/json`。
2. **Client 半（`client.js`）** 通过 `ctx.slots.register('sidebar.footer.action', ...)` 把按钮挂到侧栏底部，用 `fetch` 调用上面的路由。
3. **控制脚本（`scripts/easyconnect.ps1`）** 负责实际动作。

### 连接判定

按可信度从高到低：

1. **虚拟网卡拿到了 IPv4 地址**——最强信号。匹配名称或描述含 `Sangfor` / `SSL` / `VPN` / `EasyConnect` / `深信服` / `TAP` 等关键词的网卡，且排除 `169.254.*` 链路本地地址。
2. **窗口标题**里出现「已连接 / 连接成功 / 资源列表 / SSL VPN」等字样（兜底）。

### 连接流程

探测客户端 → 没运行就 `Start-Process` 启动 → 等主窗口出现（最多 20s）→ 激活窗口 → 用 UI Automation 按名称点「连接 / 登录」按钮 → 没找到按钮就发一个回车（多数客户端默认焦点在连接键）→ 等待状态变为已连接（最多 60s）。

### 断开流程

给进程的**所有**顶层窗口（包括隐藏的托盘窗口）发 `WM_CLOSE` → 等 10s 让进程自己正常退出 → 还没退就走 `taskkill`（**不带 `/F`**，仍然只是发关闭消息）→ 再观察 5s，确认守护服务没有把客户端重新拉起。

之所以如此谨慎：EasyConnect 常驻系统托盘，它的守护服务会区分"正常退出"与"被强杀"。强杀会触发自动重启，所以脚本刻意避开 `taskkill /F`。

## 已知限制

- **只支持 Windows**。PowerShell 与 Windows UI Automation 是硬依赖，macOS / Linux 无法运行。
- **网卡名称依赖关键词匹配**。如果贵单位的客户端用了不含上述关键词的特殊网卡名，状态会显示不准——改脚本里的 `$adapterPattern` 即可。
- **自动点击依赖按钮文本**。客户端语言或界面版本差异较大时，按名称找不到按钮会退化为发回车；再失败就给出提示，请手动点击。
- **二次验证需人工介入**。短信验证码、硬件 Key 之类没法自动完成。
- **退出被拉起**。若客户端内部开了「断线自动重连」，正常退出后仍可能被重新拉起，脚本会明确提示你在客户端设置里关掉该选项。

## 安全说明

- 插件本身**不存储、不传输任何账号密码**，凭据全部由 EasyConnect 客户端自己保管（依赖「记住密码」）。
- 本地路由复用 DSH 的连接信任检查，并强制校验 `Content-Type: application/json`，避免跨站表单提交。
- 请求体上限 16 KB，脚本执行超时 120s。
- 但请注意：**插件会调用 PowerShell 启动和关闭你机器上的进程**，请只从你信任的来源安装。

## 项目结构

```
dsh-easyconnect-manager/
├── index.js                 # Host 半：注册 /__easyconnect__ 路由
├── client.js                # Client 半：侧栏底部按钮
├── cordis.patch.yml         # 组合包 patch：向 profile 插入插件行
├── scripts/
│   └── easyconnect.ps1      # 控制脚本：status / connect / disconnect
├── locale/
│   ├── zh.json              # 中文标题与描述
│   └── en.json              # 英文标题与描述
├── icon.svg                 # 插件图标
├── docs/
│   └── sidebar.svg          # 侧栏位置示意图
├── .github/
│   └── ISSUE_TEMPLATE/      # Issue 模板
├── package.json
├── README.md
├── README.en.md
├── CONTRIBUTING.md
├── LICENSE
└── .gitignore
```

## 常见问题

**Q：按钮是灰的，显示「未安装 EasyConnect」？**

脚本没找到客户端。它会先查两个常见安装路径，再从卸载注册表反查。如果你的安装位置特殊，把路径加到 `scripts/easyconnect.ps1` 顶部的 `$exeCandidates` 数组里。

**Q：点连接没反应，提示「客户端窗口未出现」？**

客户端启动较慢或被安全软件拦了。手动打开 EasyConnect 后再点按钮即可。

**Q：断开后客户端又自己起来了？**

客户端里开了「断线自动重连」或「开机自启 + 守护」。到 EasyConnect 设置里关掉自动重连。

**Q：状态显示未连接，但我明明连着？**

网卡名不匹配。打开「网络连接」看一眼 Sangfor 虚拟网卡的实际名称，把关键词补进 `$adapterPattern`。

## 贡献

欢迎提 Issue 和 PR，详见 [CONTRIBUTING.md](./CONTRIBUTING.md)。

## 许可证

[MIT](./LICENSE) © 2026 miao

本项目与深信服科技（Sangfor Technologies）无任何关联，也未获得其官方支持或认可。EasyConnect 是其各自的商标。
