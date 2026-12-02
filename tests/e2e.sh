#!/bin/bash
# End-to-end checks for the plugin repo:
#   1. Lua unit suite (pure libs + service with stubs)
#   2. noctalia plugins lint
#   3. The plugin's own kill pattern is exact (DP-1 never matches DP-10)
#   4. Nested Hyprland + a real hyprglaze daemon: one `--set` batch (the argv
#      shape the panel sends) hot-reloads the daemon once, the status file
#      reports it, and `--dump -j` agrees.
#
# The nested part needs a running Hyprland session; without one it is skipped.
set -u
cd "$(dirname "$0")/.." || exit 1

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

lua tests/run.lua . >/tmp/hg-plugin-tests.log 2>&1 || { cat /tmp/hg-plugin-tests.log; fail "lua suite"; }
ok "lua suite ($(tail -1 /tmp/hg-plugin-tests.log))"

noctalia plugins lint hyprglaze >/tmp/hg-plugin-lint.log 2>&1 || { cat /tmp/hg-plugin-lint.log; fail "lint"; }
ok "noctalia plugins lint"

# The pattern comes from the plugin's own module, not a copy in the test.
PATTERN=$(lua - <<'LUA'
_G.noctalia = { getenv = function() return nil end }
local instances = dofile("hyprglaze/lib/instances.luau")
io.write(instances.kill_pattern("DP-1"))
LUA
) || fail "pattern builder"
echo "hyprglaze --config /c --output DP-1" | grep -Eq "$PATTERN" || fail "pattern misses DP-1"
if echo "hyprglaze --config /c --output DP-10" | grep -Eq "$PATTERN"; then fail "pattern matches DP-10"; fi
ok "kill pattern exact (DP-1 ≠ DP-10)"

HG=${HG_BIN:-$(command -v hyprglaze || true)}
[ -n "$HG" ] || fail "hyprglaze not on PATH (set HG_BIN)"

# The daemon resolves "shaders/<effect>.frag" relative to its CWD or
# /usr/share/hyprglaze. Find a data root so the test does not depend on how the
# binary was installed (system install or a sibling source checkout).
DATA_ROOT=${HG_DATA:-}
if [ -z "$DATA_ROOT" ]; then
  for candidate in /usr/share/hyprglaze "$PWD/../hyprglaze" "$PWD"; do
    if [ -f "$candidate/shaders/windowglow.frag" ]; then DATA_ROOT=$candidate; break; fi
  done
fi
[ -n "$DATA_ROOT" ] || fail "hyprglaze data dir with shaders/ not found (set HG_DATA)"
"$HG" --help | grep -q -- '--set' || fail "hyprglaze lacks --set (update it)"
"$HG" --help | grep -q -- '--dump' || fail "hyprglaze lacks --dump (update it)"

# Thumbnail generation is headless and needs no compositor.
if "$HG" --help | grep -q -- '--preview'; then
  PREV=$(mktemp -d /tmp/hg-preview.XXXXXX)
  timeout 90 "$HG" --preview "$PREV/p.png" --effect windowglow --preview-size 320x180 --preview-frames 60 >/dev/null 2>&1 ||
    { rm -rf "$PREV"; fail "preview render"; }
  [ -s "$PREV/p.png" ] || { rm -rf "$PREV"; fail "preview PNG missing"; }
  jq -e '.blank == false and .stddev > 0' "$PREV/p.png.json" >/dev/null 2>&1 ||
    { cat "$PREV/p.png.json" 2>/dev/null; rm -rf "$PREV"; fail "preview sidecar"; }
  rm -rf "$PREV"
  ok "preview PNG + sidecar"
else
  echo "skip preview e2e (hyprglaze lacks --preview)"
fi

