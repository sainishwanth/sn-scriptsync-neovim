# sn-scriptsync-neovim (nowsync.nvim)

Edit ServiceNow scripts in Neovim with [SN Utils](https://snutils.com). It works like SN Utils'
VS Code ScriptSync extension:

- Click the ScriptSync icon next to a script field in ServiceNow and the script opens in Neovim.
- Save with `:w` and the script is written back to the instance and checked by reading it back.
- Files changed by an agent, git or another editor wait in a queue until you push them.
- Load a whole application scope, search code, create records, run background scripts.
- Compare a script with earlier versions and update sets. Deploy and pull NOW SDK apps.
- Get completion for GlideRecord, `gs`, `current` and other ServiceNow APIs, and for the table, field
  and property names of your instance.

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

Run `:checkhealth nowsync` to check all of these. Code search, SDK deploy/pull and choosing a version
to compare need SN Utils Pro or Trial.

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
   (vtsls or ts_ls; LazyVim's `lang.typescript` extra works as is). `:NowSync metadata` adds the
   table and property names of your instance (`<C-x><C-u>` inside `new GlideRecord('` or
   `gs.getProperty('`).

## Commands

| Command | Action |
|---|---|
| **Saving** | |
| `:NowSync push` | save and push the current file |
| `:NowSync queue` | Pending Saves: open, sync, compare, remove, pause |
| `:NowSync sync` / `clear` / `pause` | push everything in the queue / empty it / pause or resume auto-sync |
| `:NowSync autopush` | toggle push-on-save |
| **Records** | |
| `:NowSync pull <table> [query]` | pull records into the workspace and open them, e.g. `:NowSync pull sys_script_include nameSTARTSWITHHR` |
| `:NowSync refresh` / `refresh!` | read the current field again / every field of the record |
| `:NowSync diff` | compare the current file with the instance |
| `:NowSync new <table> <name> [field]` | start a local file for a new record |
| `:NowSync create [name]` | create the record from the current file |
| `:NowSync rename <name>` | rename the local files of a record |
| `:NowSync browser` | open the current record in the browser |
| `:NowSync search <text>` | code search (Pro) |
| **Scope** | |
| `:NowSync scope [scope] [tables]` / `scope!` | load an application scope / also make files for empty fields |
| `:NowSync tree [scope]` / `files` | browse the scope / pick a file |
| **History** | |
| `:NowSync compare` | compare with the most useful earlier version |
| `:NowSync history` | list versions and customer updates, compare with any of them (Pro) |
| `:NowSync updateset [name]` / `updateset!` | list an update set and compare with local files / compare two sets |
| `:NowSync source` | open the update set or version behind the current comparison |
| **Background scripts** | |
| `:'<,'>NowSync bg` / `bg!` | copy the selection to a background script (`bg!`: in the current scope) |
| `:NowSync run` | run the current background script, or the selected lines; always asks |
| `:NowSync output` | show the last output |
| **Session** | |
| `:NowSync switch updateset\|application [name]` | switch what your browser session (and so every push) uses |
| `:NowSync status` | connection, instance and permission gates |
| `:NowSync start` / `stop` / `restart` / `toggle` | manage the bridge |
| **NOW SDK apps** | |
| `:NowSync sdk status` | project panel |
| `:NowSync sdk deploy` / `pull` / `pull!` / `preview` | build and install / bring instance changes into the source / without git protection / list what a pull would change |
| `:NowSync sdk instance [name]` / `open` | choose the target / open the `Now.ID` record under the cursor |
| **Editing help** | |
| `:NowSync types` / `metadata` / `schema <table>` | API types / instance names / columns of a table |
| `:NowSync snippet [name]` | insert a Jelly snippet |
| `:NowSync screenshot [url]` / `preview` | capture a page / open a widget's test page |
| `:NowSync info` / `agent` / `workspace` | overview and settings / copy a workspace description for AI agents / open the folder |

There are no default keys. `<Plug>` maps exist for the common ones, see `:help nowsync-maps`:

```lua
vim.keymap.set("n", "<leader>nq", "<Plug>(nowsync-queue)")
vim.keymap.set("n", "<leader>nc", "<Plug>(nowsync-compare)")
vim.keymap.set("x", "<leader>nb", "<Plug>(nowsync-bg)")
```

Statusline (lualine): `sections = { lualine_x = { function() return require("nowsync").statusline() end } }`

## Configuration (defaults)

```lua
require("nowsync").setup({
  root = "~/Documents/sn-scriptsync",   -- same default as the VS Code extension
  snu_cmd = nil,                        -- e.g. { "snu" } or { "npx", "-y", "@snutils/snu@latest" }
  auto_start_bridge = true,
  restart_cmd = nil,                    -- e.g. { "systemctl", "--user", "restart", "snu-bridge" }
  push_on_save = true,                  -- true: :w pushes, :wa queues; "always": both push; false: queue only
  -- writes ask for confirmation unless the instance name ends in one of these (digits may follow)
  safe_instance_patterns = { "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" },
  monitor_external = true,              -- queue files changed outside Neovim
  sync_delay = 0,                       -- seconds until such changes are pushed; 0 = only by hand
  exit_timeout = 15000,                 -- ms that :wq waits for a running push
  open_on_push = true,                  -- open files clicked in the browser
  focus_cmd = nil,                      -- command to raise the Neovim window after opening a file
  log_file = "~/.sn-scriptsync/snu-bridge.log",
  disable_autoformat = true,            -- no format-on-save or .editorconfig rewriting whole scripts
  log_level = nil,                      -- true: log commands and outcomes (never content)
})
```

## Workspace layout

Except for new records, these files are written by SN Utils / snu, not by this plugin:

```
<root>/<instance>/<scope>/<table>/<name>.<field>.js     e.g. irmdev/global/sys_script_include/MyUtils.script.js
<root>/<instance>/<scope>/<table>/_map.json             name -> sys_id
<root>/<instance>/<scope>/sp_widget/<name>/<field>.ext  widgets, UI pages, headers/footers
<root>/<instance>/<scope>/background/*.bg.js            background scripts, never pushed
```

## Things to know

- **Update set and scope:** pushes use the update set and application scope currently selected in
  your browser session. Check both before saving, or set them with `:NowSync switch`.
- **Production guard:** every command that writes to an instance (push, queue, create, run, switch, SDK
  deploy) asks first when the instance name doesn't match `safe_instance_patterns` (for example `acme` =
  acme.service-now.com). `push!` asks too. Create and run always ask. A word like `dev` must be the end of
  the name: `acmedev`, `acme-dev`, `acmedev2` and `dev12345` match, `devonprod` and `dev-acme` don't. For
  other names add the full name, or a Lua pattern such as `"^dev%-acme$"`.
- **Auto-sync never touches production:** with `sync_delay` above 0, changes for instances that don't
  match `safe_instance_patterns` stay in the queue until you push them.
- **Saves:** `:w` pushes; `:wa` and other multi-file writes are queued. Neovim can't tell a single
  auto-save from `:w`, so set `push_on_save = false` if you use an auto-save plugin. `:w other/path` pushes
  the file that was written, not the one the buffer belongs to.
- **"Not confirmed":** the write may have happened, but the answer was lost, or it didn't include the saved
  value, or the value differed. Check the record; nothing is retried by itself. One field is checked with a
  separate read. Several fields of a record go in one request and are checked against its answer only.
- **Clicks over unpushed work:** if you click a field in the browser while your version of that file is in
  the queue, your version is copied to `backup/` in `stdpath("state")/nowsync` and the message shows where.
- **Refresh** asks before replacing a file, unless it is still what Neovim last pulled or pushed in this
  session. Opening a search hit or update set entry asks when it could replace a local file that was never sent.
- **Closing Neovim:** `:wq` waits for the push. The queue is saved after every change, so files that were not
  pushed come back next time, also after a crash.
- **Several Neovims:** if more than one is open, the one you focused last opens files clicked in the
  browser and queues outside changes.
- **VS Code:** the VS Code ScriptSync extension and the snu bridge share port 1978. If VS Code is
  running its own ScriptSync, clicks go to VS Code instead. Run `:NowSync restart` after closing it.
- **Permissions:** SN Utils' helper tab can require approval for writes (Agent Access tab). The plugin
  waits for your decision there. Background scripts are off in snu until you run
  `snu permissions set backgroundScripts on` and restart the bridge.
- **NOW SDK apps** must be inside the folder the bridge runs in; a symlink doesn't work.
- **Opening Neovim from a click:** a click opens the file only if Neovim is already running. For a
  Linux helper that launches Neovim on demand, see `extras/linux/`.

## Not possible through snu

- Widget and "link app" clicks in the browser: the bridge ignores them. Use
  `:NowSync pull sp_widget sys_id=<id>` and `:NowSync scope <scope>`.
- Live SCSS preview and reloading preview tabs after a save.
- Flow and ATF variables (`variable-*`) and flow action scripts.
- Background scripts in an application scope; `snu run` always uses global.
- Checking an SDK app for instance changes without deploying, and accepting or dismissing single changes.

## Tests

```
nvim -l tests/run.lua            all, against a stand-in for snu; no bridge or instance is contacted
nvim -l tests/run.lua queue      one spec
```

## Credits

[SN Utils](https://snutils.com) and `@snutils/snu` by Arnoud Kooi. This plugin is unaffiliated: it
only calls the public `snu` CLI and reads the files it writes, and it bundles none of SN Utils'
code. `@servicenow/glide` types are by ServiceNow.

## License

MIT, see [LICENSE](LICENSE).
