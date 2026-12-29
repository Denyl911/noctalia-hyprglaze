--!nonstrict
-- Headless [[service]]: keeps a snapshot of the hyprglaze daemon in plugin
-- state. The widget, shortcut and panel only read that snapshot; this entry
-- owns the polling, the health checks and the wallpaper suppression.
--
-- Events (noctalia msg plugin Denyl911/hyprglaze:state all <event>):
--   refresh   poll now
--   selftest  write the last snapshot to the plugin data dir

local apply = require("./lib/apply.luau")
local config = require("./lib/config.luau")
local dump = require("./lib/dump.luau")
local fmt = require("./lib/fmt.luau")
local instances = require("./lib/instances.luau")
local noctalia_theme = require("./lib/noctalia_theme.luau")
local snapshot = require("./lib/snapshot.luau")
local status = require("./lib/status.luau")

local START_THROTTLE_MS = 10000

local function setting_int(key, fallback)
  local v = noctalia.getConfig(key)
  if type(v) == "number" then return v end
  return fallback
end

local function setting_bool(key, fallback)
  local v = noctalia.getConfig(key)
  if type(v) == "boolean" then return v end
  return fallback
end

-- Plugin settings are global; the daemon is per-output. The snapshot holds
-- each output's resolved cursor values, so a key is only rewritten when it
-- actually differs there (no clobbering manual TOML edits on every poll).
local cursor_sig = nil

local function setting_double(key, fallback)
  local v = noctalia.getConfig(key)
  if type(v) == "number" then return v end
  return fallback
end

