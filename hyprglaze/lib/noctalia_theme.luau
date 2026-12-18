--!nonstrict
-- A hyprglaze theme generated from Noctalia's live palette, so the wallpaper
-- can follow the shell. hyprglaze merges this file over its bundled themes:
-- `$XDG_CONFIG_HOME/hyprglaze/themes.json`.

local M = {}

M.NAME = "Noctalia (live)"

-- 16 ANSI-ish slots derived from palette roles. The second entry of each slot
-- is a fallback for hosts that predate the newer role names.
local SLOTS = {
  { "surface_container", "shadow" },
  { "error", "on_error" },
  { "primary", "on_primary" },
  { "tertiary", "on_tertiary" },
  { "secondary", "on_secondary" },
  { "primary_container", "on_primary" },
  { "secondary_container", "on_secondary" },
  { "on_surface", "surface" },
  { "outline_variant", "surface_container" },
  { "on_error", "error" },
  { "on_primary", "primary" },
  { "on_tertiary", "tertiary" },
  { "on_secondary", "secondary" },
  { "tertiary_container", "on_tertiary" },
  { "on_surface_variant", "on_surface" },
  { "hover", "surface_container" },
}

local function color(role)
  local value = noctalia.getColor(role)
  if type(value) == "string" and value ~= "" then return value end
  return nil
end

function M.roles()
  local colors = {}
  for _, slot in ipairs(SLOTS) do
    colors[#colors + 1] = color(slot[1]) or (slot[2] and color(slot[2])) or "#000000"
  end
  return {
    background = color("surface") or "#000000",
    foreground = color("on_surface") or "#ffffff",
    cursor = color("primary") or color("on_surface") or "#ffffff",
    variant = noctalia.isDarkMode() and "dark" or "light",
    colors = colors,
  }
end

function M.signature(roles)
  return table.concat({
    roles.background,
    roles.foreground,
    roles.cursor,
    roles.variant,
    table.concat(roles.colors, ","),
  }, "|")
end

function M.entry(roles)
  local entry = {
    name = M.NAME,
    variant = roles.variant,
    background = roles.background,
    foreground = roles.foreground,
    cursor = roles.cursor,
  }
  for index, value in ipairs(roles.colors) do
    entry[string.format("color_%02d", index)] = value
  end
  return entry
end

function M.path()
  local xdg = noctalia.getenv("XDG_CONFIG_HOME")
  if type(xdg) == "string" and xdg ~= "" then return xdg .. "/hyprglaze/themes.json" end
  local home = noctalia.getenv("HOME") or "~"
  return home .. "/.config/hyprglaze/themes.json"
end

local tmp_counter = 0

--- Merge the generated entry into the user themes file, keeping everything
--- else. Atomic via temp + rename so a running daemon never reads half a file.
--- An existing file that does not parse (or is not a list) aborts the write:
--- overwriting it would silently drop every user theme.
function M.write(roles)
  local path = M.path()
  local kept = {}
  local raw = noctalia.readFile(path)
  if type(raw) == "string" and raw ~= "" then
    local ok, decoded = pcall(function() return noctalia.json.decode(raw) end)
    if not ok or type(decoded) ~= "table" or (decoded[1] == nil and next(decoded) ~= nil) then
      noctalia.log("hyprglaze: refusing to overwrite unparseable themes file: " .. path)
      return false
    end
    for _, item in ipairs(decoded) do
      if type(item) ~= "table" or item.name ~= M.NAME then
        kept[#kept + 1] = item
      end
    end
  end
  kept[#kept + 1] = M.entry(roles)

  local dir = string.match(path, "^(.*)/[^/]+$")
  if dir then noctalia.mkdirAll(dir) end
  tmp_counter = tmp_counter + 1
  local suffix = tostring({}):match("0x(%x+)") or "x"
  local tmp = path .. ".tmp." .. tostring(noctalia.nowMs()) .. "." .. tmp_counter .. "." .. suffix
  if not noctalia.writeFile(tmp, noctalia.json.encode(kept)) then return false end
  return noctalia.renameFile(tmp, path) ~= false
end

return M