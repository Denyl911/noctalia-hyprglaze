--!nonstrict
-- Staged changes per output. Pure: the panel stages effect/theme picks and
-- applies only what actually differs from the daemon's resolved state.

local M = {}

local STRUCTURAL = { "effect", "theme" }

function M.changes(out, pending)
  local list = {}
  if not pending then return list end
  for _, key in ipairs(STRUCTURAL) do
    local want = pending[key]
    if want ~= nil and want ~= out[key] then
      list[#list + 1] = { key = key, value = want }
    end
  end
  return list
end

function M.dirty(out, pending)
  return #M.changes(out, pending) > 0
end

function M.set(pending, key, value)
  pending = pending or {}
  pending[key] = value
  return pending
end

return M