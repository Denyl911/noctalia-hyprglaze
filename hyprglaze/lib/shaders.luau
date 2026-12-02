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

M.dirname = dirname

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
function M.remember(dir)
  if type(dir) ~= "string" or dir == "" then return end
  local list = M.load_history()
  for _, item in ipairs(list) do
    if item == dir then return end
  end
  list[#list + 1] = dir
  while #list > MAX_HISTORY do table.remove(list, 1) end
  local path = history_path()
  if not path then return end
  local parent = string.match(path, "^(.*)/[^/]+$")
  if parent then noctalia.mkdirAll(parent) end
  noctalia.writeFile(path, noctalia.json.encode(list))
end

function M.scan(extra_dirs, cb)
  local expand = function(path)
    if noctalia.expandPath then return noctalia.expandPath(path) end
    return path
  end

  local dirs = M.parse_dirs(noctalia.getConfig("shader_dirs"), expand)
  for _, dir in ipairs(extra_dirs or {}) do
    if type(dir) == "string" and dir ~= "" then dirs[#dirs + 1] = dir end
  end
  for _, dir in ipairs(M.load_history()) do
    dirs[#dirs + 1] = dir
  end

  local found, seen = {}, {}
  local function add(entries)
    for _, item in ipairs(entries) do
      if not seen[item.file] then
        seen[item.file] = true
        found[#found + 1] = item
      end
    end
  end

  local seen_dirs = {}
  for _, dir in ipairs(dirs) do
    local names = noctalia.listDir(dir)
    if names and not seen_dirs[dir] then
      seen_dirs[dir] = true
      M.remember(dir)
      add(M.from_listing(dir, names))
      -- One level of subdirectories: shader libraries are either flat or one
      -- level deep (kde-shader-wallpaper keeps Shaders/ flat).
      for _, name in ipairs(names) do
        if string.sub(name, 1, 1) ~= "." then
          local info = noctalia.fileInfo(dir .. "/" .. name)
          if info and info.isDir then
            add(M.from_listing(dir .. "/" .. name, noctalia.listDir(dir .. "/" .. name)))
          end
        end
      end
    end
  end

  table.sort(found, function(a, b) return string.lower(a.name) < string.lower(b.name) end)
  cb(found)
end

M.dirname = dirname

return M