--!nonstrict
-- Panel (M5): pick the effect and theme per output and apply them through one
-- atomic `hyprglaze --set` call. The snapshot comes from the service; picks are
-- staged locally until Apply, so a slow daemon never swallows a keystroke.

local apply = require("./lib/apply.luau")
local config = require("./lib/config.luau")
local inventory = require("./lib/inventory.luau")
local pending_mod = require("./lib/pending.luau")

local snap = noctalia.state.get("hyprglaze")
local opened = false
local PAGE_SIZE = 8

local state = {
  output = nil,
  tab = "effect",
  query = "",
  page = 0,
  pending = {},
  effects = nil,
  themes = nil,
  effects_error = nil,
  themes_error = nil,
  busy = false,
  message = nil,
  message_error = false,
}

local tr = noctalia.tr
local render

local function config_path()
  local s = snap
  if s and type(s.config_path) == "string" and s.config_path ~= "" then return s.config_path end
  return config.resolve()
end

local function find_output(name)
  if not (snap and snap.outputs) then return nil end
  for _, out in ipairs(snap.outputs) do
    if out.name == name then return out end
  end
  return nil
end

local function ensure_output()
  local s = snap
  if not (s and s.outputs and #s.outputs > 0) then return nil end
  local out = state.output and find_output(state.output) or nil
  if out then return out end
  local focused = nil
  for _, candidate in ipairs(s.outputs) do
    if candidate.focused then focused = candidate end
  end
  out = focused or s.outputs[1]
  state.output = out.name
  return out
end

local function pending_for(name)
  state.pending[name] = state.pending[name] or {}
  return state.pending[name]
end

local function desired(out, key)
  local staged = state.pending[out.name]
  if staged and staged[key] ~= nil then return staged[key] end
  return out[key]
end

local function stage(key, value)
  local out = ensure_output()
  if not out then return end
  local staged = pending_for(out.name)
  if value == out[key] then
    staged[key] = nil
  else
    staged[key] = value
  end
  render()
end

local function matches(name)
  local q = state.query
  if q == "" then return true end
  return string.find(string.lower(name), string.lower(q), 1, true) ~= nil
end

local function load_inventories()
  local cfg = config_path()
  inventory.fetch_effects(cfg, function(list, err)
    state.effects, state.effects_error = list, err
    if opened then render() end
  end)
  inventory.fetch_themes(cfg, function(list, err)
    state.themes, state.themes_error = list, err
    if opened then render() end
  end)
end

local function refresh()
  state.page = 0
  state.effects, state.themes = nil, nil
  state.effects_error, state.themes_error = nil, nil
  noctalia.state.set("refresh_tick", noctalia.nowMs())
  load_inventories()
  render()
end

local function apply_changes()
  local out = ensure_output()
  if not out or state.busy then return end
  local changes = pending_mod.changes(out, state.pending[out.name])
  if #changes == 0 then return end

  state.busy = true
  state.message = tr("panel.applying")
  state.message_error = false
  render()

  local accepted = apply.run(config_path(), out.name, changes, function(result)
    state.busy = false
    if result and result.exitCode == 0 then
      state.pending[out.name] = nil
      state.message = tr("panel.applied")
      state.message_error = false
      noctalia.state.set("refresh_tick", noctalia.nowMs())
      if noctalia.getConfig("notify_on_apply") ~= false then
        noctalia.notify(tr("panel.title"), tr("panel.applied_to") .. " " .. tostring(out.name))
      end
    else
      local err = result and result.stderr ~= "" and result.stderr or tr("panel.apply_failed_unknown")
      state.message = tr("panel.apply_failed") .. ": " .. tostring(err):gsub("%s+$", "")
      state.message_error = true
    end
    render()
  end)
  if not accepted then
    state.busy = false
    state.message = tr("panel.apply_failed") .. ": " .. tr("panel.apply_failed_unknown")
    state.message_error = true
    render()
  end
end

local function reset_changes()
  local out = ensure_output()
  if out then state.pending[out.name] = nil end
  state.message = nil
  render()
end

local function swatches(theme)
  local boxes = {}
  for _, color in ipairs(theme.colors or {}) do
    boxes[#boxes + 1] = ui.box({ fill = color, width = 12, height = 12, radius = 2 })
  end
  return boxes
end

local function health_glyph(out)
  if out.health == "ok" then return "circle-check" end
  if out.health == "error" or out.health == "config-error" then return "alert-triangle" end
  return "circle"
end

local function health_color(out)
  if out.health == "ok" then return "primary" end
  if out.health == "error" or out.health == "config-error" then return "error" end
  return "on_surface_variant"
end

local function effect_rows(out, items)
  local children = {}
  local staged = desired(out, "effect")
  for _, effect in ipairs(items or {}) do
      local selected = staged == effect.name
      children[#children + 1] = ui.row({
        key = "effect-" .. effect.name,
        gap = 8,
        align = "center",
        padding = 6,
        radius = 6,
        fill = selected and "primary/0.2" or "surface_container/0.35",
        onClick = function()
          stage("effect", effect.name)
        end,
      }, {
        ui.glyph({ name = selected and "check" or "sparkles", size = 14, color = selected and "primary" or "on_surface_variant" }),
        ui.label({ text = effect.name }),
        ui.spacer({ flexGrow = 1 }),
        ui.label({ text = effect.default_shader or "", fontSize = 11, color = "on_surface_variant" }),
      })
  end
  return children
end

local function theme_rows(out, items)
  local children = {}
  local staged = desired(out, "theme")
  for _, theme in ipairs(items or {}) do
      local selected = staged == theme.name
      children[#children + 1] = ui.row({
        key = "theme-" .. theme.name,
        gap = 4,
        align = "center",
        padding = 6,
        radius = 6,
        fill = selected and "primary/0.2" or "surface_container/0.35",
        onClick = function()
          stage("theme", theme.name)
        end,
      }, {
        ui.glyph({ name = selected and "check" or "palette", size = 14, color = selected and "primary" or "on_surface_variant" }),
        ui.row({ gap = 3, align = "center" }, swatches(theme)),
        ui.label({ text = theme.name }),
        ui.spacer({ flexGrow = 1 }),
        ui.label({ text = theme.variant or "", fontSize = 11, color = "on_surface_variant" }),
      })
  end
  return children
