--!nonstrict
-- Bar widget: the effect running on this bar's output. Click opens the panel.

local health = require("./lib/health.luau")
local snapshot_mod = require("./lib/snapshot.luau")

local snap = noctalia.state.get("hyprglaze")

noctalia.setUpdateInterval(2000)

local function output_name()
  if barWidget.outputName then
    local name = barWidget.outputName()
    if name then return name end
  end
  return noctalia.focusedOutputName()
end

local function render()
  local s = snap
  barWidget.setGlyph("sparkles")
  if not s then
    barWidget.setText("…")
    barWidget.setTooltip("hyprglaze")
    return
  end
  if s.installed == false then
    barWidget.setText("hyprglaze?")
    barWidget.setTooltip("hyprglaze is not installed")
    return
  end
  local name = output_name()
  local out = snapshot_mod.find_output(s.outputs, name)
  if not out then
    barWidget.setText("hyprglaze")
    barWidget.setTooltip("hyprglaze: no output named " .. tostring(name))
    return
  end
  barWidget.setText(out.effect or "?")
  barWidget.setGlyph(health.glyph(out.health))
  barWidget.setGlyphColor(health.color(out.health))
  barWidget.setTooltip({
    { key = name, value = tostring(out.effect) .. (out.theme and (" · " .. tostring(out.theme)) or "") },
    { key = noctalia.tr("widget.health"), value = tostring(out.health) },
  })
end

noctalia.state.watch("hyprglaze", function(value)
  snap = value
  render()
end)

function update()
  render()
end

function onClick()
  noctalia.togglePanel("Denyl911/hyprglaze:picker")
end

render()