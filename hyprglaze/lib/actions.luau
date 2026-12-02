--!nonstrict
-- Instance lifecycle actions. Pure argv builders so the test harness can check
-- them without touching a live daemon.

local M = {}

--- Start argv for a pinned instance. Fire-and-forget: the daemon runs forever,
--- so the caller must not wait for a result callback.
function M.start_argv(config_path, output)
  return { "hyprglaze", "--config", config_path, "--output", output }
end

--- Stop argv. `pattern` must come from instances.kill_pattern(), which anchors
--- on the exact `--output <name>` argument (DP-1 never matches DP-10).
function M.stop_argv(pattern)
  return { "pkill", "-f", pattern }
end

--- A start is only safe for an installed daemon on an output with no instance.
function M.can_start(installed, instance)
  return installed == true and instance == nil
end

--- A stop is only safe for a real instance we can address by output.
function M.can_stop(instance, pkill_available)
  return instance ~= nil and instance.pid ~= nil and pkill_available ~= false
end

return M