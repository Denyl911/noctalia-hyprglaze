--!nonstrict
-- TOML literal formatting. Every value that reaches the config goes through
-- here, so themes with spaces or non-ASCII text and paths with quotes are safe
-- argv arguments (hyprglaze --set takes TOML literals, never shell words).

local M = {}

-- Bytes still illegal raw in a TOML basic string after the named escapes
-- below: C0 controls other than tab/LF/CR, plus DEL. (\n, \t, \r are already
-- backslash sequences by the time this runs, so 9/10/13 are excluded.)
local CTRL_PATTERN = "[" .. (function()
  local bytes = {}
  for i = 1, 31 do
    if i ~= 9 and i ~= 10 and i ~= 13 then bytes[#bytes + 1] = string.char(i) end
  end
  bytes[#bytes + 1] = string.char(127)
  return table.concat(bytes)
end)() .. "]"

local function escape_basic(s)
  local out = tostring(s)
  out = out:gsub("\\", "\\\\")
  out = out:gsub('"', '\\"')
  out = out:gsub("\n", "\\n")
  out = out:gsub("\t", "\\t")
  out = out:gsub("\r", "\\r")
  out = out:gsub(CTRL_PATTERN, function(c)
    return string.format("\\u%04X", string.byte(c))
  end)
  return out
end

function M.toml_string(value)
  return '"' .. escape_basic(value) .. '"'
end

function M.toml_value(value)
  local t = type(value)
  if t == "string" then return M.toml_string(value) end
  if t == "boolean" then return value and "true" or "false" end
  if t == "number" then
    local s = tostring(value)
    -- Integral floats from a slider ("2") would write an integer where the
    -- daemon expects a float; keep the decimal point.
    if not s:find("[%.eE]") then s = s .. ".0" end
    return s
  end
  error("unsupported TOML value type: " .. t)
end

return M