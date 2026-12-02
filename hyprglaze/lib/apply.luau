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

function M.run(config_path, output, changes, cb)
  return noctalia.runAsync(M.argv(config_path, output, changes), cb)
end

return M