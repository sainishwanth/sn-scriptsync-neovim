# Comparing scripts

[Command reference](commands.md#comparisons) · [Saving and safety](saving.md)

## Choose a comparison

| What do you want to check? | Run from a synced file |
| --- | --- |
| Has the live field changed? | `:NowSync diff` |
| What did this field look like before? | `:NowSync compare` |
| What is on another instance? | `:NowSync compare acmeuat` |
| Which changes did an update set capture? | `:NowSync updateset` |

For a field comparison, Neovim opens a new diff tab. The other version is
on the left and your working file is on the right. Press `Ctrl-w w` to
switch windows. Use `]c` and `[c` to move between changes.

## Compare two instances

1. Open a mapped field on `acmedev`. Your local edits can still be unsaved.
2. Run `:NowSync compare acmeuat`. Substitute the host prefix, without
   the domain. Tab completion suggests known instances.
3. Check the names above both windows. The other instance starts read-only.
   Use `:NowSync source` to open its record in the browser.

If the target needs a session, open the record there and connect through
SN Utils, then repeat the command. Clicking the icon also opens a local
file for the target. The optional `/token` slash command avoids that extra file.

nowsync first looks for the same table, record ID and field. If the record
is missing, you can choose **Search** to look up the local name in that
table and scope. A single match is used directly. Pick an ID if several
match. Check **DIFFERENT RECORD** and the ID before editing. An unreadable
field or an access denial stops the comparison. An empty field is valid.

## Edit the other instance

Use `:NowSync compare-edit` from either window to toggle remote editing.
To start with editing enabled, use `:NowSync compare! acmeuat`. Without a
name, `:NowSync compare!` reuses the last target or asks if there is no
usable previous target. Plain `:NowSync compare` always uses history.

> [!WARNING]
> In the window marked **EDITABLE**, `:w` writes directly to the named
> instance. There is no local target file, queue or update-set question.
> Check that session's update set first. Saving the right window still uses
> the normal rules for the original instance.

Each remote save asks for confirmation, even on dev. Use `:w` without a
filename. nowsync reads the chosen record again. If the field has changed
since opening or the last confirmed save, the write stops. **Keep edits**
keeps your buffer. **Reload** discards edits and loads the new remote text.
Another change can still land between the read and the write.
Check an unconfirmed write in the browser before retrying.

Toggle editing off to return to read-only mode. If there are unsaved
remote changes, you must confirm discarding them first. The window labels
use `NowSyncCompareLocal`, `NowSyncCompareRemote` and `NowSyncCompareEditable`.

## History and update sets

`:NowSync compare` looks for different readable text, preferring completed
local update sets, then saved versions, then other entries. It checks up to
40 candidates. `:NowSync history` lists up to 100 saved versions and 100
customer updates. Entries show what was captured. They do not prove that
a set was applied.

| View | Keys |
| --- | --- |
| `:NowSync history` | `r` recommended comparison, `o` source, `R` reread, `V` versions in browser, `U` customer updates in browser |
| `:NowSync updateset [name]` | Pick a set. `*` marks local files. `p` opens or pulls the live record and `o` opens the update in the browser. |
| `:NowSync updateset!` | Choose two sets. Review records in both or only one. `p` and `o` work here too. |

Listing and the recommended comparison do not need Pro. **SN Utils Pro
or Trial** is required for Enter on a chosen history entry, `a` for all
local fields in history, and Enter to compare a set entry against local
files or a shared record between sets. Set lists include up to the newest
1,000 updates per set. The local set comparison checks saved files on disk.
A message names local fields that the captured update does not contain.
Use `o` to inspect the update in the browser.

Use `:NowSync source` in a history diff to open its update set or version.
In an update-set list, use `o` instead.
