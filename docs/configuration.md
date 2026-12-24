# Configuration

Set options in lazy.nvim's `opts` or pass the table to `setup` once at
startup. See [installation](../README.md#quick-start). Use `:NowSync info`
to inspect the current settings. For offline help on one option, try
`:help nowsync-config-update_set_check`.

## Workspace and bridge

| Option | Default | Purpose |
| --- | --- | --- |
| `root` | `~/Documents/sn-scriptsync` | Workspace and working directory for a bridge started by the plugin. |
| `snu_cmd` | `nil` | Executable name or argument list. Tries `snu` on PATH, then `npx -y @snutils/snu@latest`, which may download the CLI. Windows has no `npx` fallback: install `snu` or set this option. |
| `auto_start_bridge` | `true` | Start `snu serve --detach` if needed. |
| `restart_cmd` | `nil` | Argument list for a service manager. Otherwise restart stops and starts the bridge. See [Linux services](../extras/linux/README.md). |
| `open_on_push` | `true` | Open files received from browser clicks. The bridge still writes files when this is off. |
| `focus_cmd` | `nil` | Optional command and arguments to run after opening a clicked file. |
| `log_file` | `~/.sn-scriptsync/snu-bridge.log` | Watch this bridge log for clicks. |
| `log_level` | `nil` | Set `true` for `stdpath("log")/nowsync.log`. Logs include the first two CLI arguments and outcome. Search text or a URL can appear. |

A field file lives under `root`. For example, in
`acmedev/global/sys_script_include/OrderUtils.script.js`, `acmedev` is
the instance, `global` the scope and `script` the field. The table's
`_map.json` links names to record IDs. Leave it and other metadata alone.
Widgets, headers/footers and UI pages use a directory per record, such as
`acmedev/global/sp_widget/Orders/client_script.js`. Files under
`<instance>/<scope>/background/` are for [explicit runs](commands.md#background-scripts).

Keep this workspace private. nowsync uses the URL from `_settings.json`
and can create missing settings with a name and URL. Files from other
tools may contain session data.

## Saving

| Option | Default | Purpose |
| --- | --- | --- |
| `push_on_save` | `true` | Push a single current-buffer save. Queue grouped saves. `"always"` pushes both and `false` holds both. |
| `conflict_check` | `true` | [Read fields before pushing](saving.md#conflicts). |
| `update_set_check` | `true` | [Ask about Default or a set that is no longer in progress](saving.md#update-set). Turning it off keeps the display. |
| `safe_instance_patterns` | `{ "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" }` | Allow matching names through the production guard. |
| `monitor_external` | `true` | Watch for outside edits to existing field files. |
| `sync_delay` | `0` | Seconds before eligible outside changes are sent. Zero means manual only. |
| `exit_timeout` | `15000` | Milliseconds to wait for busy queue work on exit. |

### Instance names

The list replaces the defaults. Plain letters, digits, underscores and
hyphens match a suffix, ignoring case. A numeric ending can follow it,
optionally separated by `-` or `_`. Thus `dev` matches `acmedev` and
`acmedev-2`. The `test` suffix excludes endings like `latest`, `contest`
and `protest`. Other entries are Lua patterns against the lowercase name.

To allow only two exact names through the guard, use anchored patterns.

```lua
require("nowsync").setup({
  safe_instance_patterns = { "^acmedev$", "^acmeuat$" },
  push_on_save = false,
})
```

Use `{}` to require confirmation for every instance. **`false` disables
the name guard and allows the timer on all instances**, including production.
Commands that always ask still do so. See [production guard](saving.md#production-guard).

## Editor options

| Option | Default | Purpose |
| --- | --- | --- |
| `disable_autoformat` | `true` | Set buffer variables `editorconfig` and `autoformat` to false in synced and background files. Formatters must respect these variables. |
| `lint` | `true` | Enable local warnings. Use `false` or disable individual rules as below. |
| `context_menu` | `true` | Add NowSync actions to the right-click menu for synced files, background scripts and SDK projects. |
| `agent_instructions` | `false` | Refresh a marked block in existing workspace instruction files on setup. |

`:NowSync agent install` updates the block once. It looks for `AGENTS.md`,
`CLAUDE.md`, `.cursorrules`, `.windsurfrules`, `.clinerules` and
`.github/copilot-instructions.md`. It creates `AGENTS.md` if none exist.

## Local JavaScript warnings

Open a synced `.js` field and pause typing. nowsync reports hints and
warnings through Neovim diagnostics. Checks run locally and never block saves.

![SetPriority business rule with warnings on a GlideRecord lookup inside a loop and current.update(), plus a hint on gs.log()](images/lint.png)

The `W` on line 9 warns that `current.update()` can run this rule again.
Check whether that call is necessary, then review the lookup and logging
inside the loop.

The checks use JavaScript Tree-sitter when available and a tokenizer
as fallback. Incomplete code can produce no diagnostics. The query checks
follow simple local GlideRecord declarations and can miss indirect calls.

| Rule | What to review |
| --- | --- |
| `current-update` | `current.update()` can trigger the same business rule again. |
| `row-count` | A server query used only for `getRowCount()` could use GlideAggregate COUNT. |
| `sys-id` | A quoted 32-digit hexadecimal ID may be specific to one instance. |
| `loop-query` | A server GlideRecord `query()` or `get()` runs inside a loop. |
| `debug-log` | Leftover `gs.log()`, `gs.print()` or `console.log()`. |
| `client-sync` | Client-side `getXMLWait()` or `new GlideRecord()`. |

Put `// nowsync-ignore debug-log` on the same or preceding line to silence
one rule. Omit the rule code to silence all rules there. To disable one
rule throughout the workspace, set `lint = { ["debug-log"] = false }`.
`:NowSync lint` toggles the checks for this session.

## Completion

1. For API names like `gs` and `current`, configure a JavaScript language
   server such as `vtsls` or `ts_ls`. Run `:NowSync types`. It uses npm
   to install `@servicenow/glide` in the workspace, writes global and client
   declarations and adds `jsconfig.json` if missing. Restart the language server.
2. For names from your instance, run `:NowSync metadata` to cache table and property
   names. Run `:NowSync schema incident` for incident fields or
   `:NowSync schema! incident` to see choices too. Press `y` to copy a column name.
3. In a synced JavaScript buffer, press `Ctrl-x Ctrl-u` in Insert mode
   inside the first quoted argument to `new GlideRecord()`, `gs.getProperty()`
   or `gr.addQuery()`. Column suggestions use the nearest constructor above.
   This completion works independently of the language server when
   `completefunc` was empty on opening the file.

## Statusline

Add the statusline function to a lualine section. For example, to use
`lualine_x` in a minimal setup, write the following.

```lua
require("lualine").setup({
  sections = { lualine_x = { require("nowsync").statusline } },
})
```

The function shows connection and queue information. Failed counts include
unconfirmed writes. In a synced file it adds the instance and reads the
[update set](saving.md#update-set) in the background. The display caches
the answer for a minute. `!` marks Default or a set whose state is
not `in progress`.
`:NowSync status` and successful session switches refresh the details.
The `User` event `NowSyncQueue` signals queue changes.

## Key mappings

No keys are assigned by default. Map a `<Plug>` target to a key you choose.

```lua
vim.keymap.set("n", "<leader>nq", "<Plug>(nowsync-queue)")
vim.keymap.set("n", "<leader>nc", "<Plug>(nowsync-compare)")
vim.keymap.set("x", "<leader>nb", "<Plug>(nowsync-bg)")
```

Normal-mode targets use `<Plug>(nowsync-NAME)`. Replace `NAME` with
`push`, `queue`, `sync`, `refresh`, `browser`, `compare`, `history`, `tree`,
`files`, `scope`, `scope-all` (`scope!`), `metadata`, `run`, `bg`, `info`,
`preview`, `form`, `grab` or `sdk-deploy` (`sdk deploy`). Visual mode has
`bg` and `run`.
