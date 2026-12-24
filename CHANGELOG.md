# Changelog

## Unreleased

### Added

- Start `snu` on Windows through Node, so query arguments arrive unchanged,
  and handle Windows paths and file names. Windows and macOS remain
  untested with a real browser and instance.
- Run the offline tests on Linux, Windows and macOS in CI.
- Open scripts from browser clicks, push on save and review outside changes
  in Pending Saves. Optional Linux services can launch Neovim on demand.
- Show the current update set and warn about Default and inactive sets.
  Offer to send files held during a disconnect.
- Check for remote changes before pushing and offer a diff or a checked overwrite.
- Compare fields across instances, including an editable remote view.
  Browse record history and compare update sets.
- Read system logs, search code, browse scopes and run background scripts.
- Add local JavaScript warnings, server and client API types, instance
  name completion, Jelly snippets, mappings and a context menu.
- Query and edit records, submit batches, manage attachments, call REST
  endpoints and create apps, tables and columns.
- Switch browser session settings, interact with forms, preview pages
  and take screenshots.
- Inspect, deploy and pull NOW SDK apps. Check instance changes and
  compare records with the last build.
- Add workspace instructions for coding agents, health checks and offline tests.

### Changed

- Rename `compare-with` to `compare <instance>`. Keep plain `compare` for history.
- Match plain dev and test patterns at the end of instance names.
- Document the first save, command groups, settings and recovery procedures
  in focused guides and tagged Neovim help.

### Fixed

- Keep text typed while `refresh!` runs. Report a failed local write during
  a refresh and keep the queue entry.
- Watch for outside changes from the first start, before the workspace exists.
- Name the fields an update set entry does not contain instead of reporting a match.
- Use the current file's instance for status and get the application from
  the selected update set. Distinguish explicit access denial in comparisons.
- Push the actual destination of a named write. Serialize queued requests
  per record and keep the contents approved for sending.
- Preserve queued text replaced by a click, ask before replacing local
  changes and retain queue entries across sessions.
- Apply the production guard to `push!` and treat missing verification
  and uncertain write outcomes separately from confirmed saves.
