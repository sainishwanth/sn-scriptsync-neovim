# Troubleshooting

## Windows

Keep Neovim running for browser clicks. The plugin watches the bridge log
and opens files in the last focused session. Only Linux has the optional
launcher and automatic detection of a bridge started in another folder.

If startup fails, check `where.exe node` and `where.exe snu` in a terminal.
Restart Neovim after changing PATH. The plugin reads the npm package's
`bin` entry beside the shim and runs Node directly to preserve queries.
If the package layout differs, set `snu_cmd` to an argument list such as
`{ "node", "C:/Tools/snu/dist/cli.js" }`, replacing the second item with
the actual JavaScript entry. Avoid `cmd /c` and batch files in overrides.

## A click does not open the script

1. Start Neovim with nowsync loaded. Run `:checkhealth nowsync`. It checks
   Neovim, Node.js, the CLI, workspace and bridge. It also requests session
   details and can read from ServiceNow.
2. Check the SN Utils ScriptSync buttons setting if the icon is missing.
   Click beside a script field and check the helper tab for first-time
   approval. Leave it open.
3. If VS Code is hosting ScriptSync, stop that integration. It shares port
   1978 with the standalone bridge. Run `:NowSync restart` and reconnect.
4. Check `:NowSync info` for the workspace. A running bridge writes under
   its starting directory. On Linux, health can detect a different directory.
   Check [`root`, `log_file` and `open_on_push`](configuration.md#workspace-and-bridge).
5. With several Neovims, the most recently started, focused or resumed one
   normally opens clicks and queues outside edits. Focus the window you want.
   Running sessions manage their own queued entries. Avoid editing the same
   record in two sessions at once.

By default Neovim must already be running. The [Linux launcher](../extras/linux/README.md)
can start a dedicated window.

## How the bridge works

A click sends the browser field through the helper tab and `snu` bridge
to a file Neovim opens, and a push goes back through `snu` and the helper
using your signed-in session.

```mermaid
flowchart LR
    B[ServiceNow browser tab] -->|Click| H[SN Utils helper tab]
    H -->|Script| S[snu bridge]
    S -->|Write| F[Workspace files]
    F -->|Open| N[Neovim]
    N -->|Save locally| F
    N -->|Push via snu| S
    S -->|Update request| H
    H -->|Browser session| I[ServiceNow instance]
```

The plugin watches the bridge log for clicks. If files arrive on disk
but never open, check that the bridge writes to the configured `log_file`.

## Session expired or helper disconnected

Sign in again if necessary. Click the icon on another script field.
To connect without opening a file, optionally enter `/token` in the SN Utils
slash box. Run `:NowSync status` from the desired instance's file.
See [the reconnect offer](saving.md#after-a-disconnect) before resending work.

## Permissions and licences

Run `:NowSync status` to see the helper tier, bridge permissions and
instance permissions returned by `snu`. ServiceNow access controls still apply.

| Feature or message | What to check |
| --- | --- |
| Code search, NOW SDK deploy or pull, including pull preview | SN Utils Pro or Trial. |
| Choosing history versions or comparing update-set entries | SN Utils Pro or Trial. [Listing and recommended comparisons](comparing.md#history-and-update-sets) are available without it. |
| Background execution | Enable the `snu` permission with `snu permissions set backgroundScripts on` in a terminal if allowed. Restart the bridge and reconnect. |
| REST calls | GET works with the `snu` REST permission off. POST, PUT, PATCH and DELETE require it. |
| Disabled by the bridge | Check the gate named in the error. If authorized, use `snu permissions set <gate> on` with that name and restart the bridge. |
| Disabled on the instance, paused or waiting for approval | Check Agent Access in the SN Utils helper tab. Resume or answer the pending request there. Avoid submitting it again. |
| Access denied (ACL) | Check the signed-in user's rights and selected application scope. Logs need read access to `syslog`. |
| Screenshot permission | Open the page and click the SN Utils extension icon in that tab before retrying. |

## Files and writes

| Symptom | Next step |
| --- | --- |
| Missing `sys_id` | Pull the record or click its icon to restore the local mapping. Use `create` only for a new record. |
| File held, failed or unconfirmed | Inspect [Pending Saves](saving.md#review-the-queue). Check the remote record before retrying an uncertain write. |
| File replaced by a click | Look for the [backup message](saving.md#protect-local-changes) in `:messages`. |
| Outside changes missing | Check `monitor_external` and `:messages`. Newly appearing files with known IDs count as pulls or checkouts. |
| Scope load timed out | The bridge can still be writing. Wait before retrying, then [load fewer tables](commands.md#scripts-and-scopes). |
| SDK project unavailable | Check the [project requirements](commands.md#now-sdk-apps). Run health from the project directory. |

## Limits

- For widgets, use `:NowSync pull sp_widget sys_id=<id>`. For a browser
  “link app” action, use `:NowSync scope <scope>` instead.
- `:NowSync preview!` reloads after a push. There is no live SCSS preview while typing.
- Edit Flow and ATF `variable-*` fields and flow action scripts in the browser.
- Run non-global background scripts in the browser. SDK pulls cannot
  accept individual records.
