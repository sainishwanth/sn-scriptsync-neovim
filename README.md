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

## Quick start

You need Neovim 0.10+, Node.js 20+ and the [SN Utils browser extension](https://snutils.com/install)
(Chrome, Edge, Firefox or Safari).

1. Install the SN Utils CLI: `npm install -g @snutils/snu`
2. Add the plugin (lazy.nvim) and restart Neovim:

   ```lua
   {
     "sainishwanth/sn-scriptsync-neovim",
     main = "nowsync",
     lazy = false, -- must register its :w hook before the first save
     opts = {},
   }
   ```

3. Open a script record in ServiceNow and click the ScriptSync (save) icon next to the script field.
   The first time, SN Utils opens its helper tab in the background and asks you to allow the instance: switch
   to that tab and approve it.

The script opens in Neovim. Edit it and save with `:w` to write it back. Keep the helper tab open while you work.

The plugin starts the bridge for you, and **you don't need to type `/token`**: the icon opens the helper tab
and sends your session along.

Neovim has to be running for a click to open the file. On Linux, [`extras/linux`](extras/linux/README.md)
can open a Neovim window for you when none is running.

### If it doesn't work

Run `:checkhealth nowsync` first.

| Problem | Fix |
|---|---|
| No icon next to script fields | In the SN Utils settings, turn on **VS Code Integration** (on by default) |
| Click does nothing in Neovim | Look at the helper tab: it may be waiting for you to allow the instance. Close VS Code if it runs ScriptSync, then `:NowSync restart` |
| "ServiceNow is not connected" or "session expired" | Click the ScriptSync icon next to any script field, or type `/token` in the SN Utils slash box, and keep the helper tab open. |

`/token` is useful when you want to connect without opening a script, for example to run `:NowSync pull` after
the bridge restarted. It also lets SN Utils renew the session by itself for 20 hours, if you allow that.

After a successful command or browser click on that instance, nowsync offers to send files held
while disconnected. Choose **Send now**, **Show queue** or **Later**. Nothing is resent automatically.

### Notes

- Other plugin managers: add the repo, then call `require("nowsync").setup({})`.
- Without a global `snu` the plugin falls back to `npx -y @snutils/snu@latest`, which is slower.
- Code search, SDK deploy/pull and choosing a version to compare need SN Utils Pro or Trial.
- For ServiceNow API completion run `:NowSync types` and set up a JS language server (vtsls or ts_ls; LazyVim's
  `lang.typescript` extra works as is). `:NowSync metadata` adds the table and property names of your instance
  (`<C-x><C-u>` inside `new GlideRecord('` or `gs.getProperty('`).

## Commands

The ones you'll use most:

| Command | Action |
|---|---|
| `:w` | save and write the script back to the instance |
| `:NowSync pull <table> [query]` | open records without going through the browser |
| `:NowSync diff` | compare the current file with the instance |
| `:NowSync refresh` | read the current field from the instance again |
| `:NowSync queue` | files waiting to be pushed |
| `:NowSync status` | connection and instance |

<details>
<summary>All commands</summary>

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
| `:NowSync compare <instance>` / `compare! [instance]` | diff the open field, unsaved edits included, against the same record on another instance, e.g. `irmuat`. Read-only / editable; `compare!` without a name reuses the last instance |
| `:NowSync compare-edit` | toggle editing on the other side. Each `:w` asks and checks for remote changes before writing directly to that instance |
| `:NowSync new <table> <name> [field]` | start a local file for a new record |
| `:NowSync create [name]` | create the record from the current file |
| `:NowSync rename <name>` | rename the local files of a record |
| `:NowSync browser` | open the current record in the browser |
| `:NowSync search <text> [tables=a,b] [active]` | code search (Pro); optionally in some tables, or active records only |
| **Any record** | |
| `:NowSync logs [text] [source=x] [level=error\|warn\|info] [since=15m] [limit=100]` | read recent syslog entries, newest first. `<CR>` shows the full message, `r` refreshes and `q` closes |
| `:NowSync query <table> [query] [fields=a,b] [limit=n]` | list records; show, edit, delete or pull them from the list |
| `:NowSync record [<table> <sys_id>]` / `record new <table>` / `record delete` | show and edit a record / create / delete; without arguments the current file's record |
| `:NowSync batch create\|update <table>` / `batch <id>` | send up to 200 rows from a JSON buffer / show the result of a batch |
| `:NowSync attachments` / `attach <file>` | list, download, upload, delete / attach a file from the workspace |
| `:NowSync app new` / `table new` / `table column` | create an application, a table, a column |
| `:NowSync analyze <type>` / `rest [METHOD] <endpoint>` | how records of a type are built / call a REST endpoint |
| **Browser** | |
| `:NowSync form` / `form set <field> <value>` / `form action <name>` | show the open form / fill in a field / press a button |
| `:NowSync grab` / `go <path>` | pull the record of the open form / open a page of the instance |
| `:NowSync preview` / `preview!` | open the page of a widget, portal page or UI page / in a tab that reloads after each push |
| **Scope** | |
| `:NowSync scope [scope] [tables]` / `scope!` | load an application scope / also make files for empty fields |
| `:NowSync tree [scope]` / `files` | browse the scope / pick a file |
| **History** | |
| `:NowSync compare` | without an instance name: compare with the most useful earlier version |
| `:NowSync history` | list versions and customer updates, compare with any of them (Pro) |
| `:NowSync updateset [name]` / `updateset!` | list an update set and compare with local files / compare two sets |
| `:NowSync source` | open the update set or version behind the current comparison |
| **Background scripts** | |
| `:'<,'>NowSync bg` / `bg!` | copy the selection to a background script (`bg!`: in the current scope) |
| `:NowSync run` | run the current background script, or the selected lines; always asks |
| `:NowSync output` | show the last output |
| **Session** | |
| `:NowSync switch updateset\|application\|domain [name]` | switch what your browser session (and so every push) uses |
| `:NowSync status` | connection, instance and permission gates |
| `:NowSync start` / `stop` / `restart` / `toggle` | manage the bridge |
| **NOW SDK apps** | |
| `:NowSync sdk status` | project panel |
| `:NowSync sdk deploy` / `pull` / `pull!` / `preview` | build and install / bring instance changes into the source / without git protection / list what a pull would change |
| `:NowSync sdk check` | records of the app changed on the instance since the last deploy or pull |
| `:NowSync sdk instance [name]` / `open` / `compare` | choose the target / open the `Now.ID` record on this line / compare it with the last build |
| **Editing help** | |
| `:NowSync types` / `metadata` / `schema <table>` / `schema!` | API types / instance names / columns of a table / with choice values |
| `:NowSync lint` | toggle local JavaScript diagnostics for this session |
| `:NowSync snippet [name]` | insert a Jelly snippet |
| `:NowSync screenshot [url]` | capture a page |
| `:NowSync info` / `workspace` | overview and settings / open the folder |
| `:NowSync agent` / `agent install` | copy a workspace description for AI agents / write it to a marked block in AGENTS.md, CLAUDE.md, ... |

</details>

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
  update_set_check = true,              -- warn before pushing with a default or inactive set
  conflict_check = true,                -- check instance fields before pushing existing records
  -- writes ask for confirmation unless the instance name ends in one of these (digits may follow)
  safe_instance_patterns = { "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" },
  monitor_external = true,              -- queue files changed outside Neovim
  sync_delay = 0,                       -- seconds until such changes are pushed; 0 = only by hand
  exit_timeout = 15000,                 -- ms that :wq waits for a running push
  open_on_push = true,                  -- open files clicked in the browser
  focus_cmd = nil,                      -- command to raise the Neovim window after opening a file
  log_file = "~/.sn-scriptsync/snu-bridge.log",
  disable_autoformat = true,            -- no format-on-save or .editorconfig rewriting whole scripts
  lint = true,                          -- false to disable, or e.g. { ["debug-log"] = false }
  context_menu = true,                  -- NowSync entries in the right-click menu
  agent_instructions = false,           -- keep the marked block in existing agent files up to date
  log_level = nil,                      -- true: log commands and outcomes (never content)
})
```

### Local script warnings

Synced JavaScript buffers get hints and warnings as you edit. Checks run locally using the
JavaScript Tree-sitter parser when available, with a tokenizer as fallback. They never block saves.

| Code | Check |
|---|---|
| `current-update` | `current.update()` in a business rule |
| `row-count` | A query used only for `getRowCount()` where GlideAggregate could count instead |
| `sys-id` | A quoted 32-digit hexadecimal ID |
| `loop-query` | GlideRecord `query()` or `get()` inside a loop |
| `debug-log` | `gs.log`, `gs.print` or `console.log` calls |
| `client-sync` | `getXMLWait()` or `new GlideRecord()` in client scripts |

Use `// nowsync-ignore debug-log` on the same or preceding line to silence one rule, or
`// nowsync-ignore` for all rules. The query checks look for simple local GlideRecord declarations
and may skip indirect calls.

