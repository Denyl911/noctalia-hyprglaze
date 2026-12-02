--!nonstrict
-- Inventories (`--list-effects -j`, `--list-themes -j`) for the pickers.
-- The *_from functions are pure so the test harness can feed fixtures.

local M = {}

function M.effects_from(value)
  if type(value) ~= "table" then return nil, "invalid effects inventory" end
  local list = {}
  for _, item in ipairs(value) do
    if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
      list[#list + 1] = {
        name = item.name,
        default_shader = type(item.default_shader) == "string" and item.default_shader or nil,
      }
    end
  end
  if #list == 0 then return nil, "no effects in inventory" end

  -- Presentation order: the shadertoy host first (it is the wallpaper path
  -- people reach for), ai-buddy last; everything else keeps registry order.
  local ordered = {}
  local rest = {}
  local ai = nil
  for _, item in ipairs(list) do
    if item.name == "shadertoy" then
      ordered[#ordered + 1] = item
    elseif item.name == "ai-buddy" then
      ai = item
    else
      rest[#rest + 1] = item
    end
  end
  for _, item in ipairs(rest) do ordered[#ordered + 1] = item end
  if ai then ordered[#ordered + 1] = ai end
  return ordered
end

function M.themes_from(value)
  if type(value) ~= "table" then return nil, "invalid themes inventory" end
  local list = {}
  for _, item in ipairs(value) do
    if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
      local colors = {}
      if type(item.colors) == "table" then
        for _, color in ipairs(item.colors) do
          if type(color) == "string" then colors[#colors + 1] = color end
        end
      end
      list[#list + 1] = {
        name = item.name,
        variant = type(item.variant) == "string" and item.variant or nil,
        background = type(item.background) == "string" and item.background or nil,
        foreground = type(item.foreground) == "string" and item.foreground or nil,
        colors = colors,
      }
    end
  end
  if #list == 0 then return nil, "no themes in inventory" end
  return list
end

local function run_json(argv, cb)
  local accepted = noctalia.runAsync(argv, function(result)
    if not result or result.exitCode ~= 0 then
      local err = result and result.stderr ~= "" and result.stderr or "hyprglaze did not run"
      cb(nil, tostring(err):gsub("%s+$", ""))
      return
    end
    local ok, value = pcall(function() return noctalia.json.decode(result.stdout) end)
    if not ok then cb(nil, "invalid JSON") return end
    cb(value)
  end)
  if not accepted then cb(nil, "could not start hyprglaze") end
  return accepted
end

function M.fetch_effects(config_path, cb)
  return run_json({ "hyprglaze", "--config", config_path, "--list-effects", "-j" }, function(value, err)
    if err then cb(nil, err) return end
    cb(M.effects_from(value))
  end)
end

function M.fetch_themes(config_path, cb)
  return run_json({ "hyprglaze", "--config", config_path, "--list-themes", "-j" }, function(value, err)
    if err then cb(nil, err) return end
    cb(M.themes_from(value))
  end)
end

return M