end

local function tab_button(id, label)
  local active = state.tab == id
  return ui.button({
    key = "tab-" .. id,
    text = label,
    variant = active and "primary" or "ghost",
    controlSize = "sm",
    onClick = function()
      state.tab = id
      state.query = ""
      state.page = 0
      render()
    end,
  })
end

function render()
  if not opened then return end

  local children = {
    ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "sparkles", size = 18 }),
      ui.label({ text = tr("panel.title"), fontSize = 18, fontWeight = "bold" }),
      ui.spacer({ flexGrow = 1 }),
      ui.button({ text = tr("panel.refresh"), variant = "secondary", controlSize = "sm", onClick = refresh }),
      ui.button({ text = tr("panel.settings"), variant = "ghost", controlSize = "sm", onClick = function()
        noctalia.openSettings()
      end }),
    }),
  }

  if not snap then
    children[#children + 1] = ui.label({ text = tr("panel.waiting") })
    panel.render(ui.column({ gap = 10, padding = 12 }, children))
    return
  end
  if snap.installed == false then
    children[#children + 1] = ui.label({ text = tr("panel.not_installed"), color = "error" })
    panel.render(ui.column({ gap = 10, padding = 12 }, children))
    return
  end

  local out = ensure_output()

  -- Output chips.
  local chips = {}
  for _, candidate in ipairs(snap.outputs or {}) do
    local selected = out and candidate.name == out.name
    chips[#chips + 1] = ui.button({
      key = "output-" .. candidate.name,
      text = candidate.name,
      variant = selected and "primary" or "secondary",
      controlSize = "sm",
      onClick = function()
        state.output = candidate.name
        state.query = ""
        state.page = 0
        render()
      end,
    })
    chips[#chips + 1] = ui.glyph({
      name = health_glyph(candidate),
      size = 14,
      color = health_color(candidate),
    })
  end
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, chips)

  if not out then
    children[#children + 1] = ui.label({ text = tr("panel.no_outputs") })
    panel.render(ui.column({ gap = 10, padding = 12 }, children))
    return
  end

  children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
    tab_button("effect", tr("panel.effect")),
    tab_button("theme", tr("panel.theme")),
    ui.spacer({ flexGrow = 1 }),
    ui.label({ text = tostring(snap.config_path or ""), fontSize = 11, color = "on_surface_variant" }),
  })

  children[#children + 1] = ui.input({
    key = "search",
    value = state.query,
    placeholder = state.tab == "effect" and tr("panel.search_effects") or tr("panel.search_themes"),
    controlSize = "sm",
    onChange = function(value)
      state.query = value
      state.page = 0
      render()
    end,
  })

  local source = state.tab == "effect" and state.effects or state.themes
  local inv_error = state.tab == "effect" and state.effects_error or state.themes_error
  if inv_error then
    children[#children + 1] = ui.label({ text = tr("panel.inventory_error") .. ": " .. inv_error, color = "error" })
  elseif not source then
    children[#children + 1] = ui.label({ text = tr("panel.loading"), color = "on_surface_variant" })
  else
    local filtered = {}
    for _, item in ipairs(source) do
      if matches(item.name) then filtered[#filtered + 1] = item end
    end
    local total = #filtered
    local pages = math.max(1, math.ceil(total / PAGE_SIZE))
    if state.page > pages - 1 then state.page = pages - 1 end
    local first = state.page * PAGE_SIZE + 1
    local last = math.min(total, first + PAGE_SIZE - 1)
    local page_items = {}
    for i = first, last do page_items[#page_items + 1] = filtered[i] end

    local rows
    if state.tab == "effect" then
      rows = effect_rows(out, page_items)
    else
      rows = theme_rows(out, page_items)
    end
    for _, row in ipairs(rows or {}) do children[#children + 1] = row end

    if total == 0 then
      children[#children + 1] = ui.label({ text = tr("panel.no_matches"), color = "on_surface_variant" })
    else
      local pager = {
        ui.button({
          text = "‹",
          variant = "ghost",
          controlSize = "sm",
          enabled = state.page > 0,
          onClick = function()
            state.page = state.page - 1
            render()
          end,
        }),
        ui.label({ text = tostring(first) .. "–" .. tostring(last) .. " / " .. tostring(total), fontSize = 11, color = "on_surface_variant" }),
        ui.button({
          text = "›",
          variant = "ghost",
          controlSize = "sm",
          enabled = state.page < pages - 1,
          onClick = function()
            state.page = state.page + 1
            render()
          end,
        }),
      }
      children[#children + 1] = ui.row({ gap = 6, align = "center" }, pager)
    end
  end

  -- Footer: current vs staged, Apply/Reset, message.
  local staged = state.pending[out.name]
  local dirty = pending_mod.dirty(out, staged)
  children[#children + 1] = ui.separator({ spacing = 4 })
  local footer = {
    ui.label({
      text = tostring(desired(out, "effect")) .. "  ·  " .. tostring(desired(out, "theme") or ""),
      color = dirty and "primary" or "on_surface_variant",
    }),
  }
  if dirty and staged and staged.effect then
    footer[#footer + 1] = ui.label({ text = "(" .. tr("panel.staged") .. ")", fontSize = 11, color = "on_surface_variant" })
  end
  footer[#footer + 1] = ui.spacer({ flexGrow = 1 })
  footer[#footer + 1] = ui.button({
    text = tr("panel.reset"),
    variant = "ghost",
    controlSize = "sm",
    enabled = dirty and not state.busy,
    onClick = reset_changes,
  })
  footer[#footer + 1] = ui.button({
    text = state.busy and tr("panel.applying") or (tr("panel.apply") .. " → " .. tostring(out.name)),
    variant = "primary",
    controlSize = "sm",
    enabled = dirty and not state.busy,
    onClick = apply_changes,
  })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, footer)
  if state.message then
    children[#children + 1] = ui.label({
      text = state.message,
      color = state.message_error and "error" or "on_surface_variant",
      fontSize = 11,
    })
  end

  panel.render(ui.column({ gap = 8, padding = 12 }, children))
end

function onOpen(_context)
  opened = true
  ensure_output()
  render()
  if not state.effects and not state.effects_error then load_inventories() end
end

function onClose()
  opened = false
end

noctalia.state.watch("hyprglaze", function(value)
  snap = value
  ensure_output()
  if opened then render() end
end)