## Workspace layout

Except for new records, these files are written by SN Utils / snu, not by this plugin:

```
<root>/<instance>/<scope>/<table>/<name>.<field>.js     e.g. irmdev/global/sys_script_include/MyUtils.script.js
<root>/<instance>/<scope>/<table>/_map.json             name -> sys_id
<root>/<instance>/<scope>/sp_widget/<name>/<field>.ext  widgets, UI pages, headers/footers
<root>/<instance>/<scope>/background/*.bg.js            background scripts, never pushed
```

## Things to know

- **Update set and scope** appear in `:NowSync status`. The statusline caches the set for a minute.
  A `!` marks a default set or one outside “in progress”. Pushes check again and hold affected files.
  With conflict checks on, unchanged fields skip the warning. For changed fields, the update-set
  question comes before any conflict question. **Save anyway** lasts for that instance and set
  until Neovim closes. **Switch update set** leaves
  files queued for a manual push. Timers and `:wq` leave warnings queued without asking.
  If the check fails, nowsync warns once and continues. `update_set_check = false` keeps the display.
- **Production guard:** every command that writes to an instance (push, queue, create, run, switch, SDK
  deploy) asks first when the instance name doesn't match `safe_instance_patterns` (for example `acme` =
  acme.service-now.com). `push!` asks too. Create and run always ask. A word like `dev` must be the end of
  the name: `acmedev`, `acme-dev`, `acmedev2` and `dev12345` match, `devonprod` and `dev-acme` don't. For
  other names add the full name, or a Lua pattern such as `"^dev%-acme$"`.
