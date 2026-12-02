# Hyprglaze Wallpaper · Noctalia plugin

Effect, theme and Shadertoy control for the
[hyprglaze](https://github.com/Denyl911/hyprglaze) wallpaper daemon, in a
Noctalia panel, bar widget and control-center shortcut.

Status: complete — effect, theme and Shadertoy pickers per output with real
thumbnails and a staged, atomic Apply; per-output instance actions; health in
the panel, widget and launcher; a “Noctalia (live)” theme generated from the
shell palette and kept in sync; unit suite plus a nested-Hyprland e2e. The
design and contract live in
[`docs/noctalia-integration.md`](https://github.com/Denyl911/hyprglaze/blob/master/docs/noctalia-integration.md).

## What it does

- Polls `hyprglaze --dump -j` and `pgrep -af hyprglaze` through the service and
  publishes one plain snapshot via `noctalia.state`:
  per-output effect/theme/shader, resolved by the daemon's own per-output
  overrides, plus instance pid and status-file health
  (`ok`, `error`, `stale`, `starting`, `stopped`, `config-error`).
- Shows the focused output's effect in the bar and opens the panel from the
  widget or the control-center tile.
- Effect and Shadertoy cards carry real thumbnails rendered headlessly by
  `hyprglaze --preview` (cached in the plugin data dir, generated for the
  visible page only). A flat render is detected from the sidecar and shown as
  “no preview” instead of a blank card. Thumbnails are 320×180 with a few
  frames each; one job runs at a time with a 400 ms pause, the queue is capped
  at 8, and queued work is dropped when the picker closes or changes page/tab.
  `generate_previews = false` disables generation entirely on slow machines.
  Each render is bounded by `timeout` and lowered with `nice`; Refresh drops
  failed states so they retry.
- Shader sources come from `shader_dirs`, the current shader's directory and a
  persistent history of every directory that produced shaders (up to 8), so
  switching between libraries does not hide the other one. Duplicate names
  across libraries are listed once, and `shadertoy` sorts first while
  `ai-buddy` sorts last in the effect picker.
- “Noctalia (live)” in the theme picker is generated from the shell palette;
  the service rewrites it when the palette changes and nudges the outputs that
  use it, so the wallpaper follows the shell theme.
- Disables Noctalia's own wallpaper surface on outputs where hyprglaze runs
  (`hide_noctalia_wallpaper`, runtime-only, re-applied by the service) so the
  two backgrounds do not fight.
- Optionally starts an instance on connected outputs that have none
  (`auto_start_missing`), throttled to one attempt per output per 10 s.
- Applies through `hyprglaze --set` only (one atomic, comment-preserving
  write per Apply); the panel stages picks per output and never rewrites the
  TOML by hand.
- Shadertoy tab: picks a `.frag` from `shader_dirs` plus the current shader's
  own directory (zero-config sibling discovery), with per-output
  `channel0..3` image paths and the `audio` iChannel0 toggle.

## Instance actions

The panel's **Instance** tab shows the pid, reload counter and status-file
health for the selected output. **Start** launches
`hyprglaze --config … --output <name>` (fire-and-forget; the service reports
when it appears). **Stop** takes two clicks — the first arms it for five
seconds — and kills by the anchored `--output <name>( |$)` pattern, so `DP-1`
never matches `DP-10`. Instances launched without `--output` are never
addressed.

## Launcher

Type `hg` in the launcher: the top level offers **Open panel** and **Refresh**,
typing filters effects (`hg fire`) and `hg theme <name>` filters themes;
selecting one applies it to the focused output through the same atomic
`--set` contract.

## Testing

```sh
lua tests/run.lua .     # unit checks for the pure modules and the service
tests/e2e.sh            # unit + lint + a real daemon in a nested Hyprland
noctalia plugins lint hyprglaze
```

`tests/e2e.sh` renders one thumbnail (PNG + sidecar) and, inside Hyprland,
applies one `--set` batch to a nested daemon, then asserts the status file
(`effect`, `theme`, `reload_seq == 1`), a single hot reload and that
`--dump -j` agrees; the nested part is skipped outside Hyprland.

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

As a source:

```sh
noctalia msg plugins source add hyprglaze git https://github.com/Denyl911/noctalia-hyprglaze
noctalia msg plugins enable Denyl911/hyprglaze
```

or add this repository as a `path` source in **Settings → Plugins → Add
source** for local development.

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