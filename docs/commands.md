# Command reference

[Saving](#saving) · [Scripts](#scripts-and-scopes) · [Comparisons](#comparisons) ·
[Logs](#system-logs) · [Records](#records-and-batches) · [Browser](#browser) ·
[Background scripts](#background-scripts) · [Session](#session) ·
[Editing](#editing-tools) · [SDK](#now-sdk-apps)

Type `:NowSync ` and press Tab. Replace `<name>` with a value and omit
the brackets around optional arguments. Attach `!` to the subcommand.
In list views, press `g?` for keys and `q` to close.

Start in a synced file to select its instance. Many commands otherwise use
the only instance folder or ask you to pick one. A record is a row in a
ServiceNow table. Its `sys_id` identifies it even if the name changes.

## Saving

| Command | Action |
| --- | --- |
| `:NowSync push`, `:NowSync push!` | Save if needed and send this file. Both respect the production guard. |
| `:NowSync queue` | Open Pending Saves. |
| `:NowSync sync` | Send eligible queued files, including holds and uncertain writes. |
| `:NowSync clear` | Remove queue entries after confirmation. Keep local files. |
| `:NowSync pause` | Pause or resume the outside-change timer. |
| `:NowSync autopush` | Toggle push on save. |

Read [saving and safety](saving.md) before syncing the whole queue.

## Scripts and scopes

To find a script by name, try `:NowSync pull sys_script_include nameSTARTSWITHOrder`.
The last argument is an encoded query, the filter syntax used in ServiceNow lists.
To limit the pull to one record, use `sys_id=<id>` as the whole query.

| Command | Action |
| --- | --- |
| `:NowSync pull <table> [query]` | Download scripts and open up to the first 20 files. |
| `:NowSync refresh` | Replace the current field with the instance value. |
| `:NowSync refresh!` | Pull all code fields of this record. [Edits during the pull can be lost](saving.md#protect-local-changes). |
| `:NowSync new <table> <name> [field]` | Create local starter files. The ordinary field defaults to `script`. Use a single word for the local name. |
| `:NowSync create [name]` | Create the record from disk. Check the name in this scope, supply missing mandatory values and confirm. |
| `:NowSync rename <name>` | Rename local files and their map entry. Resolve outstanding edits first. |
| `:NowSync search <text> [tables=a,b] [active]` | Search code with Pro or Trial. Put `active` last. Press Enter on a hit. |
| `:NowSync scope [scope] [table,table]` | Download an application's code. Defaults to the file's scope or asks. |
| `:NowSync scope! [scope] [table,table]` | Also create files for empty fields. |
| `:NowSync tree [scope]` | Browse local tables, records and fields. Enter expands or opens, `L` loads and `o` opens the record in the browser. |
| `:NowSync files` | Pick a synced file on this instance. |

A scope groups code for an application. In Global, `scope` loads the
current record's owning custom application or asks which one. For a large
app, request a few tables at a time, for example
`:NowSync scope x_demo_orders sys_script,sys_script_include`.

For a new widget, UI page or header/footer, save each field locally before
`create`. It reads sibling files from disk. If an existing record has been
renamed on the instance, a pull may offer to rename your local files.
The default is No.

## Comparisons

| Command | Compare with |
| --- | --- |
| `:NowSync diff` | The live field on the file's own instance. |
| `:NowSync compare` | A recommended version from history. |
| `:NowSync compare <instance>` | A field on another instance, read-only. |
| `:NowSync compare! [instance]` | An editable target. Omit the name to reuse the previous target or get a prompt. |
| `:NowSync compare-edit` | Toggle editing of the remote side in this tab. |
| `:NowSync history` | Browse saved versions and customer updates. |
| `:NowSync updateset [name]` | Pick one update set, optionally filtering by part of its name. |
| `:NowSync updateset!` | Pick two sets and list shared and unique records. |
| `:NowSync source` | Open the source of a history or cross-instance diff in the browser. |

See [comparing scripts](comparing.md) for direct writes and Pro or Trial requirements.

## System logs

Run `:NowSync logs` to read `syslog`, newest first. The list shows the first
line of each message.

![System log for the last 15 minutes on acmedev with a TicketUtils error above a mail import warning](images/logs.png)

The newest message says `TicketUtils` could not find the group `network-support`.
Press Enter on that row for the full text, `q` to close the message and
`r` in the list to refresh.

```vim
:NowSync logs
:NowSync logs Group not found source=TicketUtils level=error since=2h limit=25
```

| Argument | Meaning |
| --- | --- |
| Free text | Part of the message. Unrecognized words are joined with spaces. |
| `source=` | Exact source, one nonempty argument. |
| `level=` | Exact level, one of `error`, `warn` or `info`. |
| `since=` | Default `15m`. Use whole minutes, hours or days (`m`, `h`, `d`), from one minute to seven days. The instance computes the cutoff. |
| `limit=` | Default 100. Use 1 to 1000. |

Text and source cannot contain `^` or `javascript:`. This view requires
read access to `syslog`. For local plugin logs, see [configuration](configuration.md#workspace-and-bridge).

## Records and batches

Try `:NowSync query incident active=true fields=number,short_description limit=10`.
Press Enter to show a record, then `e` to edit a field or `E` for the
non-`sys_` fields. In a JSON editor, `:w` submits for confirmation and
`:q!` closes without submitting. Writes ask even on dev.

| Command | Action |
| --- | --- |
| `:NowSync query <table> [query] [fields=a,b] [limit=n]` | List records. Default limit 50. Use `p` for script files, `a` for attachments, `o` for the browser or `D` to delete. |
| `:NowSync record [table sys_id]` | Show a record. Omit both arguments for this file's record. |
| `:NowSync record new <table>` | Start a JSON object with mandatory fields if available. Empty values are omitted. |
| `:NowSync record delete [table sys_id]` | Check, confirm and delete. Local files remain. |
| `:NowSync batch create <table>` | Check and submit a JSON array of 1 to 200 rows. |
| `:NowSync batch update <table>` | Supply `sys_id` and the changes in each row. Same size limit. |
| `:NowSync batch <id>` | Retrieve a batch report. |
| `:NowSync attachments [table sys_id]` | List attachments. Enter downloads and copies the path to the unnamed register, `u` uploads and `D` deletes. |
| `:NowSync attach <file>` | Attach a readable file under the workspace to this record. |

**Successful batch rows are never rolled back by a later failure.**
[Check the report before retrying](saving.md#confirm-the-result).

### Applications and REST

| Command | Action |
| --- | --- |
| `:NowSync app new [name]` | Create an app. Replace the sample scope with `x_<prefix>_<app>`, up to 18 characters. The scope is permanent. |
| `:NowSync table new [name]` | Define a table in the file's scope or Global. Set `extends` for a parent. |
| `:NowSync table column <table> [name] [type]` | Add a column. Choices are a separate batch after creation. |
| `:NowSync analyze table [scope]`, `:NowSync analyze catalog_item [scope]` | Inspect how existing records are built. |
| `:NowSync rest [METHOD] <endpoint>` | Use a path starting with `/`. GET runs immediately. POST, PUT and PATCH open a JSON body. DELETE asks without a body. |

For example, `:NowSync rest GET /api/now/table/incident?sysparm_limit=1`
works with the `snu` REST permission off. That permission covers writes.
See [permissions](troubleshooting.md#permissions-and-licences).

## Browser

| Command | Action |
| --- | --- |
| `:NowSync browser` | Open this record in your browser. |
| `:NowSync form` | Inspect an open form. Enter sets a value, `p` opens the script and `R` reads again. |
| `:NowSync form set <field> <value>` | Fill a field. Save the form separately. |
| `:NowSync form action <name>` | Press a button such as `sysverb_update`. Confirm the named record and answer any browser dialogs. |
| `:NowSync grab` | Open the saved form record's local script or pull it if missing. |
| `:NowSync go <path>` | Open a tab on the instance, for example `:NowSync go incident_list.do`. |
| `:NowSync preview` | Open a widget, portal page or UI page. Addresses in a widget's `_test_urls.txt` take priority. |
| `:NowSync preview!` | For a mapped record, track a tab on the instance and reload after a queue push. Unsaved forms block reload. |
| `:NowSync screenshot [url]` | Capture an open page by full URL. Defaults to the current record. |

## Background scripts

1. Select lines in Visual mode and type `:NowSync bg`. Neovim supplies
   the range, giving `:'<,'>NowSync bg`. Without a selection this starts
   a script with a scope log line. Saving the file never runs it.
2. Review the script. `:NowSync run` saves and asks before running in Global.
   A range on `run` first copies those lines into a new global script.
3. `:NowSync output` shows the last run. During execution `x` opens the
   browser page for cancelling transactions. A timeout can leave the script running.

`:NowSync bg!` uses the current scope folder. `run` refuses non-global files.
Execution requires the [backgroundScripts permission](troubleshooting.md#permissions-and-licences).

## Session

| Command | Action |
| --- | --- |
| `:NowSync status` or `:NowSync` | Request connection details, permissions and the [current set](saving.md#update-set) for the file's instance when available. |
| `:NowSync switch updateset [name]` | Pick an in-progress set. |
| `:NowSync switch application [name]` | Pick an application. `app` is also accepted here. |
| `:NowSync switch domain [name]` | Pick a domain. |
| `:NowSync start`, `:NowSync stop` | Start or stop the bridge. |
| `:NowSync restart`, `:NowSync toggle` | Restart it or toggle its running state. |
| `:NowSync info` | Inspect the file, settings and available actions. |
| `:NowSync workspace` | Open the workspace directory. |

A switch changes the browser session used by subsequent operations.
The optional name filters the picker. Reload open browser pages to see the change.

## Editing tools

| Command | Action |
| --- | --- |
| `:NowSync types` | Install ServiceNow types in the workspace. |
| `:NowSync metadata` | Cache table and property names for completion. |
| `:NowSync schema <table>`, `:NowSync schema! <table>` | Show and cache columns. The second form also lists choices. |
| `:NowSync lint` | Toggle [local JavaScript warnings](configuration.md#local-javascript-warnings). |
| `:NowSync snippet [name]` | Insert a Jelly snippet, for example `:NowSync snippet j:if`. Omit the name for a picker. |
| `:NowSync agent` | Copy a description of the workspace for coding agents. |
| `:NowSync agent install` | Update the marked block in existing instruction files. Create `AGENTS.md` if none exist. |

See [setting up completion](configuration.md#completion).

## NOW SDK apps

Keep the real project directory under the bridge folder. A symlink to an
outside directory will fail. Deploy, pull and preview need `now.config.json`,
a version in `package.json` and `@servicenow/sdk` 4.1 or a later 4.x installed
in the project. SDK source files do not push individually on save.

| Command | Action |
| --- | --- |
| `:NowSync sdk status` or `:NowSync sdk` | Inspect the project, target, local changes and last build. |
| `:NowSync sdk instance [name]` | Set the project's target or choose one. |
| `:NowSync sdk open` | Open the record for the current line's `Now.ID['...']` using generated `keys.ts`. |
| `:NowSync sdk compare` | Compare that record with the last build. |
| `:NowSync sdk check` | List app records changed since the last deploy or pull on that target. Clock differences can hide or add results. |
| `:NowSync sdk preview` | Dry run a pull. Records that cannot be converted to source are omitted. |
| `:NowSync sdk pull` | Bring changes into source. Use `:copen` and `git diff` to review. You cannot select one change. |
| `:NowSync sdk pull!` | Skip Git protection after confirmation. Local edits can be lost. |
| `:NowSync sdk deploy` | Build and install from disk. Watch for approval in the helper tab. |

Deploy and pull (including preview) use Pro or Trial. Back up local changes
before pulling. If deploy reports remote changes, cancel, pull first when
available, or overwrite. A first deploy may lack a comparison. Deploying
unchecked or forcing an overwrite can lose changes on the instance.