if [ -z "${WAYLAND_DISPLAY:-}" ] || [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  echo "skip nested e2e (not inside a Wayland Hyprland session)"
  echo "all e2e checks passed"
  exit 0
fi

OUT=$(mktemp -d /tmp/hg-plugin-e2e.XXXXXX)
HOST_SIG=$HYPRLAND_INSTANCE_SIGNATURE
NESTED_SIG=""
cleanup() {
  timeout 5 pkill -f "$OUT/hyprglaze.toml" 2>/dev/null
  timeout 5 pkill -f "$HYPR_CFG" 2>/dev/null
  sleep 0.4
  timeout 5 pkill -9 -f "$HYPR_CFG" 2>/dev/null
  if [ -n "$NESTED_SIG" ] && [ "$NESTED_SIG" != "$HOST_SIG" ]; then
    rm -rf "${XDG_RUNTIME_DIR:?}/hypr/$NESTED_SIG"
  fi
  rm -rf "$OUT"
}
trap cleanup EXIT INT TERM

mkdir -p "$OUT/cfg/hypr"
HYPR_CFG="$OUT/cfg/hypr/hyprland.lua"
cp tests/hyprland.lua "$HYPR_CFG"
BEFORE=$(hyprctl -j instances 2>/dev/null | jq -r '.[].instance')

# setsid + closed stdin: the compositor must never hold the caller's stdout
# (a `| tail` on this script would otherwise wait forever) and must not die with
# the script's process group.
setsid env -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
  WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
  HYPRLAND_NO_SD_VARS=1 HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_CRASHREPORTER=1 \
  XDG_CONFIG_HOME="$OUT/cfg" XDG_STATE_HOME="$OUT/state" XDG_CACHE_HOME="$OUT/cache" \
  Hyprland -c "$HYPR_CFG" </dev/null >"$OUT/hyprland.log" 2>&1 &

for _ in $(seq 1 80); do
  if [ -n "$BEFORE" ]; then
    NESTED_SIG=$(hyprctl -j instances 2>/dev/null |
      jq -r --arg host "$HOST_SIG" '.[]|select(.instance != $host)|.instance' |
      grep -vxF -e "$BEFORE" | head -1)
  else
    NESTED_SIG=$(hyprctl -j instances 2>/dev/null |
      jq -r --arg host "$HOST_SIG" '.[]|select(.instance != $host)|.instance' | head -1)
  fi
  [ -n "$NESTED_SIG" ] && break
  pgrep -f "$HYPR_CFG" >/dev/null || { tail -20 "$OUT/hyprland.log"; fail "nested Hyprland exited"; }
  sleep 0.25
done
[ -n "$NESTED_SIG" ] || fail "nested Hyprland never registered"
[ "$NESTED_SIG" != "$HOST_SIG" ] || fail "nested resolved to the host instance"
NESTED_WL=$(hyprctl -j instances | jq -r --arg s "$NESTED_SIG" '.[]|select(.instance==$s)|.wl_socket')

CFG=$OUT/hyprglaze.toml
STATUS=$OUT/status.json
printf 'effect = "windowglow"\ntheme = "Rosé Pine"\n' >"$CFG"

( cd "$DATA_ROOT" && exec setsid env -u DISPLAY WAYLAND_DISPLAY="$NESTED_WL" HYPRLAND_INSTANCE_SIGNATURE="$NESTED_SIG" \
  "$HG" --config "$CFG" --output WAYLAND-1 --status-file "$STATUS" </dev/null ) >"$OUT/daemon.log" 2>&1 &

for _ in $(seq 1 60); do [ -f "$STATUS" ] && break; sleep 0.2; done
[ -f "$STATUS" ] || { tail -30 "$OUT/daemon.log"; fail "daemon never wrote its status file"; }
jq -e '.ok == true and .effect == "windowglow" and .reload_seq == 0' "$STATUS" >/dev/null ||
  { cat "$STATUS"; fail "initial status"; }
ok "daemon up (nested, windowglow)"

# One --set batch, exactly the argv shape lib/apply builds for the panel.
timeout 20 "$HG" --config "$CFG" --output WAYLAND-1 \
  --set 'effect="fire"' --set 'theme="Nord"' >/dev/null 2>&1 || fail "--set failed"
sleep 1
jq -e '.ok == true and .effect == "fire" and .theme == "Nord" and .reload_seq == 1' "$STATUS" >/dev/null ||
  { cat "$STATUS"; fail "status after set"; }
ok "status after set (effect=fire, theme=Nord, reload_seq=1)"

RELOADS=$(grep -c 'config changed, reloading' "$OUT/daemon.log" || true)
[ "$RELOADS" = "1" ] || { grep -n 'reloading' "$OUT/daemon.log"; fail "expected exactly one reload, got $RELOADS"; }
ok "one reload for the batch"

timeout 15 "$HG" --config "$CFG" --output WAYLAND-1 --dump -j |
  jq -e '.version == 1 and .output == "WAYLAND-1" and .effect == "fire" and .theme == "Nord"' >/dev/null ||
  fail "dump disagrees with the applied config"
ok "dump -j reflects the applied config"

# Clean exit removes the status file (supervisors rely on it).
timeout 5 pkill -TERM -f "$CFG" 2>/dev/null
for _ in $(seq 1 50); do [ -f "$STATUS" ] || break; sleep 0.1; done
[ -f "$STATUS" ] && fail "status file survived a clean exit"
ok "status file removed on clean exit"

echo "all e2e checks passed"