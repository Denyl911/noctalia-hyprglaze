--!nonstrict
-- Bar widget: the effect running on this bar's output. Click opens the panel.

local health = require("./lib/health.luau")

local snap = noctalia.state.get("hyprglaze")

noctalia.setUpdateInterval(2000)

local function output_name()
  if barWidget.outputName then
    local name = barWidget.outputName()
    if name then return name end
  end
  return noctalia.focusedOutputName()
end

local function find_output(s, name)
  if not (s and s.outputs and name) then return nil end
  for _, out in ipairs(s.outputs) do
    if out.name == name then return out end
  end
  return nil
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
  local out = find_output(s, name)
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