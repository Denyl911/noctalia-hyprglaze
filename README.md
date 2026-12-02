# noctalia-hyprglaze

Noctalia plugin for the [hyprglaze](https://github.com/Denyl911/hyprglaze)
wallpaper daemon: **effects, themes and Shadertoy per output** (shader,
`channel0..3`, audio), **real thumbnails** rendered headlessly by
`hyprglaze --preview`, a **“Noctalia (live)” theme** that follows the shell
palette, instance start/stop with a two-click confirm, health for every
monitor, a bar widget, a control-center shortcut and a launcher provider
(`hg`).

The plugin lives in [`hyprglaze/`](hyprglaze/) and is indexed by
[`catalog.toml`](catalog.toml). Design and the CLI contract it depends on:
[`docs/noctalia-integration.md`](https://github.com/Denyl911/hyprglaze/blob/master/docs/noctalia-integration.md).

## Install

As a source (recommended for users):

```sh
noctalia msg plugins source add hyprglaze git https://github.com/Denyl911/noctalia-hyprglaze
noctalia msg plugins enable Denyl911/hyprglaze
```

For local development, a `path` source follows your checkout:

```sh
noctalia msg plugins source add hyprglaze-dev path ~/Downloads/noctalia-hyprglaze
noctalia msg plugins enable Denyl911/hyprglaze
```

Then add the **Hyprglaze** bar widget from the Add-widget picker (optional) and
open the panel:

```sh
noctalia msg panel-toggle Denyl911/hyprglaze:picker
```

Requirements: hyprglaze with `--set` / `--dump -j` / `--status-file`
(Hyprland with the Lua config manager), Noctalia ≥ the shipped `plugin_api`.

## Development

```sh
lua tests/run.lua .          # 116 unit checks, no shell needed
tests/e2e.sh                 # unit suite + lint + nested Hyprland daemon run
noctalia plugins lint hyprglaze
```

The e2e script boots a nested Hyprland, runs a real `hyprglaze` pinned to that
output, applies one `--set` batch (the argv shape the panel sends), and checks
the status file, reload count and `--dump -j`. It skips the nested part outside
a Hyprland session. Set `HG_BIN` / `HG_DATA` when the daemon or its `shaders/`
directory are not in the usual places.

## Layout

```
catalog.toml            source-repo index (id, version, plugin_api, tags)
hyprglaze/plugin.toml   manifest + settings
hyprglaze/*.luau        panel, widget, shortcut, launcher, service
hyprglaze/lib/          pure modules (config, fmt, inventory, pending,
                        shaders, snapshot, status, instances, actions, health)
hyprglaze/translations/ en.json, es.json
tests/                  run.lua (unit), e2e.sh + hyprland.lua (nested)
```

## License

MIT © 2026 Denyl911. See [LICENSE](LICENSE).