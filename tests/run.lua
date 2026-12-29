-- Plain-Lua harness for the plugin's pure modules and the service entry.
-- The library files avoid Luau-only syntax (no `+=`, no backtick strings, no
-- type annotations) so this runs with the system Lua; relative `require`s are
-- overridden to load the .luau modules directly.
--
--   lua tests/run.lua .        (from the repo root)

local root = arg[1] or "."
local plugin_dir = root .. "/hyprglaze/"

local failures = 0
local checks = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    print("FAIL: " .. msg)
  end
end

local function eq(actual, expected, msg)
  check(actual == expected, msg .. " (got " .. tostring(actual) .. ", want " .. tostring(expected) .. ")")
end

local function table_eq(actual, expected, msg)
  if type(actual) ~= "table" or type(expected) ~= "table" or #actual ~= #expected then
    check(false, msg .. " (length/type mismatch)")
    return
  end
  for i = 1, #expected do
    if actual[i] ~= expected[i] then
      check(false, msg .. " at " .. tostring(i) .. ": got " .. tostring(actual[i]) .. ", want " .. tostring(expected[i]))
      return
    end
  end
  check(true, msg)
end

--------------------------------------------------------------------- stubs --
local state_store, watchers = {}, {}
local calls = { run = {}, writes = {}, wallpapers = {}, intervals = {} }
local responses = {}
local files = {}
local env = {
  HOME = "/home/tester",
  XDG_CONFIG_HOME = "/home/tester/.config",
  XDG_RUNTIME_DIR = "/run/user/1000",
}
local config_values = {
  poll_ms = 2000,
  hide_noctalia_wallpaper = true,
  auto_start_missing = false,
  config_path = "",
  shader_dirs = {},
}
local outputs = {
  { name = "DP-1", width = 2560, height = 1440, focused = true },
  { name = "HDMI-A-1", width = 1920, height = 1080, focused = false },
}
local exists = { hyprglaze = true, pgrep = true, sleep = true }

local STATUS_FIXTURE = { pid = 1234, ok = false, last_error = "UnexpectedToken", reload_seq = 3 }
local DUMP_FIXTURE = {
  version = 1,
  effect = "particles",
  theme = "Rosé Pine",
  shader_resolved = "shaders/particles.frag",
  outputs = {
    ["DP-1"] = {
      effect = "shadertoy",
      shader = "/home/tester/shaders/Auroras.frag",
      shader_resolved = "/home/tester/shaders/Auroras.frag",
      theme = "Nord",
      params = { shadertoy = { channel0 = "/home/tester/noise.png", audio = true } },
      cursor = { smoothing = 0.0, sensitivity = 2.5, ignore_in_window = true },
    },
  },
}