local function sync_cursor(snap)
  local sens = setting_double("cursor_sensitivity", 1.0)
  if sens < 0 or sens > 3 then sens = 1.0 end
  local ignore = setting_bool("cursor_ignore_in_window", false)
  local sig = tostring(sens) .. "|" .. tostring(ignore)
  -- Adopt the signature from the first snapshot without writing: the
  -- settings are the declared defaults then, and a dump that lacks the
  -- cursor block must not trigger writes either.
  if cursor_sig == nil then
    cursor_sig = sig
    return
  end
  if sig == cursor_sig then return end
  cursor_sig = sig
  for _, out in ipairs(snap.outputs or {}) do
    local cur = out.cursor or {}
    local changes = {}
    if cur.sensitivity ~= sens then
      changes[#changes + 1] = { key = "cursor.sensitivity", value = sens }
    end
    local cur_ignore = cur.ignore_in_window == true
    if cur_ignore ~= ignore then
      changes[#changes + 1] = { key = "cursor.ignore_in_window", value = ignore }
    end
    if #changes > 0 then
      local sent = apply.run(config_path, out.name, changes, function(result)
        if not result or result.exitCode ~= 0 then cursor_sig = nil end
      end)
      if not sent then cursor_sig = nil end
    end
  end
end

local function poll_interval()
  local ms = setting_int("poll_ms", 2000)
  if ms < 500 then ms = 500 end
  if ms > 10000 then ms = 10000 end
  return ms
end

noctalia.setUpdateInterval(poll_interval())

local config_path = config.resolve()
local installed = noctalia.commandExists("hyprglaze")
local started = {}
local last = nil
local last_key = nil
local last_theme_sig = nil
local wallpaper_off = {}

-- Identical poll results must not republish: every publish re-renders the
-- panel/widget/shortcut. Only updated_ms differs between identical polls,
-- and a failed encode falls back to publishing (safe direction).
local function publish(snap)
  local copy = {}
  for k, v in pairs(snap) do
    if k ~= "updated_ms" then copy[k] = v end
  end
  local ok, key = pcall(function() return noctalia.json.encode(copy) end)
  if not ok or type(key) ~= "string" then key = nil end
  if key ~= nil and key == last_key then return end
  last_key = key
  last = snap
  noctalia.state.set("hyprglaze", snap)
end

local function read_instances(cb)
  if not noctalia.commandExists("pgrep") then
    cb({})
    return
  end
  noctalia.runAsync({ "pgrep", "-af", "hyprglaze" }, function(result)
    local text = ""
    if result and result.exitCode == 0 then text = result.stdout or "" end
    cb(instances.parse(text))
  end)
end

local function read_statuses(outputs)
  local map = {}
  for _, out in ipairs(outputs) do
    map[out.name] = status.read(out.name)
  end
  return map
end

local function suppress_wallpaper(snap)
  if not setting_bool("hide_noctalia_wallpaper", true) then
    wallpaper_off = {}
    return
  end
  local now_off = {}
  for _, out in ipairs(snap.outputs) do
    if out.instance then
      now_off[out.name] = true
      if not wallpaper_off[out.name] then
        noctalia.setWallpaperEnabled(out.name, false)
      end
    end
  end
  wallpaper_off = now_off
end

-- The live theme: rewrite the generated entry when the shell palette changes
-- and nudge the daemons that use it so they re-read themes.json. The panel
-- writes the file on selection; this keeps it following afterwards.
local function sync_live_theme(snap)
  if not setting_bool("follow_noctalia_theme", true) then return end
  local used = false
  for _, out in ipairs(snap.outputs or {}) do
    if out.theme == noctalia_theme.NAME then used = true end
  end
  if not used then
    last_theme_sig = nil
    return
  end

  local roles = noctalia_theme.roles()
  local sig = noctalia_theme.signature(roles)
  if sig == last_theme_sig then return end

  -- Record the signature only after the write lands; a failed write (or a
  -- failed nudge below) must retry on the next poll, not wait for the
  -- palette to change again.
  if not noctalia_theme.write(roles) then
    noctalia.log("hyprglaze: could not write the live theme")
    return
  end
  last_theme_sig = sig
  for _, out in ipairs(snap.outputs or {}) do
    if out.theme == noctalia_theme.NAME and out.instance then
      noctalia.runAsync({
        "hyprglaze", "--config", config_path, "--output", out.name,
        "--set", "theme=" .. fmt.toml_value(noctalia_theme.NAME),
      }, function(result)
        if not result or result.exitCode ~= 0 then last_theme_sig = nil end
      end)
    end
  end
end

local function maybe_start_missing(snap)
  if not setting_bool("auto_start_missing", false) then return end
  local now = noctalia.nowMs()
  for _, out in ipairs(snap.outputs) do
    local last_start = started[out.name]
    if not out.instance and (not last_start or now - last_start > START_THROTTLE_MS) then
      started[out.name] = now
      noctalia.log("starting hyprglaze on " .. tostring(out.name))
      noctalia.runAsync({ "hyprglaze", "--config", config_path, "--output", out.name })
    end
  end
end

-- Polls overlap easily (timer + refresh_tick + output changes). Running two
-- dumps at once lets an older callback publish after a newer one, so queue
-- at most one extra refresh behind the in-flight one.
local refreshing = false
local refresh_again = false

local function refresh()
  if refreshing then
    refresh_again = true
    return
  end
  refreshing = true
  local function done()
    refreshing = false
    if refresh_again then
      refresh_again = false
      refresh()
    end
  end

  local outputs = noctalia.outputs() or {}

  if not installed then
    publish({
      installed = false,
      config_path = config_path,
      dump_error = nil,
      outputs = {},
      instances = {},
      updated_ms = noctalia.nowMs(),
    })
    done()
    return
  end

  dump.fetch(config_path, function(data, err)
    read_instances(function(list)
      local snap = snapshot.build({
        installed = true,
        config_path = config_path,
        outputs = outputs,
        dump = data,
        dump_error = err,
        instances = list,
        instance_map = instances.by_output(list),
        statuses = read_statuses(outputs),
        now = noctalia.nowMs(),
      })
      publish(snap)
      sync_cursor(snap)
      sync_live_theme(snap)
      suppress_wallpaper(snap)
      maybe_start_missing(snap)
      done()
    end)
  end)
end

-- The panel's Refresh button just bumps this key.
noctalia.state.watch("refresh_tick", function()
  refresh()
end)

function update()
  refresh()
end

function onOutputsChanged()
  refresh()
end

function onConfigChanged()
  cursor_sig = nil
  noctalia.setUpdateInterval(poll_interval())
  config_path = config.resolve()
  installed = noctalia.commandExists("hyprglaze")
  refresh()
end

function onEnable()
  refresh()
end

function onIpc(event, _payload)
  if event == "refresh" then
    refresh()
  elseif event == "live-theme" then
    -- Regenerate the live theme file from the current shell palette (also
    -- used by tests and by "apply the live theme" tooling).
    if noctalia_theme.write(noctalia_theme.roles()) then
      noctalia.log("hyprglaze: live theme written")
    end
  elseif event == "selftest" then
    local dir = noctalia.pluginDataDir()
    if dir then
      local ok = noctalia.writeFile(dir .. "/selftest.json", noctalia.json.encode(last or {}))
      if ok then noctalia.log("hyprglaze: selftest snapshot written") end
    end
  end
end

refresh()