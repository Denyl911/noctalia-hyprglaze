--!nonstrict
-- Staged changes per output. Pure: the panel stages effect/theme/shader picks
-- and `shadertoy.*` parameters, and applies only what differs from the daemon's
-- resolved state.
--
-- Shadertoy keys are dotted (`shadertoy.channel0`, `shadertoy.audio`), which is
-- exactly the `--set` path the daemon writes under [outputs."<name>".shadertoy].

local M = {}

local STRUCTURAL = { "effect", "theme", "shader" }

local function is_param_key(key)
  return type(key) == "string" and string.sub(key, 1, 10) == "shadertoy."
end

local function param_keys(pending)
  local keys = {}
  if type(pending) ~= "table" then return keys end
  for key in pairs(pending) do
    if is_param_key(key) then keys[#keys + 1] = key end
  end
  table.sort(keys)
  return keys
end

local function current(out, key)
  if key == "effect" or key == "theme" or key == "shader" then return out[key] end
  local section, field = string.match(key, "^([%w_]+)%.(.+)$")
  if not section then return nil end
  local params = out.params
  if type(params) ~= "table" then return nil end
  local group = params[section]
  if type(group) ~= "table" then return nil end
  return group[field]
end

-- Absent channels are blank (""), absent audio is off; comparing through the
-- same normalization keeps "clear an unset channel" from counting as a change.
local function normalized(value, key)
  if key == "shadertoy.audio" then
    if value == nil then return false end
    if value == "true" then return true end
    if value == "false" then return false end
    return value == true
  end
  if value == nil then return "" end
  return value
end

function M.changes(out, pending)
  local list = {}
  if type(pending) ~= "table" then return list end
  for _, key in ipairs(STRUCTURAL) do
    local want = pending[key]
    if want ~= nil and want ~= out[key] then
      list[#list + 1] = { key = key, value = want }
    end
  end
  for _, key in ipairs(param_keys(pending)) do
    local want = pending[key]
    if normalized(want, key) ~= normalized(current(out, key), key) then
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

local function param_value(out, key)
  return normalized(current(out, key), key)
end

return M