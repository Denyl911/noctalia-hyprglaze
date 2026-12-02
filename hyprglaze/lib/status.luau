--!nonstrict
-- Read the daemon's per-instance status file
-- ($XDG_RUNTIME_DIR/hyprglaze/<output>.json, written by hyprglaze).

local M = {}

function M.path(output)
  local runtime = noctalia.getenv("XDG_RUNTIME_DIR")
  if type(runtime) ~= "string" or runtime == "" then return nil end
  local name = tostring(output or "default"):gsub("[^%w%._%-]", "_")
  return runtime .. "/hyprglaze/" .. name .. ".json"
end

function M.read(output)
  local path = M.path(output)
  if not path then return nil end
  local raw = noctalia.readFile(path)
  if type(raw) ~= "string" or raw == "" then return nil end
  local ok, data = pcall(function() return noctalia.json.decode(raw) end)
  if not ok or type(data) ~= "table" then return nil end
  return data
end

return M