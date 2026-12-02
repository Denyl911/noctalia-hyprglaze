--!nonstrict
-- Panel: pick the effect, theme and (for the shadertoy effect) the shader and
-- its channels per output, then apply them through one atomic
-- `hyprglaze --set` call. The snapshot comes from the service; picks are staged
-- locally until Apply, so a slow daemon never swallows a keystroke.

local actions = require("./lib/actions.luau")
local apply = require("./lib/apply.luau")
local config = require("./lib/config.luau")
local health_mod = require("./lib/health.luau")
local instances = require("./lib/instances.luau")
local inventory = require("./lib/inventory.luau")
local pending_mod = require("./lib/pending.luau")
local shaders = require("./lib/shaders.luau")

local snap = noctalia.state.get("hyprglaze")
local opened = false
local PAGE_SIZE = 8
local SHADER_PAGE = 6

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
  shaders = nil,
  shaders_error = nil,
  busy = false,
  action_busy = false,
  confirm_stop = nil,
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
  local current
  if key == "effect" or key == "theme" or key == "shader" then
    current = out[key]
  else
    local field = string.match(key, "^shadertoy%.(.+)$")
    local group = out.params and out.params.shadertoy
    current = group and group[field]
    if current == nil and field == "audio" then current = false end
    if current == nil then current = "" end
  end
  if value == current then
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

local function load_shaders()
  state.shaders, state.shaders_error = nil, nil
  local out = ensure_output()
  local extra = {}
  if out and type(out.shader_resolved) == "string" and out.shader_resolved ~= "" then
    local dir = shaders.dirname(out.shader_resolved)
    if dir then extra[#extra + 1] = dir end
  end
  shaders.scan(extra, function(list, err)
    state.shaders, state.shaders_error = list, err
    if opened then render() end
  end)
end

local function refresh()
  state.page = 0
  state.confirm_stop = nil
  state.effects, state.themes, state.shaders = nil, nil, nil
  state.effects_error, state.themes_error, state.shaders_error = nil, nil, nil
  noctalia.state.set("refresh_tick", noctalia.nowMs())
  load_inventories()
  if state.tab == "shadertoy" then load_shaders() end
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

local function refresh_soon()
  noctalia.state.set("refresh_tick", noctalia.nowMs())
end

local function label_row(key, value, color)
  return ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr(key), color = "on_surface_variant", width = 110 }),
    ui.label({ text = tostring(value), color = color or "on_surface" }),
  })
end

local STOP_CONFIRM_MS = 5000

local function start_instance(out)
  if state.action_busy then return end
  if not actions.can_start(snap and snap.installed, out.instance) then return end
  state.action_busy = true
  state.message = tr("instance.starting")
  state.message_error = false
  render()
  -- Fire-and-forget: the daemon runs forever, so a result callback would never
  -- fire. The service snapshot reports when it shows up.
  local accepted = noctalia.runAsync(actions.start_argv(config_path(), out.name))
  state.action_busy = false
  state.message = accepted and tr("instance.started") or tr("instance.start_failed")
  state.message_error = not accepted
  refresh_soon()
  render()
end

local function stop_instance(out)
  if state.action_busy then return end
  if not actions.can_stop(out.instance, noctalia.commandExists("pkill")) then return end

  local now = noctalia.nowMs()
  local armed = state.confirm_stop
  if not (armed and armed.output == out.name and now < armed.until_ms) then
    state.confirm_stop = { output = out.name, until_ms = now + STOP_CONFIRM_MS }
    state.message = tr("instance.stop_confirm")
    state.message_error = false
    render()
    return
  end

  state.confirm_stop = nil
  state.action_busy = true
  state.message = tr("instance.stopping")
  state.message_error = false
  render()

  local accepted = noctalia.runAsync(actions.stop_argv(instances.kill_pattern(out.name)), function(result)
    state.action_busy = false
    if result and result.exitCode == 0 then
      state.message = tr("instance.stopped")
      state.message_error = false
    else
      local code = result and result.exitCode or "?"
      state.message = tr("instance.stop_failed") .. " (pkill " .. tostring(code) .. ")"
      state.message_error = true
    end
    refresh_soon()
    render()
  end)
  if not accepted then
    state.action_busy = false
    state.message = tr("instance.stop_failed")
    state.message_error = true
    render()
  end
end

