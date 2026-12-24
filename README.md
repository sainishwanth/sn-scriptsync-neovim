# nowsync.nvim

Edit ServiceNow scripts in Neovim using your signed-in browser session.

![Drawing of the ScriptSync icon beside a script field, the script opening in Neovim and a save returning it to ServiceNow](docs/images/overview.svg)

Click the **ScriptSync icon next to a script field** in a business rule or
Script Include. The script opens in Neovim. Edit it and save with `:w` to
send your changes back to that field.

nowsync starts a local bridge through [`snu`](https://www.npmjs.com/package/@snutils/snu),
the SN Utils CLI. [See how the connection works](docs/troubleshooting.md#how-the-bridge-works).

## What you can do

- Check the current update set in your statusline. Get a warning before
  saving into Default or a set that is no longer in progress.
- Check for conflicting edits before a push. Review outside changes in a
  queue and get one offer to send files held during a disconnect.
- Compare a field across instances, with a saved version or with an update set.
- Read recent system logs and see local JavaScript warnings as you type.
- Browse a scope, edit records, run background scripts or work on a NOW SDK app.

## Requirements

- Neovim 0.10 or later
- Node.js 20 or later and npm
- The [SN Utils browser extension](https://snutils.com/install) and a
  signed-in ServiceNow tab with access to the script

## Quick start

1. Install the CLI in a terminal.

   ```sh
   npm install -g @snutils/snu
   ```

2. Load the plugin at startup so it can see the first save. If lazy.nvim
   imports your `plugins` directory, save this as `lua/plugins/nowsync.lua`
   in your Neovim configuration.

   ```lua
   return {
     "sainishwanth/sn-scriptsync-neovim",
     main = "nowsync",
     lazy = false,
     opts = {},
   }
   ```

   If you keep a single lazy.nvim plugin list, add the table above as an
   entry without `return`. With another manager, install the same repository
   and call `require("nowsync").setup({})` at startup.

   **Using an auto-save plugin?** It can push your work while you type.
   [Set `push_on_save = false`](#configuration) before editing.

3. Restart Neovim and leave it running. Open a script on a development
   instance. Choose the update set where you want ServiceNow to collect
   your changes. Click the **ScriptSync**
   icon beside the script field. On first use, switch to the SN Utils
   helper tab and allow the instance. Keep that tab open.

The click connects your session and opens the file. Type `:NowSync status`
and press Enter to check the target. Press `i` to edit, then `Esc` to finish.
Type `:w` and press Enter. Answer any questions about the instance, update
set or conflicts. If you disabled push on save, run `:NowSync push` to send.

![Neovim confirms that it pushed the TicketUtils script to acmedev with Ticket fixes selected](docs/images/save.png)

The `Pushed` message names the field and instance. If you don't see it,
check `:NowSync queue`. The [optional statusline](docs/configuration.md#statusline)
shows the update set **Ticket fixes**.

The screenshots use sample data and Neovim's built-in dialogs. A UI plugin
can change how those dialogs look.

### Windows

Install Node.js and the CLI as above, then restart Neovim so it sees the
updated PATH. Keep Neovim open. Browser clicks open files in the most
recently focused session. The [Linux launcher](extras/linux/README.md)
is Linux-only. If the npm shim cannot be resolved, see
[Windows troubleshooting](docs/troubleshooting.md#windows).

## Everyday commands

Run these in Neovim from a synced file. Type `:NowSync ` and press Tab
to see the available commands.

| Command | What happens |
| --- | --- |
| `:NowSync status` | Show the connection, permissions, update set, state and application. |
| `:NowSync switch updateset` | Choose an in-progress set for the browser session. |
| `:NowSync pull sys_script_include name=TicketUtils` | Open a Script Include by name. |
| `:NowSync diff` | Compare the file with its current value on the instance. |
| `:NowSync refresh` | Read that field back into the local file. |
| `:NowSync queue` | Review pending saves. Press `c` to compare or `s` to send one. |
| `:NowSync push` | Save and send the current file, even with push on save off. |
| `:NowSync compare` | Compare with a recommended version from history. |
| `:NowSync compare acmeuat` | Compare with another instance, including unsaved local edits. |
| `:NowSync compare! acmeuat` | Open the other side for editing. `compare!` alone reuses the last target when possible. |
| `:NowSync compare-edit` | Toggle editing on the other side. There, `:w` asks before writing directly to that instance. |
| `:NowSync logs level=error since=1h` | [Read recent errors](docs/commands.md#system-logs). Press Enter for the message or `r` to refresh. |
| `:NowSync lint` | Toggle local JavaScript warnings for this session. |

![TicketUtils diff with read-only acmeuat on the left and a new addActiveQuery call in the local acmedev file on the right](docs/images/compare.png)

`:NowSync compare acmeuat` shows read-only `acmeuat` on the left and the
local `acmedev` file on the right. Substitute your target's host prefix
and [check the two window labels](docs/comparing.md#compare-two-instances) before editing.

## Configuration

To review normal file saves before sending, replace the `opts` field in
the lazy.nvim example with the following lines.

```lua
opts = {
  push_on_save = false,
  lint = { ["debug-log"] = false },
}
```

This also silences hints about leftover log calls. The other
[local warnings](docs/configuration.md#local-javascript-warnings) stay on.
Use `:NowSync push` to send the file when you're ready.

Add `require("nowsync").statusline` to a [lualine section](docs/configuration.md#statusline)
to see the current set. The `!` marker means **Default** or a state other
than `in progress`. Run `:NowSync status` for fresh details.

## Before you send changes

![Save paused on the Default update set with Cancel, Switch update set and Save anyway choices](docs/images/update-set.png)

The plugin asks about **Default** even when the set is `in progress`.
Choose **Switch update set** to leave the file queued, then push it yourself
after switching. **Save anyway** allows that set on that instance until Neovim exits.

- **Check the target.** The production guard asks before pushing to names
  outside the configured dev/test patterns. `push!` still asks.
- **Review conflicts.** Choose **Show diff** if the instance changed.
  Another edit can still arrive between the final check and the write.
- **Check uncertain results.** If a write is **unconfirmed**, check the
  record before retrying. A batch failure leaves earlier successful rows in place.

By default `:wa` queues files, as do edits from other tools. After reconnecting,
choose **Send now**, **Show queue** or **Later** for files held while offline.
Reconnecting alone sends nothing. See [saving and safety](docs/saving.md#after-a-disconnect).

## Troubleshooting

Start with `:checkhealth nowsync`. It checks the tools and requests
connection details, which can read from the instance.

| Symptom | First thing to try |
| --- | --- |
| No icon | Enable ScriptSync buttons in SN Utils settings. |
| A click does nothing | Check the helper tab for approval. Focus the Neovim window you want before clicking. |
| The file goes to VS Code | Stop its ScriptSync integration and run `:NowSync restart`. Both use port 1978. |
| Session expired | Click the icon beside another script field and keep the helper tab open. |
| A write waits for approval | Check Agent Access in the helper tab. |

To connect without opening a file, you can optionally use `/token` in the
SN Utils slash box. See [troubleshooting and permissions](docs/troubleshooting.md)
for access errors and features that need SN Utils Pro or Trial.

## More documentation

- [All commands](docs/commands.md) and [comparing scripts](docs/comparing.md)
- [Options, key mappings and completion](docs/configuration.md)
- [How a save works](docs/saving.md#checks-before-a-push)
- [Offline help](doc/nowsync.txt) opens with `:help nowsync`.
- [Optional Linux launcher](extras/linux/README.md) opens a dedicated window.
- [Changelog](CHANGELOG.md) and [contributing](CONTRIBUTING.md)

### Tested status

Used on Linux with real ServiceNow development and UAT instances.
Windows and macOS are untested with a real browser and instance.
Automated Windows coverage is pending a successful CI run. Neovim 0.10
also awaits CI verification. SDK deploy and pull, creating
apps, tables and columns, form commands, preview, screenshots and the
reconnect offer have not been verified on a real instance.

## Credits

[SN Utils](https://snutils.com) and `@snutils/snu` are by Arnoud Kooi.
ServiceNow provides the `@servicenow/glide` types. This plugin is unaffiliated
with SN Utils and ServiceNow. It uses the public CLI and bundles no SN Utils code.

## License

[MIT](LICENSE)