- **Records, attachments, batches, REST and form commands** ask before every write, on dev instances too.
  A batch that fails halfway is not undone. The report shows each row, and the buffer keeps only the rows that
  were surely not written. Rows with an unknown outcome are only in the report: check those on the instance.
- **After a record, batch, attachment or REST write without an answer** the next prompt for it says that the
  record may already exist.
- **Form commands** name the open record in the prompt. Dialogs the page shows are left for you to answer.
- **Renamed on the instance:** after a pull the plugin offers to rename the local files. Default: No.
- **Creating a record** asks for mandatory columns that the local files don't hold.
- **`sdk check`** compares times: the instance's clock against yours. It can't accept single changes; use
  `sdk pull` and git.
- **Auto-sync never touches production:** with `sync_delay` above 0, changes for instances that don't
  match `safe_instance_patterns` stay in the queue until you push them.
- **Saves:** `:w` pushes; `:wa` and other multi-file writes are queued. Neovim can't tell a single
  auto-save from `:w`, so set `push_on_save = false` if you use an auto-save plugin. `:w other/path` pushes
  the file that was written, not the one the buffer belongs to.
- **Conflict check:** Before a push (including `push!`), nowsync reads the fields and skips any already
  up to date. If the instance changed or the previous value is unknown and the texts differ, choose
  Cancel, Show diff or Overwrite; until then the file stays in the queue. Overwrite checks again.
  Files pulled before this check existed ask once. Failed reads stay queued.
  Auto-sync, multi-file sync and exit hold conflicts without asking. Use `s` on a file in `:NowSync queue`.
  Only hashes are saved in `stdpath("state")/nowsync/known`. Comparisons ignore CRLF vs LF and one
  final newline. Another edit can still land between the last read and the write.
  Set `conflict_check = false` to disable the check.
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
- Live SCSS preview while typing. `:NowSync preview!` reloads the page after a push instead.
- Flow and ATF variables (`variable-*`) and flow action scripts.
- Background scripts in an application scope; `snu run` always uses global.
- Accepting a single instance change into an SDK app; `sdk pull` takes all of them.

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
