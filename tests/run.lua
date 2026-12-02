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
  json = {
    decode = function(text)
      if type(text) == "string" and text:find('"blank"', 1, true) then return _G.SIDECAR end
      if type(text) == "string" and text:find('"pid"', 1, true) then return STATUS_FIXTURE end
      if _G.DECODE_OVERRIDE ~= nil then return _G.DECODE_OVERRIDE end
      return DUMP_FIXTURE
    end,
    encode = function(value)
      if type(value) == "table" and type(value[1]) == "table" and value[1].name then
        local names = {}
        for _, item in ipairs(value) do names[#names + 1] = item.name end
        return table.concat(names, ",")
      end
      return '{"encoded":true}'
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

----------------------------------------------------------------- instances --
local instances = load("instances")
local pgrep_text = table.concat({
  "1234 /home/tester/.local/bin/hyprglaze --config /home/tester/.config/hypr/hyprglaze.toml --output DP-1",
  "2345 hyprglaze --output DP-10 --effect fire",
  "3456 hyprglaze --output HDMI-A-1",
  "4567 hyprglaze --output DP-1 --theme \"Rosé Pine\" --shader /tmp/x.frag",
  "9999 vim hyprglaze.txt",
}, "\n")

local list = instances.parse(pgrep_text)
eq(#list, 4, "instances parse keeps only hyprglaze executables")
eq(list[1].pid, 1234, "instances pid")
eq(list[1].output, "DP-1", "instances output")
eq(list[1].config, "/home/tester/.config/hypr/hyprglaze.toml", "instances config")
eq(list[1].has_override, false, "instances plain launch has no override")
eq(list[2].output, "DP-10", "instances DP-10 parses")
eq(list[2].has_override, true, "instances --effect is an override")
eq(list[3].has_override, false, "instances --status-file is not an override")
eq(list[4].has_override, true, "instances --theme/--shader are overrides")

local by_output = instances.by_output(list)
eq(by_output["DP-10"].pid, 2345, "instances by_output")
eq(by_output["HDMI-A-1"].pid, 3456, "instances by_output HDMI")
eq(instances.by_output({})["DP-1"], nil, "instances empty map")

eq(instances.kill_pattern("DP-1"), "hyprglaze .*--output DP-1( |$)", "kill pattern exact output")
eq(instances.kill_pattern("DP.1"), "hyprglaze .*--output DP\\.1( |$)", "kill pattern escapes regex dots")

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

--------------------------------------------------------------------- status --
local status = load("status")
eq(status.path("DP-1"), "/run/user/1000/hyprglaze/DP-1.json", "status path")
eq(status.path("DP/1 x"), "/run/user/1000/hyprglaze/DP_1_x.json", "status path sanitizes")
files["/run/user/1000/hyprglaze/DP-1.json"] = '{"pid":1234}'
local st = status.read("DP-1")
eq(st.pid, 1234, "status reads the file")
eq(status.read("HDMI-A-1"), nil, "status missing file is nil")
files["/run/user/1000/hyprglaze/HDMI-A-1.json"] = "not json"
eq(status.read("HDMI-A-1") ~= nil, true, "status decodes through noctalia.json (stub returns the status fixture)")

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
eq(built.outputs[1].shader, "/home/tester/shaders/Auroras.frag", "snapshot exposes the explicit shader")
eq(built.outputs[1].shader_resolved, "/home/tester/shaders/Auroras.frag", "snapshot exposes the resolved shader")
eq(built.outputs[2].effect, "particles", "snapshot falls back to the base effect")
eq(built.outputs[2].health, "stopped", "snapshot stopped without an instance")
eq(built.updated_ms, 42, "snapshot timestamp")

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
local staged = pending.set(nil, "theme", "Rosé Pine")
eq(staged.theme, "Rosé Pine", "pending set creates table")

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
eq(health.color("ok"), "primary", "health ok color")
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
eq(written.path, theme_path .. ".tmp", "live theme writes through a temp file")
eq(written.content, "Other," .. nt.NAME, "live theme merge keeps other entries and replaces its own")
eq(calls.renames[#calls.renames].to, theme_path, "live theme renames into place")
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
_G.DECODE_OVERRIDE = nil
files[hist_path] = nil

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

print(tostring(checks) .. " checks, " .. tostring(failures) .. " failures")
if failures > 0 then os.exit(1) end