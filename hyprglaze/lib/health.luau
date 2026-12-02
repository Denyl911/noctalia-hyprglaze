--!nonstrict
-- Health presentation shared by the panel, widget and launcher.

local M = {}

function M.glyph(health)
  if health == "ok" then return "circle-check" end
  if health == "error" or health == "config-error" then return "alert-triangle" end
  if health == "stale" then return "clock-exclamation" end
  return "circle"
end

function M.color(health)
  if health == "ok" then return "primary" end
  if health == "error" or health == "config-error" then return "error" end
  return "on_surface_variant"
end

return M