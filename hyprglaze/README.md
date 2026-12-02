# Hyprglaze Wallpaper · Noctalia plugin

Effect, theme and Shadertoy control for the
[hyprglaze](https://github.com/Denyl911/hyprglaze) wallpaper daemon, in a
Noctalia panel, bar widget and control-center shortcut.

Status: M4 (skeleton) — read-only overview plus the data plumbing. The
effect/theme/Shadertoy pickers and Apply flow land in M5. The design and
contract live in
[`docs/noctalia-integration.md`](https://github.com/Denyl911/hyprglaze/blob/master/docs/noctalia-integration.md).

## What it does

- Polls `hyprglaze --dump -j` and `pgrep -af hyprglaze` through the service and
  publishes one plain snapshot via `noctalia.state`:
  per-output effect/theme/shader, resolved by the daemon's own per-output
  overrides, plus instance pid and status-file health
  (`ok`, `error`, `stale`, `starting`, `stopped`, `config-error`).
- Shows the focused output's effect in the bar and opens the panel from the
  widget or the control-center tile.
- Disables Noctalia's own wallpaper surface on outputs where hyprglaze runs
  (`hide_noctalia_wallpaper`, runtime-only, re-applied by the service) so the
  two backgrounds do not fight.
- Optionally starts an instance on connected outputs that have none
  (`auto_start_missing`), throttled to one attempt per output per 10 s.
- Never rewrites the TOML by hand: applies go through `hyprglaze --set`
  (atomic, comment-preserving) once M5 wires the pickers.

## Requirements

- hyprglaze (with `--set`, `--dump -j`, `--status-file`), Hyprland with the Lua
  config manager.
- Noctalia plugin API 43 or newer (built and tested on 5.6.0).

## Install

Local development:

```sh
cp -r hyprglaze ~/.local/share/noctalia/plugins/
noctalia msg plugins list
noctalia msg plugins enable Denyl911/hyprglaze
```

As a source: add this repository as a `path` or `git` source in
**Settings → Plugins → Add source**.

Then add the **Hyprglaze** bar widget from the Add-widget picker, add the
control-center shortcut, and open the panel with:

```sh
noctalia msg panel-toggle Denyl911/hyprglaze:picker
```

## Events

```sh
noctalia msg plugin Denyl911/hyprglaze:state all refresh
noctalia msg plugin Denyl911/hyprglaze:state all selftest   # writes selftest.json to the plugin data dir
```