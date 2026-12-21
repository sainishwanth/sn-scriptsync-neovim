# sn-scriptsync-neovim (nowsync.nvim)

Edit ServiceNow scripts in Neovim with [SN Utils](https://snutils.com). It works like SN Utils'
VS Code ScriptSync extension:

- Click the ScriptSync icon next to a script field in ServiceNow and the script opens in Neovim.
- Save with `:w` and the script is written back to the instance.
- Get completion for GlideRecord, `gs`, GlideDateTime, `current` and other ServiceNow APIs.

The plugin is a thin Neovim front end for SN Utils' official CLI,
[`@snutils/snu`](https://www.npmjs.com/package/@snutils/snu). The CLI talks to the SN Utils browser
extension, which uses your existing browser session (SSO/MFA included), so no credentials are
stored anywhere.

```
ServiceNow tab --(SN Utils helper tab, ws://127.0.0.1:1978)--> snu bridge --> files --> Neovim
Neovim :w --> snu record update --> helper tab --> ServiceNow REST (your session)
```

## Requirements

| What | Why |
|---|---|
| Neovim 0.10+ | the plugin |
| Node.js 20+ | runs `snu`, the SN Utils CLI and bridge |
| SN Utils browser extension | Chrome, Edge, Firefox or Safari: <https://snutils.com/install> |
| `snu` (recommended) | `npm install -g @snutils/snu`; without it the plugin falls back to `npx -y @snutils/snu@latest`, which is slower |

Run `:checkhealth nowsync` to check all of these.

## Install

lazy.nvim:

```lua
{
  "sainishwanth/sn-scriptsync-neovim",
  main = "nowsync",
  lazy = false, -- small; must register its :w hook before the first save
  opts = {
    -- root = "~/Documents/sn-scriptsync",
  },
}
```

Any other plugin manager: add the repo, then call `require("nowsync").setup({})`.

## First-time setup

1. `npm install -g @snutils/snu`
2. In the SN Utils extension popup, open Settings and enable **sn-scriptsync buttons**.
3. Start Neovim. The plugin starts the bridge (`snu serve --detach`) in your workspace folder.
4. On your instance, type `/token` in the SN Utils slash command box. This opens the helper tab;
   keep it open.
5. Open any script record and click the ScriptSync (save) icon next to the field. The file opens
   in Neovim. Edit it and save with `:w`.
6. Optional, for ServiceNow API completion: `:NowSync types`, then set up a JS language server
   (vtsls or ts_ls; LazyVim's `lang.typescript` extra works as is).

## Commands

| Command | Action |
|---|---|
| `:NowSync push` | push the current file (`push!` skips the production prompt) |
| `:NowSync pull <table> [query]` | pull records into the workspace and open them, e.g. `:NowSync pull sys_script_include nameSTARTSWITHHR` |
| `:NowSync refresh` | reload the current file from the instance |
| `:NowSync browser` | open the current record in the browser |
| `:NowSync autopush` | toggle push-on-save |
| `:NowSync start` / `stop` / `restart` | manage the bridge |
| `:NowSync status` | connection, instance and permission gates (`snu context`) |
| `:NowSync types` | install ServiceNow API types for JS completion |
| `:NowSync workspace` | open the workspace folder |

## Configuration (defaults)

```lua
require("nowsync").setup({
  root = "~/Documents/sn-scriptsync",   -- same default as the VS Code extension
  snu_cmd = nil,                        -- e.g. { "snu" } or { "npx", "-y", "@snutils/snu@latest" }
  auto_start_bridge = true,
  push_on_save = true,
  -- :w asks for confirmation unless the instance name matches one of these
  safe_instance_patterns = { "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" },
  open_on_push = true,                  -- open files clicked in the browser
  focus_cmd = nil,                      -- command to raise the Neovim window after opening a file
  log_file = "~/.sn-scriptsync/snu-bridge.log",
  disable_autoformat = true,            -- no format-on-save rewriting whole scripts
})
```

## Workspace layout

These files are written by SN Utils / snu, not by this plugin:

```
<root>/<instance>/<scope>/<table>/<name>.<field>.js     e.g. irmdev/global/sys_script_include/MyUtils.script.js
<root>/<instance>/<scope>/<table>/_map.json             name -> sys_id
<root>/<instance>/<scope>/sp_widget/<name>/<field>.ext  widgets, UI pages, headers/footers
```

## Things to know

- **Update set and scope:** pushes use the update set and application scope currently selected in
  your browser session. Check both before saving.
- **Production guard:** saving a file for an instance whose name doesn't match
  `safe_instance_patterns` (for example `acme` = acme.service-now.com) asks before pushing.
- **Several Neovims:** if more than one is open, the one you focused last opens files clicked in the
  browser.
- **VS Code:** the VS Code ScriptSync extension and the snu bridge share port 1978. If VS Code is
  running its own ScriptSync, clicks go to VS Code instead. Run `:NowSync restart` after closing it.
- **Permissions:** SN Utils' helper tab can require approval for writes (Agent Access tab). A push
  waiting for approval is reported as such; approve it in the helper tab.
- **Flow variables:** fields saved as `variable-*.js` can't be pushed from Neovim.
- **Opening Neovim from a click:** a click opens the file only if Neovim is already running. For a
  Linux helper that launches Neovim on demand, see `extras/linux/`.

## Tests

```
nvim -l tests/run.lua
```

## Credits

[SN Utils](https://snutils.com) and `@snutils/snu` by Arnoud Kooi. This plugin is unaffiliated: it
only calls the public `snu` CLI and reads the files it writes, and it bundles none of SN Utils'
code. `@servicenow/glide` types are by ServiceNow.

## License

MIT, see [LICENSE](LICENSE).
