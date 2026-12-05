# 贡献指南

感谢你愿意改进 EasyConnect 管理器。本文说明提 Issue 和 PR 的约定。

## 提 Issue 之前

先确认这几件事，能省掉一轮往返：

1. 你用的是 **Windows**，且已安装深信服 EasyConnect 客户端。
2. 在 EasyConnect 里保存了服务器地址与账号，并勾选了「记住密码」。
3. 重启过一次 DSH，确认插件确实加载了。

## 报告问题

请用 [Bug 反馈](https://github.com/911638091/dsh-easyconnect-manager/issues/new?template=bug_report.yml) 模板，并尽量带上：

- DSH 版本（`dsh --version`）
- Windows 版本
- EasyConnect 客户端版本
- 你期望的结果、实际的结果
- 复现步骤
- **脚本的实际输出**：这是定位问题的关键，请在 PowerShell 里手动跑一次，把输出贴上来

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\easyconnect.ps1 -Action status
```

把 `status` 换成 `connect` 或 `disconnect` 可以单独测这两个动作。输出是 JSON，里面包含 `installed`、`running`、`connected`、`adapter`、`ip`、`windows`、`reason` 等字段。

> 贴日志前请先删掉公司名、内网 IP、服务器地址等敏感信息。

## 提 Pull Request

1. **先开 Issue 对齐方向**，尤其是新增功能或行为变更——避免写完发现方向不对。
2. 从 `main` 拉分支，分支名说明意图：`fix/adapter-detection`、`feat/cli-action`。
3. 保持提交小而聚焦，一次提交解决一件事。
4. 提交信息用中文或英文都行，但要说清「改了什么、为什么」。

### 代码约定

- **纯 JavaScript，无构建步骤**。不要引入 TypeScript 编译或打包流程——插件的卖点之一就是装完即用。
- **零运行时依赖**。`index.js` / `client.js` 只用 Node 内置模块和宿主注入的 `ctx`。新增 `dependencies` 需要充分理由。
- **注册走 `ctx.effect()`**。任何通过 `ctx` 注册的东西（路由、插槽、定时器）都要能被自动清理。
- **PowerShell 脚本保持单文件可独立运行**。用户可以脱离 DSH 直接调它调试，别把逻辑拆到需要额外加载的模块里。
- **文件末尾保留且仅保留一个换行**。
- 注释和文档用**中文**；面向国际读者的部分同时补英文。

### 改 PowerShell 脚本时特别注意

- 断开路径**绝不能**用 `taskkill /F` 或 `Stop-Process -Force`。强杀会让守护服务立刻重新拉起客户端，这是本插件最核心的踩坑点，见 README 的「断开流程」。
- 新增网卡关键词时，注意别把物理网卡或 WSL/Hyper-V 虚拟网卡误匹配进去。
- 所有异常都要兜住并返回 `{ ok: false, message: ... }`，绝不能抛到宿主导致 500。

### 提交前自测

至少跑通这三条，确认返回的 JSON 合理：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\easyconnect.ps1 -Action status
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\easyconnect.ps1 -Action connect
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\easyconnect.ps1 -Action disconnect
```

再在 DSH 里实际点一遍侧栏按钮。

## 许可证

提交的代码默认按 [MIT](./LICENSE) 授权。
