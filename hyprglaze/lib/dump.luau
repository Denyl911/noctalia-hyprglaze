--!nonstrict
-- `hyprglaze --dump -j`: run the verb and parse schema v1.

local M = {}

function M.parse(text)
  if type(text) ~= "string" or text == "" then return nil, "empty output" end
  local ok, data = pcall(function() return noctalia.json.decode(text) end)
  if not ok or type(data) ~= "table" then return nil, "invalid JSON" end
  if data.version ~= 1 then return nil, "unsupported dump schema: " .. tostring(data.version) end
  return data
end

function M.fetch(config_path, cb)
  local accepted = noctalia.runAsync(
    { "hyprglaze", "--config", config_path, "--dump", "-j" },
    function(result)
      if not result or result.exitCode ~= 0 then
        local err = result and (result.stderr ~= "" and result.stderr or nil) or "hyprglaze did not run"
        cb(nil, (tostring(err):gsub("%s+$", "")))
        return
      end
      local data, err = M.parse(result.stdout)
      cb(data, err)
    end
  )
  if not accepted then cb(nil, "could not start hyprglaze") end
  return accepted
end

return M