--!nonstrict
-- Apply changes through one atomic `hyprglaze --set` invocation. Used by the
-- panel (M5) and covered by the test harness now.

local fmt = require("./fmt.luau")
local M = {}

function M.argv(config_path, output, changes)
  local argv = { "hyprglaze", "--config", config_path }
  if type(output) == "string" and output ~= "" then
    argv[#argv + 1] = "--output"
    argv[#argv + 1] = output
  end
  for _, change in ipairs(changes or {}) do
    argv[#argv + 1] = "--set"
    argv[#argv + 1] = change.key .. "=" .. fmt.toml_value(change.value)
  end
  return argv
end

--- Switching to a non-shadertoy effect while an explicit `shader` override is
--- still in the config points that effect at a Shadertoy body, which fails to
--- compile and aborts the reload (wallpaper keeps the old effect). Clear the
--- override in the same batch unless the user staged a shader explicitly.
function M.with_effect_shader_reset(changes, effect_name)
  if effect_name == nil or effect_name == "shadertoy" then return changes end
  local has_effect = false
  for _, change in ipairs(changes) do
    if change.key == "shader" then return changes end
    if change.key == "effect" then has_effect = true end
  end
  if not has_effect then return changes end
  local out = {}
  for _, change in ipairs(changes) do out[#out + 1] = change end
  out[#out + 1] = { key = "shader", value = "" }
  return out
end

function M.run(config_path, output, changes, cb)
  return noctalia.runAsync(M.argv(config_path, output, changes), cb)
end

return M