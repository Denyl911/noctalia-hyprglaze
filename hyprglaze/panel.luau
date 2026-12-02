--!nonstrict
-- Panel (M4, read-only): per-output overview of what hyprglaze is running,
-- instance health from the status files, config path, and a refresh action.
-- The effect/theme/Shadertoy pickers land in M5 on top of this snapshot.

local snap = noctalia.state.get("hyprglaze")
local opened = false

local function label_row(key, value, color)
  return ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = noctalia.tr(key), color = "on_surface_variant" }),
    ui.label({ text = tostring(value), color = color or "on_surface" }),
  })
end

local function health_color(health)
  if health == "ok" then return "primary" end
  if health == "error" or health == "config-error" then return "error" end
  return "on_surface_variant"
end

local function render()
  local s = snap
  local children = {
    ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "sparkles", size = 18 }),
      ui.label({ text = noctalia.tr("panel.title"), fontSize = 18, fontWeight = "bold" }),
      ui.spacer({ flexGrow = 1 }),
      ui.button({
        text = noctalia.tr("panel.refresh"),
        variant = "secondary",
        controlSize = "sm",
        onClick = function()
          noctalia.state.set("refresh_tick", noctalia.nowMs())
        end,
      }),
      ui.button({
        text = noctalia.tr("panel.settings"),
        variant = "ghost",
        controlSize = "sm",
        onClick = function()
          noctalia.openSettings()
        end,
      }),
    }),
  }

  if not s then
    children[#children + 1] = ui.label({ text = noctalia.tr("panel.waiting") })
  elseif s.installed == false then
    children[#children + 1] = ui.label({ text = noctalia.tr("panel.not_installed"), color = "error" })
  else
    children[#children + 1] = label_row("panel.config", s.config_path or "?")
    if s.dump_error then
      children[#children + 1] = ui.label({
        text = noctalia.tr("panel.dump_error") .. ": " .. tostring(s.dump_error),
        color = "error",
      })
    end
    for _, out in ipairs(s.outputs or {}) do
      local lines = {
        ui.row({ gap = 8, align = "center" }, {
          ui.label({ text = tostring(out.name), fontWeight = "bold" }),
          ui.label({ text = tostring(out.effect), color = "on_surface" }),
          ui.label({ text = tostring(out.theme or ""), color = "on_surface_variant" }),
          ui.spacer({ flexGrow = 1 }),
          ui.label({ text = tostring(out.health), color = health_color(out.health) }),
        }),
      }
      if out.instance then
        lines[#lines + 1] = label_row("panel.instance", "pid " .. tostring(out.instance.pid) ..
          (out.instance.has_override and ("  ·  " .. noctalia.tr("panel.cli_override")) or ""))
      else
        lines[#lines + 1] = label_row("panel.instance", noctalia.tr("panel.no_instance"))
      end
      if out.last_error then
        lines[#lines + 1] = ui.label({ text = tostring(out.last_error), color = "error" })
      end
      children[#children + 1] = ui.column({
        gap = 4,
        padding = 8,
        radius = 8,
        fill = "surface_container/0.5",
      }, lines)
    end
  end

  panel.render(ui.column({ gap = 10, padding = 12 }, children))
end

function onOpen(_context)
  opened = true
  render()
end

function onClose()
  opened = false
end

noctalia.state.watch("hyprglaze", function(value)
  snap = value
  if opened then render() end
end)