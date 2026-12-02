--!nonstrict
-- Parse the output of `pgrep -af hyprglaze` into instances. Pure, so the test
-- harness feeds it fixtures instead of starting daemons.

local M = {}

-- Flags that a config reload silently drops (see the integration plan): an
-- instance launched with these stops honoring them after the first reload.
local OVERRIDE_FLAGS = {
  ["--effect"] = true,
  ["--theme"] = true,
  ["--shader"] = true,
}

function M.parse(text)
  local list = {}
  for line in string.gmatch(text or "", "[^\r\n]+") do
    local pid_s, cmd = string.match(line, "^%s*(%d+)%s+(.+)$")
    -- pgrep -f matches any command line containing "hyprglaze"; keep only
    -- lines where it is the executable (bare name or an absolute path).
    if pid_s and (string.find(cmd, "^hyprglaze%s") or string.find(cmd, "[/]hyprglaze%s")) then
      local has_override = false
      for flag in string.gmatch(cmd, "%-%-[%w%-]+") do
        if OVERRIDE_FLAGS[flag] then has_override = true end
      end
      list[#list + 1] = {
        pid = tonumber(pid_s),
        output = string.match(cmd, "%-%-output%s+(%S+)"),
        config = string.match(cmd, "%-%-config%s+(%S+)"),
        has_override = has_override,
        cmd = cmd,
      }
    end
  end
  return list
end

function M.by_output(instances)
  local map = {}
  for _, inst in ipairs(instances) do
    if inst.output then map[inst.output] = inst end
  end
  return map
end

-- POSIX ERE pattern for one output, anchored on the exact argument: DP-1 must
-- never match DP-10 or DP-11.
function M.kill_pattern(output)
  local esc = tostring(output):gsub("([%.%*%+%?%(%)%[%]%^%$|\\{}])", "\\%1")
  return "hyprglaze .*--output " .. esc .. "( |$)"
end

return M