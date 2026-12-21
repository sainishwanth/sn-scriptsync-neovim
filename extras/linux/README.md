# Linux extras (optional)

By default the plugin starts the bridge itself and opens browser clicks in a Neovim that is
already running. These files keep the bridge running all the time and open a Neovim window
when you click the icon with no Neovim open.

```
install -Dm755 nowsync-open ~/.local/bin/nowsync-open
mkdir -p ~/Documents/sn-scriptsync ~/.sn-scriptsync ~/.config/systemd/user
cp snu-bridge.service nowsync-open.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now snu-bridge.service nowsync-open.service
```

`nowsync-open.service` needs your session environment (WAYLAND_DISPLAY / DISPLAY) in the systemd
user manager. This is automatic under UWSM, GNOME and KDE. Elsewhere, run `nowsync-open` from your
WM autostart instead (Hyprland: `exec-once`, Sway: `exec`).

Window focusing is supported on Hyprland, Sway and X11 (wmctrl). The window class is
`dev.nowsync.nvim` (override with NOWSYNC_CLASS), which you can match in window rules.

Remove:

```
systemctl --user disable --now snu-bridge.service nowsync-open.service
```