_G.noctalia = {
  getenv = function(key) return env[key] end,
  expandPath = function(path)
    if path:sub(1, 2) == "~/" then return env.HOME .. path:sub(2) end
    return path
  end,
  getConfig = function(key) return config_values[key] end,
  commandExists = function(name) return exists[name] == true end,
  nowMs = function() return _G.NOW or 1000 end,
  setUpdateInterval = function(ms) calls.intervals[#calls.intervals + 1] = ms end,
  outputs = function() return outputs end,
  focusedOutputName = function() return "DP-1" end,
  string = {
    trim = function(s)
      return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
    end,
  },
  notify = function() end,
  notifyError = function() end,
  log = function() end,
  tr = function(key) return key end,
  readFile = function(path) return files[path] end,
  fileExists = function(path) return files[path] ~= nil end,
  mkdirAll = function() return true end,
  renameFile = function(from, to)
    calls.renames = calls.renames or {}
    calls.renames[#calls.renames + 1] = { from = from, to = to }
    return true
  end,
  removeFile = function(path)
    calls.removed = calls.removed or {}
    calls.removed[#calls.removed + 1] = path
    return true
  end,
  fileInfo = function(path) return _G.FILE_INFO and _G.FILE_INFO[path] or nil end,
  getColor = function(role)
    local colors = _G.COLOR_ROLES or {}
    return colors[role]
  end,
  isDarkMode = function() return true end,
  writeFile = function(path, content)
    calls.writes[#calls.writes + 1] = { path = path, content = content }
    return true
  end,
  pluginDataDir = function() return "/tmp/hyprglaze-plugin-data" end,
  setWallpaperEnabled = function(name, enabled)
    calls.wallpapers[#calls.wallpapers + 1] = { name = name, enabled = enabled }
  end,
  runAsync = function(argv, cb)
    calls.run[#calls.run + 1] = argv
    local response = table.remove(responses, 1) or { exitCode = 0, stdout = "", stderr = "" }
    if cb then cb(response) end
    return true
  end,
  state = {
    set = function(key, value)
      state_store[key] = value
      local list = watchers[key]
      if list then
        for _, fn in ipairs(list) do fn(value) end
      end
    end,
    get = function(key) return state_store[key] end,
    watch = function(key, fn)
      watchers[key] = watchers[key] or {}
      table.insert(watchers[key], fn)
    end,
  },
  listDir = function(dir) return _G.LISTINGS and _G.LISTINGS[dir] or nil end,
  json = {
    decode = function(text)
      if type(text) == "string" and text:find('"blank"', 1, true) then return _G.SIDECAR end
      if type(text) == "string" and text:find('"pid"', 1, true) then return STATUS_FIXTURE end
      if _G.DECODE_BY_TEXT and _G.DECODE_BY_TEXT[text] ~= nil then return _G.DECODE_BY_TEXT[text] end
      if _G.DECODE_OVERRIDE ~= nil then return _G.DECODE_OVERRIDE end
      return DUMP_FIXTURE
    end,
    encode = function(value)
      if type(value) == "table" and type(value[1]) == "table" and value[1].name then
        local names = {}
        for _, item in ipairs(value) do names[#names + 1] = item.name end
        return table.concat(names, ",")
      end
      -- Deterministic serializer (sorted keys) so equality checks on
      -- encoded snapshots behave like the real JSON encoder.
      local function ser(v)
        if type(v) == "table" then
          local keys = {}
          for k in pairs(v) do keys[#keys + 1] = k end
          table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
          local parts = {}
          for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. ser(v[k]) end
          return "{" .. table.concat(parts, ",") .. "}"
        elseif type(v) == "string" then
          return string.format("%q", v)
        else
          return tostring(v)
        end
      end
      return ser(value)
    end,
  },
}

_G.require = function(path)
  local rel = path:gsub("^%./", "")
  local direct = plugin_dir .. rel
  local f = io.open(direct, "r")
  if f then
    f:close()
    return dofile(direct)
  end
  return dofile(plugin_dir .. "lib/" .. rel)
end

local function load(module)
  return dofile(plugin_dir .. "lib/" .. module .. ".luau")
end

----------------------------------------------------------------------- fmt --
local fmt = load("fmt")
eq(fmt.toml_string("Rosé Pine"), '"Rosé Pine"', "fmt keeps non-ASCII")
eq(fmt.toml_string('a"b'), '"a\\"b"', "fmt escapes quotes")
eq(fmt.toml_string("a\\b"), '"a\\\\b"', "fmt escapes backslashes")
eq(fmt.toml_string("a\nb"), '"a\\nb"', "fmt escapes newlines")
eq(fmt.toml_value(true), "true", "fmt booleans")
eq(fmt.toml_value(false), "false", "fmt booleans false")
eq(fmt.toml_value(0.25), "0.25", "fmt numbers")
eq(fmt.toml_value(2.0), "2.0", "fmt keeps slider floats decimal")
eq(fmt.toml_string("a\1b"), '"a\\u0001b"', "fmt escapes other control chars")
eq(fmt.toml_string("a\127b"), '"a\\u007Fb"', "fmt escapes DEL")
eq(fmt.toml_string('x"\1\ty'), '"x\\"\\u0001\\ty"', "fmt escapes mixed quote, control and tab")

----------------------------------------------------------------- instances --
local instances = load("instances")
local pgrep_text = table.concat({
  "1234 /home/tester/.local/bin/hyprglaze --config /home/tester/.config/hypr/hyprglaze.toml --output DP-1",
  "2345 hyprglaze --output DP-10 --effect fire",
  "3456 hyprglaze --output HDMI-A-1",
  "4567 hyprglaze --output DP-1 --theme \"Rosé Pine\" --shader /tmp/x.frag",
  "5678 hyprglaze --config=/c.toml --output=HDMI-A-2",
  "6789 /usr/bin/hyprglaze",
  "9999 vim hyprglaze.txt",
  "8888 vim /home/tester/hyprglaze --output DP-9 notes",
}, "\n")

local list = instances.parse(pgrep_text)
eq(#list, 6, "instances parse keeps only hyprglaze executables (incl. bare and = forms)")
eq(list[1].pid, 1234, "instances pid")
eq(list[1].output, "DP-1", "instances output")
eq(list[1].config, "/home/tester/.config/hypr/hyprglaze.toml", "instances config")
eq(list[1].has_override, false, "instances plain launch has no override")
eq(list[2].output, "DP-10", "instances DP-10 parses")
eq(list[2].has_override, true, "instances --effect is an override")
eq(list[3].has_override, false, "instances --status-file is not an override")
eq(list[4].has_override, true, "instances --theme/--shader are overrides")
eq(list[5].output, "HDMI-A-2", "instances parses --output=NAME form")
eq(list[5].config, "/c.toml", "instances parses --config=PATH form")
eq(list[6].output, nil, "instances bare executable has no output")

local by_output = instances.by_output(list)
eq(by_output["DP-10"].pid, 2345, "instances by_output")
eq(by_output["HDMI-A-1"].pid, 3456, "instances by_output HDMI")
eq(by_output["HDMI-A-2"].pid, 5678, "instances by_output includes = form")
eq(by_output["DP-9"], nil, "instances editor mentioning hyprglaze is not an instance")
eq(instances.by_output({})["DP-1"], nil, "instances empty map")

eq(instances.kill_pattern("DP-1"), "^([^ ]*/)?hyprglaze .*--output[= ]DP-1( |$)", "kill pattern exact output")
eq(instances.kill_pattern("DP.1"), "^([^ ]*/)?hyprglaze .*--output[= ]DP\\.1( |$)", "kill pattern escapes regex dots")

-------------------------------------------------------------------- config --
local config = load("config")
config_values.config_path = "~/custom/cfg.toml"
eq(config.resolve(), "/home/tester/custom/cfg.toml", "config honours the override with ~")
config_values.config_path = ""
eq(config.resolve(), "/home/tester/.config/hypr/hyprglaze.toml", "config uses XDG_CONFIG_HOME")
local saved_xdg = env.XDG_CONFIG_HOME
env.XDG_CONFIG_HOME = nil
eq(config.resolve(), "/home/tester/.config/hypr/hyprglaze.toml", "config falls back to HOME")
env.XDG_CONFIG_HOME = saved_xdg
eq(config.current({ config_path = "/from-snap.toml" }), "/from-snap.toml", "config current prefers the snapshot path")
eq(config.current({ config_path = "" }), "/home/tester/.config/hypr/hyprglaze.toml", "config current falls back on empty snapshot path")
eq(config.current(nil), "/home/tester/.config/hypr/hyprglaze.toml", "config current falls back without a snapshot")

--------------------------------------------------------------------- status --
local status = load("status")
eq(status.path("DP-1"), "/run/user/1000/hyprglaze/DP-1.json", "status path")
eq(status.path("DP/1 x"), "/run/user/1000/hyprglaze/DP_1_x.json", "status path sanitizes")
files["/run/user/1000/hyprglaze/DP-1.json"] = '{"pid":1234}'
local st = status.read("DP-1")
eq(st.pid, 1234, "status reads the file")
eq(status.read("HDMI-A-1"), nil, "status missing file is nil")
local saved_decode3 = noctalia.json.decode
noctalia.json.decode = function(text)
  if text == "bad json" then error("invalid") end
  return { pid = 42, ok = true }
end
files["/run/user/1000/hyprglaze/HDMI-A-1.json"] = "bad json"
eq(status.read("HDMI-A-1"), nil, "status returns nil on invalid JSON")
files["/run/user/1000/hyprglaze/HDMI-A-1.json"] = "good json"
eq(status.read("HDMI-A-1").pid, 42, "status decodes the file content")
noctalia.json.decode = saved_decode3

------------------------------------------------------------------- snapshot --
local snapshot = load("snapshot")
local built = snapshot.build({
  outputs = outputs,
  dump = DUMP_FIXTURE,
  instances = { { pid = 1234 } },
  instance_map = { ["DP-1"] = { pid = 1234 } },
  statuses = { ["DP-1"] = STATUS_FIXTURE },
  config_path = "/cfg.toml",
  now = 42,
})
eq(built.outputs[1].name, "DP-1", "snapshot order")
eq(built.outputs[1].effect, "shadertoy", "snapshot resolves per-output effect")
eq(built.outputs[1].theme, "Nord", "snapshot resolves per-output theme")
eq(built.outputs[1].health, "error", "snapshot reports status error")
eq(built.outputs[1].last_error, "UnexpectedToken", "snapshot exposes last_error")
eq(built.outputs[1].instance.pid, 1234, "snapshot exposes the instance")
eq(built.outputs[1].params.shadertoy.channel0, "/home/tester/noise.png", "snapshot exposes per-output params")
eq(built.outputs[1].cursor.sensitivity, 2.5, "snapshot exposes per-output cursor sensitivity")
eq(built.outputs[1].cursor.ignore_in_window, true, "snapshot exposes per-output cursor ignore")
eq(built.outputs[1].shader, "/home/tester/shaders/Auroras.frag", "snapshot exposes the explicit shader")
eq(built.outputs[1].shader_resolved, "/home/tester/shaders/Auroras.frag", "snapshot exposes the resolved shader")
eq(built.outputs[2].effect, "particles", "snapshot falls back to the base effect")
eq(built.outputs[2].health, "stopped", "snapshot stopped without an instance")
eq(built.updated_ms, 42, "snapshot timestamp")
eq(snapshot.find_output(built.outputs, "DP-1").name, "DP-1", "snapshot find_output hits")
eq(snapshot.find_output(built.outputs, "NOPE"), nil, "snapshot find_output misses")
eq(snapshot.find_output(nil, "DP-1"), nil, "snapshot find_output tolerates nil outputs")

local no_dump = snapshot.build({ outputs = outputs, dump_error = "hyprglaze: error", instances = {}, config_path = "/c" })
eq(no_dump.outputs[1].health, "config-error", "snapshot config-error when the dump fails")

local stale = snapshot.build({
  outputs = { outputs[1] },
  dump = DUMP_FIXTURE,
  instance_map = { ["DP-1"] = { pid = 9 } },
  statuses = { ["DP-1"] = { pid = 1234, ok = true } },
  config_path = "/c",
})
eq(stale.outputs[1].health, "stale", "snapshot stale when the status pid differs")

local starting = snapshot.build({
  outputs = { outputs[1] },
  dump = DUMP_FIXTURE,
  instance_map = { ["DP-1"] = { pid = 9 } },
  statuses = {},
  config_path = "/c",
})
eq(starting.outputs[1].health, "starting", "snapshot starting without a status file")

---------------------------------------------------------------------- apply --
local apply = load("apply")
local argv = apply.argv("/cfg.toml", "DP-1", {
  { key = "effect", value = "shadertoy" },
  { key = "shadertoy.channel0", value = "/tmp/a b.png" },
})
table_eq(argv, {
  "hyprglaze", "--config", "/cfg.toml", "--output", "DP-1",
  "--set", 'effect="shadertoy"',
  "--set", 'shadertoy.channel0="/tmp/a b.png"',
}, "apply builds one batched argv")

local reset = apply.with_effect_shader_reset({ { key = "effect", value = "fire" } }, "fire")
eq(#reset, 2, "apply adds a shader reset when leaving shadertoy")
eq(reset[2].key, "shader", "apply reset key is shader")
eq(reset[2].value, "", "apply reset clears the override")
eq(#apply.with_effect_shader_reset({ { key = "effect", value = "shadertoy" } }, "shadertoy"), 1,
  "apply keeps the shader when the target is shadertoy")
eq(#apply.with_effect_shader_reset({
  { key = "effect", value = "fire" },
  { key = "shader", value = "/x.frag" },
}, "fire"), 2, "apply respects an explicitly staged shader")
eq(#apply.with_effect_shader_reset({ { key = "theme", value = "Nord" } }, "fire"), 1,
  "apply does not touch a theme-only batch")

------------------------------------------------------------------ inventory --
local inventory = load("inventory")
local effects = inventory.effects_from({
  { name = "fire", default_shader = "shaders/fire.frag" },
  { name = "shadertoy", default_shader = "shaders/shadertoy/default.frag" },
  { name = "ai-buddy" },
  { name = "particles" },
  { name = "" },
  { default_shader = "x" },
})
eq(#effects, 4, "inventory keeps named effects")
eq(effects[1].name, "shadertoy", "inventory puts shadertoy first")
eq(effects[2].name, "fire", "inventory keeps registry order after shadertoy")
eq(effects[3].name, "particles", "inventory keeps registry order")
eq(effects[4].name, "ai-buddy", "inventory puts ai-buddy last")
eq(effects[2].default_shader, "shaders/fire.frag", "inventory default shader")
local empty, empty_err = inventory.effects_from({})
eq(empty, nil, "inventory rejects empty effects")
check(type(empty_err) == "string", "inventory explains empty effects")

local themes = inventory.themes_from({
  { name = "Rosé Pine", variant = "dark", background = "#191724", foreground = "#e0def4", colors = { "#26233a", "#eb6f92" } },
  { name = "Nord", colors = { "#2e3440" } },
  { name = 7 },
})
eq(#themes, 2, "inventory keeps named themes")
eq(themes[1].variant, "dark", "inventory theme variant")
eq(#themes[1].colors, 2, "inventory theme colors")
eq(themes[2].background, nil, "inventory optional fields")
eq(#themes[2].colors, 1, "inventory colors count")

-- fetch_* uses argv form and decodes through noctalia.json
local saved_decode = noctalia.json.decode
noctalia.json.decode = function() return { { name = "fire" } } end
local fetched = nil
inventory.fetch_effects("/cfg.toml", function(list)
  fetched = list
end)
check(fetched ~= nil and fetched[1].name == "fire", "inventory fetch decodes effects")
table_eq(calls.run[#calls.run], {
  "hyprglaze", "--config", "/cfg.toml", "--list-effects", "-j",
}, "inventory uses argv form")
noctalia.json.decode = saved_decode

------------------------------------------------------------------- pending --
local pending = load("pending")
local out = { name = "DP-1", effect = "particles", theme = "Nord", shader = "" }
eq(pending.dirty(out, nil), false, "pending clean without staged values")
eq(pending.dirty(out, { effect = "particles" }), false, "pending equal value is clean")
eq(pending.dirty(out, { effect = "fire" }), true, "pending different effect is dirty")
local changes = pending.changes(out, { effect = "fire", theme = "Nord", shader = "" })
eq(#changes, 1, "pending only emits real differences")
eq(changes[1].key, "effect", "pending change key")
eq(changes[1].value, "fire", "pending change value")

-- Shadertoy parameters are compared against the resolved per-output params and
-- normalized (absent channel = "", absent audio = false).
local st_out = {
  name = "DP-1",
  effect = "shadertoy",
  theme = "Nord",
  shader = "/home/tester/shaders/Auroras.frag",
  params = { shadertoy = { channel0 = "/home/tester/noise.png", audio = true } },
}
eq(pending.dirty(st_out, { ["shadertoy.channel0"] = "/home/tester/noise.png" }), false, "pending equal channel is clean")
eq(pending.dirty(st_out, { ["shadertoy.channel0"] = "" }), true, "pending clearing a channel is dirty")
eq(pending.dirty(st_out, { ["shadertoy.channel4"] = "" }), false, "pending empty unset channel is clean")
eq(pending.dirty(st_out, { ["shadertoy.audio"] = false }), true, "pending audio off is dirty")
eq(pending.dirty(st_out, { ["shadertoy.audio"] = true }), false, "pending audio on is clean")
local param_changes = pending.changes(st_out, {
  effect = "shadertoy",
  ["shadertoy.channel1"] = "/img/x.png",
  ["shadertoy.audio"] = false,
})
eq(#param_changes, 2, "pending emits only changed params")
eq(param_changes[1].key, "shadertoy.audio", "pending orders params by key")
eq(param_changes[2].key, "shadertoy.channel1", "pending emits channel change")


--------------------------------------------------------------------- actions --
local actions = load("actions")
table_eq(actions.start_argv("/cfg.toml", "DP-1"), {
  "hyprglaze", "--config", "/cfg.toml", "--output", "DP-1",
}, "actions start argv")
table_eq(actions.stop_argv("hyprglaze .*--output DP-1( |$)"), {
  "pkill", "-f", "hyprglaze .*--output DP-1( |$)",
}, "actions stop argv")
check(actions.can_start(true, nil), "actions can start when installed and stopped")
check(not actions.can_start(false, nil), "actions cannot start when not installed")
check(not actions.can_start(true, { pid = 1 }), "actions cannot start over a running instance")
check(actions.can_stop({ pid = 1 }, true), "actions can stop a running instance")
check(not actions.can_stop(nil, true), "actions cannot stop nothing")
check(not actions.can_stop({ pid = 1 }, false), "actions need pkill")

local health = load("health")
eq(health.glyph("ok"), "circle-check", "health ok glyph")
eq(health.glyph("error"), "alert-triangle", "health error glyph")
eq(health.glyph("stale"), "clock-exclamation", "health stale glyph")
eq(health.color("ok"), "on_surface_variant", "health ok color")
eq(health.color("config-error"), "error", "health config-error color")
eq(health.color("stopped"), "on_surface_variant", "health stopped color")

--------------------------------------------------------------------- shaders --
local shaders = load("shaders")
check(shaders.is_frag("Auroras.frag"), "shaders accepts .frag")
check(not shaders.is_frag("Auroras.glsl"), "shaders rejects other extensions")
check(not shaders.is_frag(".frag"), "shaders rejects bare extension")
eq(shaders.display("Auroras.frag"), "Auroras", "shaders display name")
eq(shaders.dirname("/a/b/c.frag"), "/a/b", "shaders dirname")
eq(shaders.dirname("c.frag"), nil, "shaders dirname without directory")

local listing = shaders.from_listing("/sh", { "Auroras.frag", "notes.txt", ".hidden.frag", "B.frag" })
eq(#listing, 2, "shaders lists only visible .frag files")
eq(listing[1].file, "/sh/Auroras.frag", "shaders joins the path")
eq(listing[2].name, "B", "shaders strips the extension")

local dirs = shaders.parse_dirs({ "~/shaders", "", "/abs/sh" }, function(path)
  if path:sub(1, 2) == "~/" then return "/home/tester" .. path:sub(2) end
  return path
end)
eq(#dirs, 2, "shaders parse_dirs drops empty entries")
eq(dirs[1], "/home/tester/shaders", "shaders expands ~")
eq(dirs[2], "/abs/sh", "shaders keeps absolute dirs")

-------------------------------------------------------------------- previews --
local previews = load("previews")
eq(previews.slug("a/b:c d"), "a_b_c_d", "previews slug")
eq(previews.effect_key("fire", "Nord"), "effect2:fire@Nord#v2", "previews effect key (versioned)")
eq(previews.shader_key("/s/x.frag", "Nord"):sub(1, 20), "shader2:/s/x.frag@0#", "previews shader key includes mtime")
eq(previews.digest("abc"), previews.digest("abc"), "previews digest is deterministic")
check(previews.digest("abc") ~= previews.digest("abd"), "previews digest distinguishes keys")
local long_path = previews.path_for(string.rep("a", 200) .. "1")
check(#long_path < 160, "previews path stays bounded for long keys")
check(previews.path_for(string.rep("a", 200) .. "2") ~= long_path,
  "previews path distinguishes keys past the slug truncation")

-- Prune drops old-version renders (name carries _v<old> without the digest
-- suffix) and their sidecars, keeps current-version files.
_G.LISTINGS = {
  ["/tmp/hyprglaze-plugin-data/previews"] = {
    "effect2_fire_Nord_v1.png",
    "effect2_fire_Nord_v1.png.json",
    "effect2_fire_Nord_v2-123-456.png",
    "shader2__home_denyl_.config_hypr_shaders_Galaxy.frag-735894063-3829026954.png",
  },
}
calls.removed = {}
previews.prune_old()
eq(#calls.removed, 2, "previews prune drops old-version renders and sidecars")
_G.LISTINGS = nil

local preview_argv = previews.argv({
  config_path = "/cfg.toml", effect = "fire", theme = "Nord", size = "480x270", frames = 300,
}, "/data/p.png")
table_eq(preview_argv, {
  "hyprglaze", "--config", "/cfg.toml", "--preview", "/data/p.png",
  "--effect", "fire", "--preview-size", "480x270", "--preview-frames", "300",
  "--theme", "Nord",
}, "previews argv")
local shader_argv = previews.argv({ config_path = "/c", effect = "shadertoy", shader = "/s/x.frag" }, "/p.png")
check(shader_argv[#shader_argv - 1] == "--shader" and shader_argv[#shader_argv] == "/s/x.frag", "previews shader argv")

local pv_path = previews.path_for("x")
files[pv_path] = "png"
files[pv_path .. ".json"] = '{"blank":false}'
_G.SIDECAR = { blank = false }
eq(previews.result_for("x"), pv_path, "previews result for a usable image")
_G.SIDECAR = { blank = true }
eq(previews.result_for("x"), false, "previews result for a blank image")
_G.SIDECAR = nil
files[pv_path] = nil

responses = {}
local done_key, done_value
local job_path = previews.path_for("job")
files[job_path] = "png"
files[job_path .. ".json"] = '{"blank":false}'
_G.SIDECAR = { blank = false }
previews.request({
  key = "job", effect = "fire", theme = "Nord", config_path = "/c",
  on_done = function(key, value) done_key, done_value = key, value end,
})
eq(done_key, "job", "previews runs the queued job")
eq(done_value, job_path, "previews reports the cached path")

-- Cooldown: a second job waits for the panel tick after the pause.
local second = nil
local second_path = previews.path_for("job2")
files[second_path] = "png"
files[second_path .. ".json"] = '{"blank":false}'
previews.request({
  key = "job2", effect = "fire", theme = "Nord", config_path = "/c",
  on_done = function(key, value) second = value end,
})
eq(second, nil, "previews respect the cooldown")
_G.NOW = 2000
previews.pump()
eq(second, second_path, "previews resume on the next pump after the cooldown")

-- Cancel drops queued work (the running job already finished here).
local third = nil
previews.request({
  key = "job3", effect = "fire", theme = "Nord", config_path = "/c",
  on_done = function(_, value) third = value end,
})
previews.cancel()
_G.NOW = 4000
previews.pump()
eq(third, nil, "previews cancel drops queued jobs")

-- Cancel notifies dropped jobs, and a full queue rejects new work (returns
-- false) instead of silently swallowing it. A blocker job at the same NOW
-- sets last_done, so the next 8 jobs stay queued behind the cooldown.
_G.NOW = 20000
previews.request({ key = "blocker", effect = "fire", config_path = "/c", on_done = function() end })
local cancelled = 0
for i = 1, 8 do
  local accepted = previews.request({
    key = "r" .. i, effect = "fire", config_path = "/c",
    on_done = function(_, _, err) if err == "cancelled" then cancelled = cancelled + 1 end end,
  })
  eq(accepted, true, "previews accepts queued job " .. i)
end
eq(previews.request({ key = "overflow", effect = "fire", config_path = "/c", on_done = function() end }),
  false, "previews rejects work beyond the queue cap")
previews.cancel()
eq(cancelled, 8, "previews cancel notifies every dropped job")

-- nice lowers the process priority when available.
exists.nice = true
exists.timeout = false
local nice_argv = previews.argv({ config_path = "/c", effect = "fire" }, "/p.png")
eq(nice_argv[1], "nice", "previews wraps in nice when available")
eq(nice_argv[4], "hyprglaze", "previews keeps hyprglaze after nice")
exists.timeout = true
local bounded = previews.argv({ config_path = "/c", effect = "fire" }, "/p.png")
eq(bounded[1], "timeout", "previews bound the render with timeout")
eq(bounded[2], "10", "previews timeout is 10s")
eq(bounded[3], "nice", "previews keep nice inside the timeout")
exists.nice = false
exists.timeout = false
_G.SIDECAR = nil
_G.NOW = nil

------------------------------------------------------------- noctalia theme --
local nt = load("noctalia_theme")
_G.COLOR_ROLES = {
  surface = "#101010", on_surface = "#eeeeee", primary = "#aabbcc",
  shadow = "#000000", error = "#ff0000", on_error = "#ffffff",
  tertiary = "#00ff00", on_tertiary = "#000000", secondary = "#0000ff",
  on_secondary = "#ffffff", primary_container = "#222222",
  secondary_container = "#333333", outline_variant = "#444444",
  tertiary_container = "#555555", hover = "#666666", on_surface_variant = "#777777",
  on_primary = "#000000",
}
local roles = nt.roles()
eq(#roles.colors, 16, "live theme has 16 colors")
eq(roles.background, "#101010", "live theme background")
eq(roles.foreground, "#eeeeee", "live theme foreground")
eq(roles.variant, "dark", "live theme variant")
local sig_before = nt.signature(roles)
_G.COLOR_ROLES.primary = "#123456"
local sig_after = nt.signature(nt.roles())
check(sig_before ~= sig_after, "live theme signature tracks palette changes")
_G.COLOR_ROLES.primary = "#aabbcc"

local entry = nt.entry(roles)
eq(entry.name, nt.NAME, "live theme entry name")
eq(entry.color_01, roles.colors[1], "live theme color_01")
eq(entry.color_16, roles.colors[16], "live theme color_16")

local theme_path = nt.path()
files[theme_path] = "[]"
_G.DECODE_OVERRIDE = { { name = "Other" }, { name = nt.NAME } }
calls.writes = {}
calls.renames = {}
check(nt.write(roles), "live theme write succeeds")
local written = calls.writes[#calls.writes]
check(written.path:sub(1, #theme_path + 5) == theme_path .. ".tmp.",
  "live theme writes through a unique temp file")
eq(written.content, "Other," .. nt.NAME, "live theme merge keeps other entries and replaces its own")
eq(calls.renames[#calls.renames].to, theme_path, "live theme renames into place")

-- An unparseable themes file must abort the write, never overwrite it.
files[theme_path] = "not json{"
local saved_decode2 = noctalia.json.decode
noctalia.json.decode = function() error("invalid json") end
calls.writes = {}
check(nt.write(roles) == false, "live theme refuses to overwrite an unparseable file")
eq(#calls.writes, 0, "live theme writes nothing when the file is unparseable")
noctalia.json.decode = saved_decode2
_G.DECODE_OVERRIDE = nil
files[theme_path] = nil

------------------------------------------------------------------- history --
local hist_path = "/tmp/hyprglaze-plugin-data/shader_dirs.json"
files[hist_path] = '["/a"]'
_G.DECODE_OVERRIDE = { "/a" }
local hist = shaders.load_history()
eq(#hist, 1, "shader history loads")
eq(hist[1], "/a", "shader history keeps the path")
calls.writes = {}
shaders.remember("/a")
eq(#calls.writes, 0, "shader history does not rewrite a known dir")
shaders.remember("relative/path")
eq(#calls.writes, 0, "shader history ignores relative dirs")

-- Scan: configured dir + one subdir level; history dir already known, so no
-- history rewrite. Extra relative dir is listed (nil here) but not remembered.
_G.LISTINGS = {
  ["/lib1"] = { "a.frag", "notes.txt", "sub" },
  ["/lib1/sub"] = { "c.frag" },
}
local saved_file_info = _G.FILE_INFO
_G.FILE_INFO = { ["/lib1/sub"] = { isDir = true } }
files[hist_path] = '["/lib1"]'
_G.DECODE_OVERRIDE = { "/lib1" }
config_values.shader_dirs = { "/lib1" }
calls.writes = {}
local scanned = nil
shaders.scan({ "relative" }, function(list) scanned = list end)
-- The stub runAsync fires the sleep chain synchronously, so this small scan
-- completes inside M.scan; the large-dir case below proves slicing.
local scan_guard = 0
while shaders.pump_scan() and scan_guard < 100 do scan_guard = scan_guard + 1 end
eq(scan_guard < 100, true, "shader scan terminates")
eq(scanned and #scanned, 2, "shader scan finds top-level and subdir frags")
eq(scanned and scanned[1].name, "a", "shader scan sorts by name")
eq(scanned and scanned[2].file, "/lib1/sub/c.frag", "shader scan joins subdir path")
eq(#calls.writes, 0, "shader scan does not rewrite known history")
config_values.shader_dirs = {}
_G.LISTINGS = nil
_G.FILE_INFO = saved_file_info
_G.DECODE_OVERRIDE = nil
files[hist_path] = nil

-- A dir with many non-.frag entries needs several slices: the scan yields
-- (cb not fired) until the captured sleep callbacks are pumped.
_G.LISTINGS = { ["/big"] = {} }
for i = 1, 60 do _G.LISTINGS["/big"][i] = "f" .. i .. ".txt" end
config_values.shader_dirs = { "/big" }
local sleep_cbs = {}
local real_run2 = noctalia.runAsync
noctalia.runAsync = function(_argv, cb)
  if cb then sleep_cbs[#sleep_cbs + 1] = cb end
  return true
end
local big_done = nil
shaders.scan({}, function(list) big_done = list end)
eq(big_done, nil, "shader scan yields after one slice on a large dir")
local slice_guard = 0
while big_done == nil and slice_guard < 100 do
  local cb = table.remove(sleep_cbs, 1)
  if cb then cb() end
  slice_guard = slice_guard + 1
end
check(big_done ~= nil, "shader scan completes after pumping sleep callbacks")
eq(slice_guard > 1, true, "shader scan took more than one slice")
noctalia.runAsync = real_run2
config_values.shader_dirs = {}
_G.LISTINGS = nil

-------------------------------------------------------------------- service --
-- Two responses per refresh: the dump, then pgrep.
calls.run = {}
calls.wallpapers = {}
responses = {
  { exitCode = 0, stdout = '{"version":1}', stderr = "" },
  {
    exitCode = 0,
    stdout = table.concat({
      "1234 /home/tester/.local/bin/hyprglaze --config /home/tester/.config/hypr/hyprglaze.toml --output DP-1",
    }, "\n"),
    stderr = "",
  },
}
files["/run/user/1000/hyprglaze/DP-1.json"] = '{"pid":1234,"ok":false,"last_error":"UnexpectedToken","reload_seq":3}'

dofile(plugin_dir .. "service.luau")
local snap = state_store["hyprglaze"]
check(snap ~= nil, "service publishes a snapshot")
eq(snap.installed, true, "service reports installed")
eq(#snap.outputs, 2, "service covers every connected output")
eq(snap.outputs[1].effect, "shadertoy", "service resolves DP-1 effect")
eq(snap.outputs[1].health, "error", "service DP-1 health error from the status file")
eq(snap.outputs[1].instance.pid, 1234, "service DP-1 instance pid")
eq(snap.outputs[2].health, "stopped", "service HDMI-A-1 stopped")
eq(snap.config_path, "/home/tester/.config/hypr/hyprglaze.toml", "service config path")
eq(calls.intervals[#calls.intervals], 2000, "service sets the poll interval")

-- The dump call is argv form, then pgrep.
table_eq(calls.run[1], {
  "hyprglaze", "--config", "/home/tester/.config/hypr/hyprglaze.toml", "--dump", "-j",
}, "service dumps the config with argv form")
table_eq(calls.run[2], { "pgrep", "-af", "hyprglaze" }, "service lists instances")

-- The wallpaper is suppressed only where an instance runs.
local suppressed_dp1, suppressed_hdmi = false, false
for _, call in ipairs(calls.wallpapers) do
  if call.name == "DP-1" and call.enabled == false then suppressed_dp1 = true end
  if call.name == "HDMI-A-1" then suppressed_hdmi = true end
end
check(suppressed_dp1, "service disables the Noctalia wallpaper on DP-1")
check(not suppressed_hdmi, "service leaves outputs without an instance alone")

-- Auto-start disabled: no hyprglaze start calls (only dump + pgrep).
local start_calls = 0
for _, call in ipairs(calls.run) do
  if call[2] == "--config" and call[4] == "--output" then start_calls = start_calls + 1 end
end
eq(start_calls, 0, "service does not start instances when auto_start_missing is off")

-- Selftest event writes the snapshot to the plugin data dir.
onIpc("selftest")
local wrote = false
for _, call in ipairs(calls.writes) do
  if call.path == "/tmp/hyprglaze-plugin-data/selftest.json" then wrote = true end
end
check(wrote, "selftest writes the snapshot")

-- Auto-start on, one output missing: exactly one start for HDMI-A-1.
calls.run = {}
calls.wallpapers = {}
config_values.auto_start_missing = true
responses = {
  { exitCode = 0, stdout = '{"version":1}', stderr = "" },
  { exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" },
}
dofile(plugin_dir .. "service.luau")
local starts = {}
for _, call in ipairs(calls.run) do
  if call[1] == "hyprglaze" and call[2] == "--config" and call[4] == "--output" then
    starts[#starts + 1] = call[5]
  end
end
eq(#starts, 1, "auto-start launches only the missing output")
eq(starts[1], "HDMI-A-1", "auto-start targets the missing output")

-- And it does not fight the throttle when the instance is still missing.
calls.run = {}
responses = { { exitCode = 0, stdout = '{"version":1}', stderr = "" }, { exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" } }
update()
local starts_again = 0
for _, call in ipairs(calls.run) do
  if call[1] == "hyprglaze" and call[2] == "--config" and call[4] == "--output" then starts_again = starts_again + 1 end
end
eq(starts_again, 0, "auto-start respects the 10s throttle")

-- Identical polls do not republish, and wallpaper suppression only fires on
-- the transition (the service closure from the dofile above is still live).
local publish_count = 0
noctalia.state.watch("hyprglaze", function() publish_count = publish_count + 1 end)
local function queue_refresh()
  responses = {
    { exitCode = 0, stdout = '{"version":1}', stderr = "" },
    { exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" },
  }
end
publish_count = 0
calls.wallpapers = {}
queue_refresh(); update()
eq(publish_count, 0, "service does not republish an unchanged snapshot")
eq(#calls.wallpapers, 0, "service does not re-suppress an already suppressed wallpaper")
_G.DECODE_OVERRIDE = { version = 1, effect = "changed-effect", theme = "Nord", outputs = {} }
queue_refresh(); update()
eq(publish_count, 1, "service publishes when the snapshot actually changes")
_G.DECODE_OVERRIDE = nil
queue_refresh(); update()
eq(publish_count, 2, "service publishes again when the snapshot changes back")

-- Live theme: the signature is recorded only after a successful write, and
-- a failed nudge clears it, so both retry on the next poll.
_G.DECODE_OVERRIDE = {
  version = 1, effect = "fire", theme = nt.NAME,
  outputs = { ["DP-1"] = { effect = "fire", theme = nt.NAME } },
}
_G.DECODE_BY_TEXT = { ["[]"] = { { name = "Other" } } }
files[theme_path] = "[]"
local tmp_attempts = 0
local real_write = noctalia.writeFile
local fail_writes = true
noctalia.writeFile = function(path, _content)
  if path:find(".tmp.", 1, true) then
    tmp_attempts = tmp_attempts + 1
    if fail_writes then return false end
  end
  return real_write(path, _content)
end
local function queue_live_refresh(nudge_exit)
  responses = {
    { exitCode = 0, stdout = '{"version":1}', stderr = "" },
    { exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" },
    { exitCode = nudge_exit or 0, stdout = "", stderr = "" },
  }
end
queue_live_refresh()
dofile(plugin_dir .. "service.luau")
eq(tmp_attempts, 1, "live theme write attempted")
queue_live_refresh(); update()
eq(tmp_attempts, 2, "live theme retries after a failed write")
fail_writes = false
queue_live_refresh(1); update()
eq(tmp_attempts, 3, "live theme rewrites after a failed nudge")
queue_live_refresh(0); update()
eq(tmp_attempts, 4, "live theme retries until the nudge lands")
queue_live_refresh(0); update()
eq(tmp_attempts, 4, "live theme does not rewrite once the signature is stored")
noctalia.writeFile = real_write
_G.DECODE_OVERRIDE = nil
_G.DECODE_BY_TEXT = nil
files[theme_path] = nil
queue_live_refresh(0); update()

-- Overlapping refreshes coalesce into at most one follow-up poll.
local pending_cbs = {}
local real_run = noctalia.runAsync
noctalia.runAsync = function(argv, cb)
  calls.run[#calls.run + 1] = argv
  if cb then pending_cbs[#pending_cbs + 1] = cb end
  return true
end
calls.run = {}
dofile(plugin_dir .. "service.luau")
eq(#pending_cbs, 1, "refresh guard starts one poll")
update(); update()
eq(#calls.run, 1, "refresh guard drops overlapping polls")
eq(#pending_cbs, 1, "refresh guard queues no parallel dump")
pending_cbs[1]({ exitCode = 0, stdout = '{"version":1}', stderr = "" })
eq(#pending_cbs, 2, "refresh guard proceeds to pgrep")
pending_cbs[2]({ exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" })
eq(#pending_cbs, 3, "refresh guard runs one follow-up poll")
eq(calls.run[#calls.run][4], "--dump", "refresh guard follow-up is a dump")
pending_cbs[3]({ exitCode = 0, stdout = '{"version":1}', stderr = "" })
pending_cbs[4]({ exitCode = 0, stdout = "1234 hyprglaze --output DP-1", stderr = "" })
noctalia.runAsync = real_run

--------------------------------------------------------------------- launcher --
-- Effect applies from the launcher must carry the shader reset, like the
-- panel: a leftover explicit shader otherwise aborts the daemon reload.
dofile(plugin_dir .. "launcher.luau")
calls.run = {}
onActivate("effect:fire")
local fire_argv = nil
for _, argv in ipairs(calls.run) do
  for _, v in ipairs(argv) do
    if v == 'effect="fire"' then fire_argv = argv end
  end
end
check(fire_argv ~= nil, "launcher applies the effect")
local saw_reset = false
if fire_argv then
  for _, v in ipairs(fire_argv) do if v == 'shader=""' then saw_reset = true end end
end
check(saw_reset, "launcher resets shader when switching to a non-shadertoy effect")

calls.run = {}
onActivate("effect:shadertoy")
local toy_argv = nil
for _, argv in ipairs(calls.run) do
  for _, v in ipairs(argv) do
    if v == 'effect="shadertoy"' then toy_argv = argv end
  end
end
check(toy_argv ~= nil, "launcher applies shadertoy")
local toy_reset = false
if toy_argv then
  for _, v in ipairs(toy_argv) do if v == 'shader=""' then toy_reset = true end end
end
check(not toy_reset, "launcher keeps shader when switching to shadertoy")

-- Inventories that failed at load are retried lazily from onQuery.
_G.NOW = 60000
_G.DECODE_OVERRIDE = { { name = "fire" } }
local last_rows = nil
_G.launcher = { setResults = function(_, rows) last_rows = rows end }
onQuery("fi")
eq(last_rows and last_rows[1] and last_rows[1].id, "effect:fire",
  "launcher refetches inventories when a query finds them missing")
_G.DECODE_OVERRIDE = nil

--------------------------------------------------------------------- entries --
-- Widget shows the effect of its own output; shortcut counts outputs.
noctalia.state.set("hyprglaze", {
  installed = true,
  outputs = {
    { name = "DP-1", effect = "fire", health = "ok" },
    { name = "HDMI-A-1", effect = "nord", health = "stopped" },
  },
})
local widget_output = "DP-1"
local widget_text = nil
_G.barWidget = {
  outputName = function() return widget_output end,
  setGlyph = function() end,
  setGlyphColor = function() end,
  setText = function(t) widget_text = t end,
  setTooltip = function() end,
}
dofile(plugin_dir .. "widget.luau")
eq(widget_text, "fire", "widget shows its output's effect")
widget_output = "HDMI-A-1"
update()
eq(widget_text, "nord", "widget follows its output")

local shortcut_label = nil
_G.shortcut = {
  setIcon = function() end,
  setEnabled = function() end,
  setActive = function() end,
  setLabel = function(t) shortcut_label = t end,
}
dofile(plugin_dir .. "shortcut.luau")
eq(shortcut_label, "shortcut.label (2)", "shortcut counts outputs")

print(tostring(checks) .. " checks, " .. tostring(failures) .. " failures")
if failures > 0 then os.exit(1) end