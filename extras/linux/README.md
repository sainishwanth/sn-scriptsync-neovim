# Optional Linux launcher

Use these user services to keep the bridge running and open a dedicated
Neovim terminal on a ScriptSync click. Later clicks reuse that window.
The [normal setup](../../README.md#quick-start) needs neither service.

## Install

1. Install the plugin and CLI as in the quick start. Check that `snu`,
   Node.js, Neovim and a terminal are on the services' PATH. The supplied
   units use `~/.local/bin`, `/usr/local/bin`, `/usr/bin` and `/bin`.
2. Stop any standalone bridge with `:NowSync stop`. In the plugin options,
   let systemd manage the bridge and the launcher open clicked files.

   ```lua
   require("nowsync").setup({
     auto_start_bridge = false,
     open_on_push = false,
     restart_cmd = { "systemctl", "--user", "restart", "snu-bridge.service" },
   })
   ```

   With lazy.nvim, put those three fields in `opts` instead. Restart Neovim.
3. From `extras/linux` in this repository, run the following commands.
   Check for existing files first. The install and copy commands replace them.

   ```sh
   install -Dm755 nowsync-open ~/.local/bin/nowsync-open
   mkdir -p ~/Documents/sn-scriptsync ~/.sn-scriptsync ~/.config/systemd/user
   cp snu-bridge.service nowsync-open.service ~/.config/systemd/user/
   systemctl --user daemon-reload
   systemctl --user enable --now snu-bridge.service nowsync-open.service
   ```

## If the terminal does not appear

Check `systemctl --user status snu-bridge.service nowsync-open.service`.
The user manager needs `WAYLAND_DISPLAY` or `DISPLAY`. If it lacks the
graphical environment, disable the launcher service and start
`~/.local/bin/nowsync-open` from your window manager's autostart instead.

The launcher tries ghostty, kitty, foot, alacritty and wezterm, then xterm.
Set `NOWSYNC_TERMINAL` to choose one. It tries to focus the window using
Hyprland, Sway or `wmctrl`. The default class is `dev.nowsync.nvim`
(override with `NOWSYNC_CLASS`). If you change paths, match `NOWSYNC_ROOT`
and `NOWSYNC_LOG` to the bridge unit and [plugin options](../../docs/configuration.md#workspace-and-bridge).

## Disable

```sh
systemctl --user disable --now snu-bridge.service nowsync-open.service
```

Remove the three overrides above and restart Neovim to resume normal startup.
