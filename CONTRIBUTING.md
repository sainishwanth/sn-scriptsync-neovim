# Contributing

## Run the tests

From the repository root, run the full suite or name one spec.

```sh
nvim -l tests/run.lua
nvim -l tests/run.lua queue
nvim -l tests/run.lua docs
git diff --check
```

The runner uses temporary workspaces and `tests/stub_snu.lua`. Keep tests
offline. Add cases in `tests/*_spec.lua` and use `T.fresh()` for plugin
tests. The process spec builds ignored `doc/tags`. The docs spec builds
tags only on a temporary copy.

## Windows process tests

The fake npm package needs Node on PATH. On Neovim 0.13.0 the installed
runtime uses `$VIMRUNTIME/lua/vim/_core/system.lua`. On Windows, `spawn`
calls `exepath`, converts separators and passes the executable to
`uv.spawn` with the remaining arguments separate. There is no batch
interpreter in that Lua path. An executable lookup alone cannot prove
a shim starts. The 0.10 runtime (`lua/vim/_system.lua`) was unavailable
locally, so its Windows lookup, shim launch and quoting remain unverified.
The Ubuntu 0.10 job checks Linux compatibility only.

## Regenerate the screenshots

1. Put Neovim, Python 3, tmux and Chrome or Chromium on your PATH.
   Leave the `nowsync-demo` tmux server name free. The renderer stops
   that server after each scene.
2. From the repository root, run `python3 scripts/screenshots/render.py`
   to replace all seven PNGs in `docs/images/`.
   To update just two, run `python3 scripts/screenshots/render.py compare logs`.
3. Check the new images for clipped text and match the captions and alt
   text to the output. Run `nvim -l tests/run.lua docs`.

[demo.lua](scripts/screenshots/demo.lua) supplies fictional records and
routes CLI calls to the test stub. [render.py](scripts/screenshots/render.py)
captures the terminal and renders each PNG. Edit the
[overview drawing](docs/images/overview.svg) separately.

## Find the code

- `plugin/nowsync.lua` registers the command and mappings. In `lua/nowsync/`,
  `init.lua` dispatches commands and handles completion. `config.lua` sets defaults.
- `path.lua` maps files to records. `watch.lua` handles clicks and `monitor.lua`
  watches external changes. Follow `save.lua` into `queue.lua` for pushes.
- `util.lua` calls the public CLI. `errors.lua` handles review and uncertain
  results. Use `view.lua` for lists and `form.lua` for JSON input.
- Update the [command reference](docs/commands.md), [options](docs/configuration.md)
  and [offline help](doc/nowsync.txt) alongside changes.

## Protect instance data

Resolve the target before any write. Use `guard.confirm` and keep No as
the default. Preserve [queue checks](docs/saving.md#checks-before-a-push)
and confirm direct record and form edits even on dev. Send only the
reviewed data. Wait for pending reviews and verify results. Never retry
an uncertain write automatically. Test cancellation, timeouts and conflicts.

Keep real scripts, tokens and instance data out of fixtures and commits.
Use the public `snu` interface. Do not copy or bundle SN Utils code.