local function instance_content(out)
  local children = {
    ui.label({ text = tr("instance.title") .. " · " .. tostring(out.name), fontWeight = "bold" }),
    label_row("instance.health", out.health, health_mod.color(out.health)),
  }
  if out.reload_seq ~= nil then
    children[#children + 1] = label_row("instance.reloads", out.reload_seq)
  end
  if out.last_error then
    children[#children + 1] = ui.label({ text = tostring(out.last_error), color = "error", maxLines = 2 })
  end
  children[#children + 1] = ui.separator({ spacing = 4 })
  if out.instance then
    children[#children + 1] = label_row("instance.pid", out.instance.pid)
    if out.instance.config then
      children[#children + 1] = label_row("instance.config", out.instance.config)
    end
    if out.instance.has_override then
      children[#children + 1] = ui.label({ text = tr("panel.cli_override"), color = "error", fontSize = 11 })
    end
    local armed = state.confirm_stop and state.confirm_stop.output == out.name
      and noctalia.nowMs() < state.confirm_stop.until_ms
    children[#children + 1] = ui.button({
      text = armed and tr("instance.stop_confirm_button") or tr("instance.stop"),
      variant = "destructive",
      controlSize = "sm",
      tooltip = tr("instance.stop_hint"),
      enabled = actions.can_stop(out.instance, noctalia.commandExists("pkill")) and not state.action_busy,
      onClick = function()
        stop_instance(out)
      end,
    })
  else
    children[#children + 1] = ui.label({ text = tr("panel.no_instance"), color = "on_surface_variant" })
    children[#children + 1] = ui.button({
      text = tr("instance.start"),
      variant = "primary",
      controlSize = "sm",
      tooltip = tr("instance.start_hint"),
      enabled = actions.can_start(snap and snap.installed, out.instance) and not state.action_busy,
      onClick = function()
        start_instance(out)
      end,
    })
  end
  if snap and snap.dump_error then
    children[#children + 1] = ui.label({ text = tr("panel.dump_error") .. ": " .. tostring(snap.dump_error), color = "error", fontSize = 11 })
  end
  return ui.column({ gap = 8 }, children)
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

local function channel_value(out, index)
  local key = "shadertoy.channel" .. index
  local staged = state.pending[out.name]
  if staged and staged[key] ~= nil then return staged[key] end
  local group = out.params and out.params.shadertoy
  return (group and group[key]) or ""
end

local function audio_value(out)
  local staged = state.pending[out.name]
  if staged and staged["shadertoy.audio"] ~= nil then
    return staged["shadertoy.audio"] == true
  end
  local group = out.params and out.params.shadertoy
  return group and group.audio == true or false
end

local function shadertoy_content(out)
  local current = desired(out, "shader") or ""
  local resolved = out.shader_resolved or current

  local entries = {
    { name = tr("panel.bundled_demo"), file = "" },
  }
  if current ~= "" then
    entries[#entries + 1] = { name = tr("panel.current_shader"), file = current }
  end
  for _, item in ipairs(state.shaders or {}) do
    if item.file ~= current then entries[#entries + 1] = item end
  end

  local filtered = {}
  for _, item in ipairs(entries) do
    if matches(item.name) or matches(item.file) then filtered[#filtered + 1] = item end
  end
  local total = #filtered
  local pages = math.max(1, math.ceil(total / SHADER_PAGE))
  if state.page > pages - 1 then state.page = pages - 1 end
  local first = state.page * SHADER_PAGE + 1
  local last = math.min(total, first + SHADER_PAGE - 1)

  local list = {}
  for index = first, last do
    local item = filtered[index]
    local selected = item.file == current
    list[#list + 1] = ui.row({
      key = "shader-" .. (item.file == "" and "default" or item.file),
      gap = 6,
      align = "center",
      padding = 6,
      radius = 6,
      fill = selected and "primary/0.2" or "surface_container/0.35",
      onClick = function()
        stage("shader", item.file)
      end,
    }, {
      ui.glyph({ name = selected and "check" or "file-code", size = 14, color = selected and "primary" or "on_surface_variant" }),
      ui.label({ text = item.name, maxWidth = 380, maxLines = 1 }),
      ui.spacer({ flexGrow = 1 }),
      ui.label({ text = item.file == "" and "" or shaders.dirname(item.file) or "", fontSize = 10, color = "on_surface_variant", maxWidth = 150, maxLines = 1 }),
    })
  end

  local left = {
    ui.label({
      text = tr("panel.shader_now") .. ": " .. tostring(resolved),
      fontSize = 11,
      color = "on_surface_variant",
      maxWidth = 500,
      maxLines = 1,
    }),
  }
  for _, row in ipairs(list) do left[#left + 1] = row end
  if total == 0 then
    left[#left + 1] = ui.label({ text = tr("panel.no_matches"), color = "on_surface_variant" })
  else
    left[#left + 1] = ui.row({ gap = 6, align = "center" }, {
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
    })
  end
  if state.shaders_error then
    left[#left + 1] = ui.label({ text = tr("panel.shaders_error") .. ": " .. state.shaders_error, color = "error", fontSize = 11 })
  elseif not state.shaders then
    left[#left + 1] = ui.label({ text = tr("panel.loading"), color = "on_surface_variant", fontSize = 11 })
  end

  local channels = {
    ui.label({ text = tr("panel.channels"), fontWeight = "bold" }),
  }
  for index = 0, 3 do
    local key = "shadertoy.channel" .. index
    local value = channel_value(out, index)
    channels[#channels + 1] = ui.row({ gap = 6, align = "center" }, {
      ui.label({ text = "iCh" .. index, width = 32, color = "on_surface_variant", fontSize = 11 }),
      ui.input({
        key = "chan" .. index .. "-" .. out.name,
        value = value,
        placeholder = tr("panel.channel_placeholder"),
        controlSize = "sm",
        flexGrow = 1,
        onChange = function(text)
          stage(key, text)
        end,
      }),
      ui.button({
        text = "×",
        variant = "ghost",
        controlSize = "sm",
        enabled = value ~= "",
        onClick = function()
          stage(key, "")
        end,
      }),
    })
  end
  channels[#channels + 1] = ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = tr("panel.audio"), color = "on_surface_variant" }),
    ui.toggle({
      checked = audio_value(out),
      onChange = function(value)
        stage("shadertoy.audio", value == true or value == "true")
      end,
    }),
  })
  channels[#channels + 1] = ui.label({
    text = tr("panel.channels_hint"),
    fontSize = 11,
    color = "on_surface_variant",
    maxLines = 3,
  })

  return ui.row({ gap = 12, align = "start" }, {
    ui.column({ gap = 6, width = 500 }, left),
    ui.column({ gap = 8, flexGrow = 1 }, channels),
  })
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
      state.confirm_stop = nil
      if id == "shadertoy" and not state.shaders and not state.shaders_error then load_shaders() end
      render()
    end,
  })
end

local function paginated(out, source, inv_error, page_size)
  local filtered = {}
  for _, item in ipairs(source) do
    if matches(item.name) then filtered[#filtered + 1] = item end
  end
  local total = #filtered
  local pages = math.max(1, math.ceil(total / page_size))
  if state.page > pages - 1 then state.page = pages - 1 end
  local first = state.page * page_size + 1
  local last = math.min(total, first + page_size - 1)
  local page_items = {}
  for index = first, last do page_items[#page_items + 1] = filtered[index] end

  local children = {}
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
    children[#children + 1] = ui.row({ gap = 6, align = "center" }, {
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
    })
  end
  if inv_error then
    children[#children + 1] = ui.label({ text = tr("panel.inventory_error") .. ": " .. inv_error, color = "error", fontSize = 11 })
  end
  return children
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
        state.confirm_stop = nil
        render()
      end,
    })
    chips[#chips + 1] = ui.glyph({
      name = health_mod.glyph(candidate.health),
      size = 14,
      color = health_mod.color(candidate.health),
    })
  end
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, chips)

  if not out then
    children[#children + 1] = ui.label({ text = tr("panel.no_outputs") })
    panel.render(ui.column({ gap = 10, padding = 12 }, children))
    return
  end

  local shader_effect = desired(out, "effect") == "shadertoy"
  if state.tab == "shadertoy" and not shader_effect then state.tab = "effect" end

  local tabs = {
    tab_button("effect", tr("panel.effect")),
    tab_button("theme", tr("panel.theme")),
    tab_button("instance", tr("panel.instance")),
  }
  if shader_effect then tabs[#tabs + 1] = tab_button("shadertoy", tr("panel.shadertoy")) end
  tabs[#tabs + 1] = ui.spacer({ flexGrow = 1 })
  tabs[#tabs + 1] = ui.label({ text = tostring(snap.config_path or ""), fontSize = 11, color = "on_surface_variant" })
  children[#children + 1] = ui.row({ gap = 8, align = "center" }, tabs)

  if state.tab ~= "instance" then
    children[#children + 1] = ui.input({
      key = "search",
      value = state.query,
      placeholder = state.tab == "effect" and tr("panel.search_effects")
        or state.tab == "theme" and tr("panel.search_themes")
        or tr("panel.search_shaders"),
      controlSize = "sm",
      onChange = function(value)
        state.query = value
        state.page = 0
        render()
      end,
    })
  end

  if state.tab == "instance" then
    children[#children + 1] = instance_content(out)
  elseif state.tab == "shadertoy" then
    children[#children + 1] = shadertoy_content(out)
  else
    local source = state.tab == "effect" and state.effects or state.themes
    local inv_error = state.tab == "effect" and state.effects_error or state.themes_error
    if inv_error then
      children[#children + 1] = ui.label({ text = tr("panel.inventory_error") .. ": " .. inv_error, color = "error" })
    elseif not source then
      children[#children + 1] = ui.label({ text = tr("panel.loading"), color = "on_surface_variant" })
    else
      for _, child in ipairs(paginated(out, source, nil, PAGE_SIZE)) do
        children[#children + 1] = child
      end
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
  if dirty and staged and (staged.effect or staged.theme or staged.shader) then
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
  if state.tab == "shadertoy" and not state.shaders and not state.shaders_error then load_shaders() end
end

function onClose()
  opened = false
  state.confirm_stop = nil
end

noctalia.state.watch("hyprglaze", function(value)
  snap = value
  ensure_output()
  if opened then render() end
end)