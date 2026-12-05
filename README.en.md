# EasyConnect Manager

English | [简体中文](./README.md)

A [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) plugin that manages the local **Sangfor EasyConnect VPN** client.

Minimal footprint: a small action row sits **above** the account/settings area at the sidebar foot. One click connects or disconnects the VPN — no sidebar icon, no center panel.

![Sidebar placement](./docs/sidebar.svg)

Wide sidebars show "VPN connected / Connect VPN" text with a status dot; narrow sidebars keep only the dot.

## Features

- **Out of the way**: a single row above the sidebar footer account area. Wide sidebars show text + a status dot; narrow sidebars show only the dot.
- **One-click toggle**: green dot means connected (click to disconnect); gray means disconnected (click to connect).
- **Self-updating**: polls every 10 seconds; operation results appear as a short hint on the button.
- **Graceful disconnect**: uses the normal Windows exit path (`WM_CLOSE` / non-forced `taskkill`) so the Sangfor daemon does not auto-restart the client. This is deliberate — force-killing the process makes the daemon relaunch it immediately, which looks like "it won't disconnect".
- **Zero dependencies**: no `node_modules`. Only Node built-ins, PowerShell, and Windows UI Automation.

## Requirements

| Item | Requirement |
| --- | --- |
| OS | **Windows only** (PowerShell + UI Automation) |
| DSH | `>=0.2.0` |
| Client | Sangfor EasyConnect installed |
| Setup | Server address and account saved in EasyConnect, with **Remember password** enabled |

If the server demands an SMS code or hardware key on first connect, complete that once in the EasyConnect window; after that, the saved password makes one-click connect work.

## Installation

### From GitHub (recommended)

```sh
dsh plugin --profile <profile> add github:911638091/dsh-easyconnect-manager
```

Replace `<profile>` with your profile name, e.g. `desktop`. Then start:

```sh
dsh --profile <profile>
```

> This plugin is plain JavaScript with no TypeScript build step, so you do **not** need to grant `allowBuilds` permission for the git dependency.

### Link a local checkout

```sh
git clone https://github.com/911638091/dsh-easyconnect-manager.git
dsh plugin --profile <profile> add ./dsh-easyconnect-manager
```

### Try it with a patch overlay (no install)

```yaml
# my-overlay.yml
- insert:
    - id: easyconnect-manager
      name: '/absolute/path/to/dsh-easyconnect-manager/index.js'
```

```sh
dsh web --patch ./my-overlay.yml
```

### Uninstall

```sh
dsh plugin --profile <profile> remove dsh-easyconnect-manager
```

## How it works

Three parts, each with one job:

```
┌──────────────────────┐   POST /__easyconnect__   ┌───────────────────────┐
│  client.js           │ ────────────────────────► │  index.js (host half) │
│  sidebar button      │ ◄──────────────────────── │  same-origin route    │
│  React, 10s polling  │        JSON result        │  parse → run script   │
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

1. **Host half (`index.js`)** registers a same-origin local route `/__easyconnect__` and reuses DSH's own connection trust checks (`ctx.connection.requestRejection`, covering DNS-rebinding protection and the login cookie). It accepts only `POST` with `application/json`.
2. **Client half (`client.js`)** mounts the button via `ctx.slots.register('sidebar.footer.action', ...)` and calls the route with `fetch`.
3. **Control script (`scripts/easyconnect.ps1`)** does the actual work.

### Connection detection

Ordered by confidence:

1. **The virtual adapter has an IPv4 address** — the strongest signal. Matches adapters whose name or description contains `Sangfor` / `SSL` / `VPN` / `EasyConnect` / `深信服` / `TAP`, excluding `169.254.*` link-local addresses.
2. **Window title** contains markers such as `已连接` / `连接成功` / `资源列表` / `SSL VPN` (fallback).

### Connect flow

Detect the client → `Start-Process` it if not running → wait up to 20s for the main window → activate it → click the "connect/login" button by name via UI Automation → if no button is found, send an Enter key (most clients focus the connect button) → wait up to 60s for the connected state.

### Disconnect flow

Send `WM_CLOSE` to **all** top-level windows of the process (including hidden tray windows) → wait 10s for a clean self-exit → if still alive, run `taskkill` **without `/F`** (still just a close message) → observe for another 5s to confirm the daemon did not relaunch the client.

The caution is the point: EasyConnect lives in the system tray, and its daemon distinguishes "normal exit" from "force-killed". Force-killing triggers an auto-restart, so the script deliberately avoids `taskkill /F`.

## Known limitations

- **Windows only.** PowerShell and Windows UI Automation are hard dependencies.
- **Adapter name matching is keyword-based.** If your organization's client uses an unusual adapter name without those keywords, status may be wrong — adjust `$adapterPattern` in the script.
- **Auto-clicking depends on button text.** With a different client language or a heavily redesigned UI, the named button is not found and the script falls back to an Enter keypress; if that fails too, it tells you to click manually.
- **Second-factor auth needs a human.** SMS codes and hardware keys cannot be automated.
- **Relaunch after exit.** If the client has "auto-reconnect on disconnect" enabled internally, it may come back after a clean exit. The script explicitly asks you to turn that option off.

## Security notes

- The plugin **stores and transmits no credentials**. Everything stays inside the EasyConnect client (via "remember password").
- The local route reuses DSH's connection trust checks and enforces `Content-Type: application/json` to block cross-site form submissions.
- Request bodies are capped at 16 KB; script execution times out at 120s.
- Note that the plugin **runs PowerShell to start and stop processes on your machine**. Only install it from sources you trust.

## Project layout

```
dsh-easyconnect-manager/
├── index.js                 # host half: /__easyconnect__ route
├── client.js                # client half: sidebar footer button
├── cordis.patch.yml         # bundle patch: inserts the plugin row
├── scripts/
│   └── easyconnect.ps1      # control script: status / connect / disconnect
├── locale/
│   ├── zh.json              # Chinese title and description
│   └── en.json              # English title and description
├── icon.svg                 # plugin icon
├── docs/
│   └── sidebar.svg          # sidebar placement diagram
├── .github/
│   └── ISSUE_TEMPLATE/      # issue templates
├── package.json
├── README.md
├── README.en.md
├── CONTRIBUTING.md
├── LICENSE
└── .gitignore
```

## FAQ

**The button is gray and says "not installed"?**

The script could not find the client. It checks two common install paths, then falls back to the uninstall registry. If yours lives elsewhere, add the path to `$exeCandidates` at the top of `scripts/easyconnect.ps1`.

**Clicking connect does nothing, with "client window did not appear"?**

The client was slow to start or was blocked by security software. Open EasyConnect manually, then click the button again.

**The client comes back after disconnecting?**

"Auto-reconnect on disconnect" or a startup daemon is enabled. Turn auto-reconnect off in EasyConnect's settings.

**It says disconnected, but I am connected?**

Adapter name mismatch. Check the actual Sangfor adapter name under Network Connections and add the keyword to `$adapterPattern`.

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](./CONTRIBUTING.md).

## License

[MIT](./LICENSE) © 2026 miao

This project is not affiliated with, endorsed by, or supported by Sangfor Technologies. EasyConnect is a trademark of its respective owner.
