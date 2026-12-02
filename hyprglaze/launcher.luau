--!nonstrict
-- Launcher provider (`hg`): apply an effect or theme to the focused output,
-- open the panel, or refresh the state. Results come from the same inventories
-- the panel uses, loaded once and refreshed with the service.

local apply = require("./lib/apply.luau")
local config = require("./lib/config.luau")
local inventory = require("./lib/inventory.luau")

local snap = noctalia.state.get("hyprglaze")
local effects, themes = nil, nil
local last_error = nil

noctalia.state.watch("hyprglaze", function(value)
  snap = value
end)

local function config_path()
  local s = snap
  if s and type(s.config_path) == "string" and s.config_path ~= "" then return s.config_path end
  return config.resolve()
end

local function output_name()
  local name = noctalia.focusedOutputName()
  if type(name) == "string" and name ~= "" then return name end
  local s = snap
  if s and s.outputs and s.outputs[1] then return s.outputs[1].name end
  return nil
end

local function load_inventories()
  inventory.fetch_effects(config_path(), function(list, err)
    effects, last_error = list, err
    if list and #list > 0 then return end
  end)
  inventory.fetch_themes(config_path(), function(list, err)
    themes = list
    if err then last_error = err end
  end)
end

load_inventories()

local function contains(name, query)
  if query == "" then return true end
  return string.find(string.lower(name), string.lower(query), 1, true) ~= nil
end

local function action_rows()
  local rows = {
    { id = "panel", title = noctalia.tr("launcher.open_panel"), subtitle = noctalia.tr("launcher.open_panel_hint"), glyph = "layout-sidebar" },
    { id = "refresh", title = noctalia.tr("launcher.refresh"), subtitle = noctalia.tr("launcher.refresh_hint"), glyph = "refresh" },
  }
  for _, out in ipairs(snap and snap.outputs or {}) do
    rows[#rows + 1] = {
      id = "noop:" .. out.name,
      title = tostring(out.name) .. ": " .. tostring(out.effect or "?"),
      subtitle = tostring(out.health or ""),
      glyph = "circle",
    }
  end
  return rows
end

local function effect_rows(query)
  local rows = {}
  for _, effect in ipairs(effects or {}) do
    if contains(effect.name, query) then
      rows[#rows + 1] = {
        id = "effect:" .. effect.name,
        title = effect.name,
        subtitle = noctalia.tr("launcher.apply_effect") .. " → " .. tostring(output_name() or "?"),
        glyph = "sparkles",
      }
    end
  end
  if #rows == 0 then
    rows[1] = {
      id = "",
      title = effects and noctalia.tr("launcher.no_matches") or noctalia.tr("launcher.loading"),
      subtitle = tostring(last_error or ""),
      glyph = effects and "mood-empty" or "loader",
    }
  end
  return rows
end

local function theme_rows(query)
  local rows = {}
  for _, theme in ipairs(themes or {}) do
    if contains(theme.name, query) then
      rows[#rows + 1] = {
        id = "theme:" .. theme.name,
        title = theme.name,
        subtitle = noctalia.tr("launcher.apply_theme") .. " → " .. tostring(output_name() or "?"),
        glyph = "palette",
      }
    end
  end
  if #rows == 0 then
    rows[1] = {
      id = "",
      title = themes and noctalia.tr("launcher.no_matches") or noctalia.tr("launcher.loading"),
      subtitle = "",
      glyph = themes and "mood-empty" or "loader",
    }
  end
  return rows
end

local function apply_one(key, value, what)
  local out = output_name()
  if not out then
    noctalia.notifyError(noctalia.tr("panel.title"), noctalia.tr("launcher.no_output"))
    return
  end
  apply.run(config_path(), out, { { key = key, value = value } }, function(result)
    if result and result.exitCode == 0 then
      noctalia.state.set("refresh_tick", noctalia.nowMs())
      noctalia.notify(noctalia.tr("panel.title"), what .. " → " .. out)
    else
      local err = result and result.stderr ~= "" and result.stderr or ""
      noctalia.notifyError(noctalia.tr("launcher.failed"), tostring(err):gsub("%s+$", ""))
    end
  end)
end

function onQuery(query)
  local text = noctalia.string.trim(query)
  local rows
  local theme_query = string.match(text, "^theme%s+(.*)$")
  if theme_query then
    rows = theme_rows(noctalia.string.trim(theme_query))
  elseif text ~= "" then
    rows = effect_rows(text)
  else
    rows = action_rows()
  end
  launcher.setResults(query, rows)
end

function onActivate(id)
  if id == "panel" then
    noctalia.togglePanel("Denyl911/hyprglaze:picker")
  elseif id == "refresh" then
    noctalia.state.set("refresh_tick", noctalia.nowMs())
  elseif id:sub(1, 7) == "effect:" then
    apply_one("effect", id:sub(8), noctalia.tr("launcher.applied_effect"))
  elseif id:sub(1, 6) == "theme:" then
    apply_one("theme", id:sub(7), noctalia.tr("launcher.applied_theme"))
  end
end