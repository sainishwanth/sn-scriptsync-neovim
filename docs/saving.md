# Saving and safety

[Commands](commands.md) · [Options](configuration.md) · [Troubleshooting](troubleshooting.md)

## Choose what to send

A push writes a local file to a field on an existing record. In a synced
file, run `:NowSync info` to check the instance, scope, record ID and field.

| Action | Default result |
| --- | --- |
| `:w` on the current file | Save locally and start a push. `:w other/path` uses the destination if it is a synced file. |
| `:wa` or several writes together | Save locally and hold the files for review. When quitting, you may get an offer to push them. |
| Change a watched file with Git or another editor | Queue the change. The timer is off by default. |
| `:NowSync push` or `:NowSync push!` | Save if modified and push the current file. Both use the same checks. |
| `:NowSync autopush` | Toggle push on save for this session. Turning it back on selects `true`. |
| `:wq` | Start a normal single-file push. On exit Neovim waits up to `exit_timeout` for busy queue work. Check outstanding approvals separately. |

A single auto-save looks like `:w`. Use `push_on_save = false` to hold
normal file saves. Keep `sync_delay = 0` to review outside changes yourself.
These settings do not control JSON forms or [editable comparisons](comparing.md#edit-the-other-instance).

## Review the queue

Open `:NowSync queue` for **Pending Saves**. Each row shows a state and,
when available, a reason. Press `g?` for keys or `q` to close.

![Pending Saves lists GroupUtils and MailUtils under acmedev/global, both pending](images/queue.png)

Both scripts are waiting to be sent to `acmedev`. Move to one row, press
`c` to compare it with the instance, then return to the list and press
`s` to send just that file.

| State | What to do |
| --- | --- |
| `pending` | Review the outside change. It can go on the timer. |
| `held` | Read the reason. Press `c` to compare, Enter to open or `s` to send one file. |
| `new` | No record ID. Pull the existing record or use `:NowSync create` for a new one. |
| `waiting` / `syncing` | Wait for the record's turn or for checks and the request to finish. |
| `approval` | Respond in the helper tab. nowsync polls for the result. |
| `changed` | The disk file changed during a push. Check the newer contents. |
| `failed` | Fix the reported problem before sending again. |
| `unconfirmed` | Check the record on the instance before any retry. |

- `S` or `:NowSync sync` sends eligible entries across instances, **including
  held, failed and unconfirmed files**. It skips new, waiting and in-flight entries.
  Check uncertain results first. Sync reads files from disk, excluding unsaved edits.
- `d` removes a row. `D` or `:NowSync clear` asks to clear the list.
  Files stay on disk. Clearing cannot undo requests already sent.
- `p` or `:NowSync pause` pauses or resumes a configured timer. A write
  failure can pause it. Only unheld pending or changed files qualify.

Neovim saves queue paths and reasons in `stdpath("state")/nowsync/queue.json`.
After a restart or crash, surviving entries from closed sessions return
held. The queue file contains no script backup. Check any record that was
still waiting for an answer.

## After a disconnect

1. Connect again on the same instance. Click the icon on a **different**
   field to avoid replacing your local file, or use the optional `/token`
   slash command. Keep the helper tab open.
2. A browser click or a successful foreground request for that instance
   (try `:NowSync status`) can trigger one offer for the disconnected files.
   Background statusline reads do not trigger it.
3. **Send now** sends just the files still held for that disconnect, with
   the normal checks. **Show queue** opens the list. **Later** leaves them
   there for manual review. Only **Send now** starts a push.

The offer excludes uncertain writes and unrelated holds. It is once per
group in this session. A new disconnect or restoring the queue can bring it back.

## Checks before a push

By default, `:w` on an existing field goes through these checks in order.
If you cancel a question, or a read or write fails, the file stays in
[Pending Saves](#review-the-queue).

```mermaid
flowchart TD
    A[":w saves the file on disk"] --> B["Instance name not dev or test?<br>Asks first"]
    B --> C["Text already the same?<br>Stops, nothing to send"]
    C --> D["Default or inactive update set?<br>Asks first"]
    D --> E["Changed on the instance?<br>Asks first"]
    E --> F["Writes the field and checks the result"]
    F --> G["Shows Pushed"]
```

In words: check the instance name, skip unchanged text, check the update
set, check for a conflict, write, then verify. Choosing **Overwrite** in a
conflict runs the checks again before writing.

### Production guard

Check the host prefix before confirming. The guard uses the instance name
as a hint. It cannot detect a production system with a dev-like name.
Manual pushes, browser session switches and SDK deploys ask on names outside
[`safe_instance_patterns`](configuration.md#instance-names). The default
answer is No. The timer skips these instances. A typed `:wq` can still ask
about production. During final exit, writes needing this approval stay held.

Creates, background runs, edits on the other side of a comparison, and
record, batch, attachment, REST and form writes ask even on dev.
The next two checks apply to queued field pushes, including direct `:w`
on a synced file. Check the browser selection yourself for other writes.

### Update set

An update set collects changes in ServiceNow. Check `:NowSync status`
from the file. The application shown belongs to the selected set.
A [statusline](configuration.md#statusline) marks Default or any state
other than `in progress` with `!`.

With `update_set_check = true`, a push reads the selected set ID. It can
reuse details for the same non-default, in-progress set for up to a minute.
If the set cannot be checked, nowsync warns once per session and continues.
A scope difference can appear in the warning but does not trigger one by itself.

With conflict checking on, matching fields skip the write and the set
question. For other readable fields, the set question comes before any
conflict question. If the set is marked `!`, choose one of the following.

| Choice | Result |
| --- | --- |
| Cancel | Leave the files held. |
| Switch update set | Choose an in-progress set. Push manually after switching. |
| Save anyway | Continue the checks. Allow this instance and set ID until Neovim exits. |

Timers and `:wq` hold files needing this decision without opening a picker.
`update_set_check = false` disables the question but keeps the display.

### Conflicts

![TicketUtils changed on acmedev and Neovim offers Cancel, Show diff or Overwrite](images/conflict.png)

The push stopped because the field changed on `acmedev`. Choose **Show diff**
to inspect the other edit before deciding what to keep.

With `conflict_check = true`, nowsync reads the instance fields before
writing. It compares them with your saved text and the last known instance
version. Only hashes persist in `stdpath("state")/nowsync/known`, keyed by
path and record ID. Comparison ignores CRLF versus LF and one final newline.
Writes use the original bytes.

1. Matching text needs no write. A failed or incomplete read holds the file.
2. If the instance still matches the known version, your change can go ahead.
   If the instance changed or there is no baseline and the texts differ,
   the file stays queued. Older workspace files can need this first decision.
3. Choose **Cancel** to leave it held, **Show diff** to inspect both sides,
   or **Overwrite** to check again and send if the remote version still
   matches the one you approved. Review the disk file first. Overwrite
   starts a new push from disk.

Multiple-file sync, timers and exit hold conflicts without a conflict
dialog. Use `s` on one row to resolve it. Setting `conflict_check = false`
skips this read, including the check for identical text.

> [!WARNING]
> Another writer can still change the field between the final read and
> the write. That edit can be lost. Coordinate before overwriting shared work.

## Confirm the result

The queue groups fields of one record into a request and serializes requests
for that record within this Neovim. For a single field, `snu` can verify the
write by reading it back. For grouped fields, nowsync checks the saved values
in the response. A zero exit code alone is insufficient.

A timeout, lost answer, failed verification or different returned value can
mean **unconfirmed**. The write may have happened. Check the record with
`:NowSync browser` or `:NowSync diff` before trying again. There is no
automatic retry of an unconfirmed write.

For a [batch](commands.md#records-and-batches), successful rows stay written.
With a row report, the retry buffer keeps only failed or unattempted rows.
Unknown outcomes appear in the report. Check them on the instance. Without
a report the original buffer can remain, so do not resubmit it blindly.

## Protect local changes

- A click writes to disk before Neovim sees it. If the queue holds different
  text, nowsync tries to save that copy in `stdpath("state")/nowsync/backup/`
  and reports the path. It leaves a modified buffer open without reloading.
- `refresh` asks before replacing local changes or an unfamiliar disk
  version. A clean file matching what this session last synced can be replaced
  without a question. If the file can't be written, you get an error and
  the queue entry stays.
- `refresh!` covers all code fields on the record. Text you type while it
  runs stays in the buffer, and a message names the file. The disk file then
  has the instance version, so use `:NowSync diff` before you save.
- Pull and scope operations check for queued files and modified buffers.
  Opening a search result or update also checks for unmapped local work
  before pulling missing files. Back up other edits first and wait for
  the operation to finish before editing those files again.
