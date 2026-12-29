--!nonstrict
-- Merge compositor outputs, the `hyprglaze --dump -j` view, running instances
-- and status files into the plain table published through noctalia.state.
-- Pure: the test harness calls it with fixtures.

local M = {}

function M.find_output(outputs, name)
  if not (type(outputs) == "table" and name) then return nil end
  for _, out in ipairs(outputs) do
    if out.name == name then return out end
  end
  return nil
end

local function health_of(inst, status, dump_error)
  if dump_error then return "config-error" end
  if not inst then return "stopped" end
  if type(status) ~= "table" then return "starting" end
  if status.ok == false then return "error" end
  if status.pid and inst.pid and status.pid ~= inst.pid then return "stale" end
  return "ok"
end

function M.build(opts)
  local by_output = opts.instance_map or {}
  local dump = opts.dump
  local outputs = {}

  for _, out in ipairs(opts.outputs or {}) do
    local name = out.name
    local resolved = nil
    if type(dump) == "table" and type(dump.outputs) == "table" then
      resolved = dump.outputs[name]
    end
    local inst = by_output[name]
    local status = (opts.statuses or {})[name]

    local entry = {
      name = name,
      width = out.width,
      height = out.height,
      focused = out.focused == true,
      instance = inst and {
        pid = inst.pid,
        has_override = inst.has_override == true,
        config = inst.config,
      } or nil,
      effect = resolved and resolved.effect or (dump and dump.effect),
      -- Explicit shader ("" = the effect's default) vs what the daemon loads.
      shader = resolved and resolved.shader or (dump and dump.shader),
      shader_resolved = resolved and resolved.shader_resolved or (dump and dump.shader_resolved),
      theme = resolved and resolved.theme or (dump and dump.theme),
      params = resolved and resolved.params or (dump and dump.params),
      cursor = resolved and resolved.cursor or (dump and dump.cursor),
      reload_seq = status and status.reload_seq,
      ok = status and status.ok,
      last_error = status and (status.last_error or status["error"]),
      health = health_of(inst, status, opts.dump_error),
    }
    outputs[#outputs + 1] = entry
  end

  return {
    installed = opts.installed ~= false,
    config_path = opts.config_path,
    dump_error = opts.dump_error,
    outputs = outputs,
    instances = opts.instances or {},
    updated_ms = opts.now,
  }
end

return M