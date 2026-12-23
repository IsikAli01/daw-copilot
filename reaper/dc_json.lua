-- Minimal JSON encode/decode for DAW Copilot ReaScripts (Lua 5.4, no deps).
local M = {}
M.RAW = {}

-- Embed an already encoded JSON string as is (keeps tool inputs byte-exact).
function M.raw(s) return setmetatable({ s }, M.RAW) end

local function esc(s)
  return s:gsub('[%c"\\]', function(c)
    local map = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
    return map[c] or string.format('\\u%04x', c:byte())
  end)
end

local function is_array(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= 'number' or k < 1 or math.floor(k) ~= k then return false end
    n = n + 1
  end
  for i = 1, n do if t[i] == nil then return false end end
  return true
end

local function encode(v, indent, depth)
  local t = type(v)
  if v == nil or v == M.null then return 'null'
  elseif t == 'boolean' then return tostring(v)
  elseif t == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return 'null' end
    if math.type(v) == 'integer' or (v == math.floor(v) and math.abs(v) < 1e15) then
      return string.format('%d', v)
    end
    for prec = 10, 17 do -- shortest form that round-trips exactly
      local s = string.format('%.' .. prec .. 'g', v)
      if tonumber(s) == v then return s end
    end
  elseif t == 'string' then return '"' .. esc(v) .. '"'
  elseif getmetatable(v) == M.RAW then return v[1]
  elseif t == 'table' then
    local nl, pad, pad2 = '', '', ''
    if indent then
      nl = '\n'; pad = string.rep(indent, depth + 1); pad2 = string.rep(indent, depth)
    end
    local parts = {}
    if next(v) == nil then return is_array(v) and '[]' or '{}' end
    if is_array(v) then
      for i = 1, #v do parts[#parts + 1] = pad .. encode(v[i], indent, depth + 1) end
      return '[' .. nl .. table.concat(parts, ',' .. nl) .. nl .. pad2 .. ']'
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local val = v[k]; if val == nil then val = v[tonumber(k)] end
      parts[#parts + 1] = pad .. '"' .. esc(k) .. '":' .. (indent and ' ' or '') .. encode(val, indent, depth + 1)
    end
    return '{' .. nl .. table.concat(parts, ',' .. nl) .. nl .. pad2 .. '}'
  end
  error('cannot encode ' .. t)
end

M.null = setmetatable({}, { __tostring = function() return 'null' end })

function M.encode(v, pretty) return encode(v, pretty and '  ' or nil, 0) end

function M.decode(s)
  local pos = 1
  local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
  local function err(msg) error(string.format('JSON error at %d: %s', pos, msg)) end
  local value
  local function str()
    pos = pos + 1
    local out = {}
    while true do
      local c = s:sub(pos, pos)
      if c == '' then err('unterminated string') end
      if c == '"' then pos = pos + 1; break end
      if c == '\\' then
        local n = s:sub(pos + 1, pos + 1)
        local map = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
        if map[n] then out[#out + 1] = map[n]; pos = pos + 2
        elseif n == 'u' then
          local cp = tonumber(s:sub(pos + 2, pos + 5), 16) or err('bad \\u escape')
          pos = pos + 6
          if cp >= 0xD800 and cp <= 0xDBFF then -- surrogate pair
            local lo = tonumber(s:match('^\\u(%x%x%x%x)', pos) or '', 16)
            if lo and lo >= 0xDC00 and lo <= 0xDFFF then
              cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00); pos = pos + 6
            else cp = 0xFFFD end
          elseif cp >= 0xDC00 and cp <= 0xDFFF then cp = 0xFFFD end
          out[#out + 1] = utf8.char(cp)
        else err('bad escape') end
      else out[#out + 1] = c; pos = pos + 1 end
    end
    return table.concat(out)
  end
  value = function()
    ws()
    local c = s:sub(pos, pos)
    if c == '{' then
      pos = pos + 1; local obj = {}; ws()
      if s:sub(pos, pos) == '}' then pos = pos + 1; return obj end
      while true do
        ws(); if s:sub(pos, pos) ~= '"' then err('expected key') end
        local k = str(); ws()
        if s:sub(pos, pos) ~= ':' then err('expected :') end
        pos = pos + 1; obj[k] = value(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == '}' then return obj elseif d ~= ',' then err('expected , or }') end
      end
    elseif c == '[' then
      pos = pos + 1; local arr = {}; ws()
      if s:sub(pos, pos) == ']' then pos = pos + 1; return arr end
      while true do
        arr[#arr + 1] = value(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == ']' then return arr elseif d ~= ',' then err('expected , or ]') end
      end
    elseif c == '"' then return str()
    elseif s:sub(pos, pos + 3) == 'true' then pos = pos + 4; return true
    elseif s:sub(pos, pos + 4) == 'false' then pos = pos + 5; return false
    elseif s:sub(pos, pos + 3) == 'null' then pos = pos + 4; return nil
    else
      local num = s:match('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
      if not num or num == '' then err('unexpected character') end
      pos = pos + #num
      return math.tointeger(tonumber(num)) or tonumber(num)
    end
  end
  local result = value(); ws()
  if pos <= #s then err('trailing data') end
  return result
end

function M.read_file(path)
  local f = io.open(path, 'rb'); if not f then return nil end
  local s = f:read('a'); f:close(); return s
end

function M.write_file(path, s)
  local f = assert(io.open(path, 'wb')); f:write(s); f:close()
end

return M
