--!nonstrict
-- Control-center tile: opens the hyprglaze panel, right-click refreshes.

local snap = noctalia.state.get("hyprglaze")

local function render()
  local s = snap
  local count = 0
  if s and s.outputs then count = #s.outputs end
  shortcut.setIcon("sparkles")
  shortcut.setLabel(noctalia.tr("shortcut.label") .. " (" .. tostring(count) .. ")")
  shortcut.setActive(s ~= nil and s.installed ~= false)
  shortcut.setEnabled(true)
end

noctalia.state.watch("hyprglaze", function(value)
  snap = value
  render()
end)

function onClick()
  noctalia.togglePanel("Denyl911/hyprglaze:picker")
end

function onRightClick()
  noctalia.state.set("refresh_tick", noctalia.nowMs())
end

render()