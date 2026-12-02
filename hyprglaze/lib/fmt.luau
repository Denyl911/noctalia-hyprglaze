--!nonstrict
-- TOML literal formatting. Every value that reaches the config goes through
-- here, so themes with spaces or non-ASCII text and paths with quotes are safe
-- argv arguments (hyprglaze --set takes TOML literals, never shell words).

local M = {}

local function escape_basic(s)
  local out = tostring(s)
  out = out:gsub("\\", "\\\\")
  out = out:gsub('"', '\\"')
  out = out:gsub("\n", "\\n")
  out = out:gsub("\t", "\\t")
  out = out:gsub("\r", "\\r")
  return out
end

function M.toml_string(value)
  return '"' .. escape_basic(value) .. '"'
end

function M.toml_value(value)
  local t = type(value)
  if t == "string" then return M.toml_string(value) end
  if t == "boolean" then return value and "true" or "false" end
  if t == "number" then return tostring(value) end
  error("unsupported TOML value type: " .. t)
end

function M.key_value(key, value)
  return key .. "=" .. M.toml_value(value)
end

return M