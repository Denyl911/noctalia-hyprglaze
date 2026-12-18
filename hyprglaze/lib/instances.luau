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

local function flag_value(cmd, flag)
  return string.match(cmd, "%-%-" .. flag .. "%s+(%S+)") or string.match(cmd, "%-%-" .. flag .. "=(%S+)")
end

function M.parse(text)
  local list = {}
  for line in string.gmatch(text or "", "[^\r\n]+") do
    local pid_s, cmd = string.match(line, "^%s*(%d+)%s+(.+)$")
    -- pgrep -f matches any command line containing "hyprglaze"; keep only
    -- lines where the executable (first token) is hyprglaze. Anchoring to
    -- the first token keeps e.g. `vim /path/hyprglaze --output DP-1` out.
    local exe = cmd and string.match(cmd, "^(%S+)")
    local base = exe and string.match(exe, "([^/]+)$")
    if pid_s and base == "hyprglaze" then
      local has_override = false
      for flag in string.gmatch(cmd, "%-%-[%w%-]+") do
        if OVERRIDE_FLAGS[flag] then has_override = true end
      end
      list[#list + 1] = {
        pid = tonumber(pid_s),
        output = flag_value(cmd, "output"),
        config = flag_value(cmd, "config"),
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

-- POSIX ERE pattern for one output, anchored on the executable at the start
-- of the command line and on the exact --output argument (= or space form):
-- DP-1 must never match DP-10 or DP-11, and a random editor mentioning
-- hyprglaze in an argument must not match either.
function M.kill_pattern(output)
  local esc = tostring(output):gsub("([%.%*%+%?%(%)%[%]%^%$|\\{}])", "\\%1")
  return "^([^ ]*/)?hyprglaze .*--output[= ]" .. esc .. "( |$)"
end

return M