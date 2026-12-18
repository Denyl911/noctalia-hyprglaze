--!nonstrict
-- Config path resolution shared by the entries. Mirrors the daemon:
-- the `config_path` setting, else $XDG_CONFIG_HOME/hypr/hyprglaze.toml,
-- else ~/.config/hypr/hyprglaze.toml.

local M = {}

function M.resolve()
  local override = noctalia.getConfig("config_path")
  if type(override) == "string" and override ~= "" then
    return noctalia.expandPath(override)
  end
  local xdg = noctalia.getenv("XDG_CONFIG_HOME")
  if type(xdg) == "string" and xdg ~= "" then
    return xdg .. "/hypr/hyprglaze.toml"
  end
  local home = noctalia.getenv("HOME") or "~"
  return home .. "/.config/hypr/hyprglaze.toml"
end

--- The snapshot's config path when present (the service resolved it), else
--- resolve locally. Shared by the panel and launcher wrappers.
function M.current(snap)
  if snap and type(snap.config_path) == "string" and snap.config_path ~= "" then
    return snap.config_path
  end
  return M.resolve()
end

return M