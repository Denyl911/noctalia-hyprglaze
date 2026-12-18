--!nonstrict
-- Shader discovery for the Shadertoy tab: the `shader_dirs` setting plus the
-- directory of the shader the output currently runs, so the default is "show
-- the siblings of what I picked" with zero configuration.

local M = {}

function M.is_frag(name)
  return type(name) == "string" and #name > 5 and string.sub(name, -5) == ".frag"
end

function M.display(name)
  return (string.gsub(name, "%.frag$", ""))
end

-- One directory listing -> shader entries. Pure.
function M.from_listing(dir, names)
  local list = {}
  for _, name in ipairs(names or {}) do
    if M.is_frag(name) and string.sub(name, 1, 1) ~= "." then
      local path = dir .. "/" .. name
      list[#list + 1] = { name = M.display(name), file = path }
    end
  end
  return list
end

function M.parse_dirs(value, expand)
  local dirs = {}
  local function push(piece)
    if type(piece) == "string" and piece ~= "" then
      dirs[#dirs + 1] = expand(piece)
    end
  end
  if type(value) == "string" then
    for piece in string.gmatch(value, "[^:]+") do push(piece) end
  elseif type(value) == "table" then
    for _, piece in ipairs(value) do push(piece) end
  end
  return dirs
end

local function dirname(path)
  return string.match(path, "^(.*)/[^/]+$")
end

local MAX_HISTORY = 8

local function history_path()
  local dir = noctalia.pluginDataDir()
  if not dir then return nil end
  return dir .. "/shader_dirs.json"
end

function M.load_history()
  local path = history_path()
  if not path then return {} end
  local raw = noctalia.readFile(path)
  if type(raw) ~= "string" or raw == "" then return {} end
  local ok, list = pcall(function() return noctalia.json.decode(raw) end)
  if not ok or type(list) ~= "table" then return {} end
  local out = {}
  for _, item in ipairs(list) do
    if type(item) == "string" and item ~= "" and #out < MAX_HISTORY then out[#out + 1] = item end
  end
  return out
end

--- Libraries come and go as the current shader changes; remembering every
--- directory that ever produced shaders keeps the other library visible.
--- Only absolute dirs are remembered: a relative one (from a relative
--- resolved shader path) would be re-scanned relative to whatever CWD the
--- shell happens to run in and would evict real dirs from the history.
--- `known` (optional) is a set from one load_history() call, so a scan does
--- not re-read the history file once per directory.
function M.remember(dir, known)
  if type(dir) ~= "string" or dir:sub(1, 1) ~= "/" then return end
  if known and known[dir] then return end
  local list = M.load_history()
  for _, item in ipairs(list) do
    if item == dir then
      if known then known[dir] = true end
      return
    end
  end
  list[#list + 1] = dir
  while #list > MAX_HISTORY do table.remove(list, 1) end
  if known then known[dir] = true end
  local path = history_path()
  if not path then return end
  local parent = string.match(path, "^(.*)/[^/]+$")
  if parent then noctalia.mkdirAll(parent) end
  noctalia.writeFile(path, noctalia.json.encode(list))
end

-- Bound the scan: a shader_dirs entry pointing at a huge tree (home dir,
-- network mount) must not stat thousands of entries on open.
local MAX_FOUND = 512

-- Host callbacks run under a CPU budget, and one synchronous scan of a few
-- hundred entries (a fileInfo per entry) blows it: the callback dies
-- mid-scan and the caller never hears back. So the scan is a resumable
-- job: M.scan sets it up, M.pump_scan does a bounded slice of host calls
-- per call (the panel's update tick drives it), and cb fires on completion.
local UNITS_PER_PUMP = 24
local active_scan = nil
local scan_scheduled = false
local schedule_next_scan

local function scan_add(job, entries)
  for _, item in ipairs(entries) do
    if #job.found >= MAX_FOUND then return end
    if not job.seen[item.file] then
      job.seen[item.file] = true
      job.found[#job.found + 1] = item
    end
  end
end

--- Advance the active scan by one slice. Returns true while work remains.
function M.pump_scan()
  local job = active_scan
  if not job then return false end
  local units = 0
  while true do
    if job.dir_i > #job.dirs or #job.found >= MAX_FOUND then
      active_scan = nil
      table.sort(job.found, function(a, b) return string.lower(a.name) < string.lower(b.name) end)
      noctalia.log("hyprglaze: shader scan done, " .. #job.found .. " found in " .. #job.dirs .. " dirs")
      job.cb(job.found)
      return false
    end
    local dir = job.dirs[job.dir_i]
    if job.stage == "top" then
      local names = noctalia.listDir(dir)
      units = units + 1
      if not names then
        noctalia.log("hyprglaze: shader scan listDir nil for " .. tostring(dir))
      end
      if names then
        job.names = names
        job.sub_i = 1
        job.stage = "subs"
        M.remember(dir, job.known_dirs)
        scan_add(job, M.from_listing(dir, names))
      else
        job.dir_i = job.dir_i + 1
      end
    elseif job.sub_i > #job.names then
      job.dir_i = job.dir_i + 1
      job.stage = "top"
      job.names = nil
    else
      -- One level of subdirectories: shader libraries are either flat or
      -- one level deep (kde-shader-wallpaper keeps Shaders/ flat).
      local name = job.names[job.sub_i]
      job.sub_i = job.sub_i + 1
      -- .frag entries are files just listed; statting each is the expensive
      -- part. (A directory literally named *.frag is missed.)
      if string.sub(name, 1, 1) ~= "." and not M.is_frag(name) then
        local info = noctalia.fileInfo(dir .. "/" .. name)
        units = units + 1
        if info and info.isDir then
          local sub = noctalia.listDir(dir .. "/" .. name)
          units = units + 1
          if sub then scan_add(job, M.from_listing(dir .. "/" .. name, sub)) end
        end
      end
    end
    if units >= UNITS_PER_PUMP then
      schedule_next_scan()
      return true
    end
  end
end

-- Self-drive the job with a sleep chain (the same trick previews use):
-- panel update ticks are not reliable in this host, and a fresh callback
-- per slice also keeps each slice inside its own CPU budget. At most one
-- sleep is ever pending; a new M.scan reuses it.
schedule_next_scan = function()
  if scan_scheduled then return end
  if noctalia.commandExists("sleep") then
    scan_scheduled = true
    noctalia.runAsync({ "sleep", "0.05" }, function()
      scan_scheduled = false
      M.pump_scan()
    end)
  else
    M.pump_scan()
  end
end

function M.scan(extra_dirs, cb)
  local expand = function(path)
    if noctalia.expandPath then return noctalia.expandPath(path) end
    return path
  end

  local history = M.load_history()
  local known_dirs = {}
  for _, dir in ipairs(history) do known_dirs[dir] = true end

  local dirs, seen_dirs = {}, {}
  local function push(dir)
    if type(dir) == "string" and dir ~= "" and not seen_dirs[dir] then
      seen_dirs[dir] = true
      dirs[#dirs + 1] = dir
    end
  end
  for _, dir in ipairs(M.parse_dirs(noctalia.getConfig("shader_dirs"), expand)) do push(dir) end
  for _, dir in ipairs(extra_dirs or {}) do push(dir) end
  for _, dir in ipairs(history) do push(dir) end

  active_scan = {
    dirs = dirs, dir_i = 1, stage = "top", sub_i = 1,
    found = {}, seen = {}, known_dirs = known_dirs, cb = cb,
  }
  schedule_next_scan()
end

M.dirname = dirname

return M