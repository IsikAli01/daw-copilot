-- DAW Copilot: Claude API client for ReaScript (no dependencies).
-- Uses the curl that ships with Windows 10+ and macOS. curl runs in the
-- background and streams into a file that poll() reads, so REAPER never blocks.
local json = require('dc_json')
local M = {}

M.MODEL = 'claude-haiku-5-5' -- 'claude-opus-5-6' answers better, at about 40x the price
M.EFFORT = 'medium' -- low = fastest answers; high = deeper thinking
M.MAX_TOKENS = 16000
M.URL = 'https://api.anthropic.com/v1/messages'
local MAX_SECONDS = 300

local is_windows = package.config:sub(1, 1) == '\\'
local sep = is_windows and '\\' or '/'
-- Outside the script folder on purpose: the key must never end up in git.
local dir = reaper.GetResourcePath() .. sep .. 'DawCopilot'
local AUTH = dir .. sep .. 'auth.conf'
local FILES = { 'request.json', 'curl.conf', 'response.txt', 'status.txt', 'error.txt', 'done.txt' }

local function path(name) return dir .. sep .. name end

------------------------------------------------------------------- API key

function M.has_key()
  local s = json.read_file(AUTH)
  return s ~= nil and s:find('x%-api%-key: %S+') ~= nil
end

function M.set_key(key)
  key = key:gsub('%s', '')
  if not key:match('^sk%-ant%-[%w_%-]+$') then return false end
  reaper.RecursiveCreateDirectory(dir, 0)
  json.write_file(AUTH, 'header = "x-api-key: ' .. key .. '"\n')
  if not is_windows then os.execute("chmod 600 '" .. AUTH:gsub("'", "'\\''") .. "'") end
  return true
end

function M.auth_path() return AUTH end

------------------------------------------------------------------- transport

local function launch(id)
  local curl = ('curl%s -q -K auth.conf -K %scurl.conf > %sstatus.txt 2> %serror.txt')
    :format(is_windows and '.exe' or '', id, id, id)
  if is_windows then
    -- cmd.exe handles the cd, so user names with non-ASCII letters are fine
    reaper.ExecProcess('cmd.exe /C "cd /d "' .. dir .. '" && ' .. curl .. ' & echo done> ' .. id .. 'done.txt"', -2)
  else
    os.execute("cd '" .. dir:gsub("'", "'\\''") .. "' && (" .. curl .. '; echo done > ' .. id .. 'done.txt) &')
  end
end

-- Remove a request's files. Safe to call while curl is still writing them.
local function cleanup(id)
  for _, f in ipairs(FILES) do os.remove(path(id .. f)) end
end

-- Remove files left over from earlier sessions.
function M.cleanup_old()
  local old, i = {}, 0
  while true do
    local f = reaper.EnumerateFiles(dir, i)
    if not f then break end
    local id = f:match('^(req%d+_)')
    if id then old[id] = true end
    i = i + 1
  end
  for id in pairs(old) do cleanup(id) end
end

-- Every request has its own files, so a cancelled one cannot disturb the next.
function M.start(body)
  reaper.RecursiveCreateDirectory(dir, 0)
  local id = string.format('req%d_', math.floor(reaper.time_precise() * 1000))
  json.write_file(path(id .. 'request.json'), json.encode(body))
  json.write_file(path(id .. 'curl.conf'), table.concat({
    'url = "' .. M.URL .. '"',
    'header = "content-type: application/json"',
    'header = "anthropic-version: 2026-10-21"',
    'data-binary = "@' .. id .. 'request.json"',
    'output = "' .. id .. 'response.txt"',
    'write-out = "%{http_code}"',
    'max-time = ' .. MAX_SECONDS,
    'connect-timeout = 15',
    'no-buffer', 'silent', 'show-error', '',
  }, '\n'))
  launch(id)
  return { id = id, offset = 0, buffer = '', blocks = {}, text = '', started = reaper.time_precise(), usage = {} }
end

local function handle_event(req, ev)
  local t = ev.type
  if t == 'message_start' then
    for k, v in pairs(ev.message.usage or {}) do req.usage[k] = v end
  elseif t == 'content_block_start' then
    local b = ev.content_block
    if b.type == 'tool_use' then b.partial = '' end
    req.blocks[ev.index + 1] = b
    if b.type == 'text' and req.text ~= '' then req.text = req.text .. '\n\n' end
  elseif t == 'content_block_delta' then
    local b, d = req.blocks[ev.index + 1], ev.delta
    if d.type == 'text_delta' then b.text = b.text .. d.text; req.text = req.text .. d.text
    elseif d.type == 'thinking_delta' then b.thinking = (b.thinking or '') .. (d.thinking or '')
    elseif d.type == 'signature_delta' then b.signature = (b.signature or '') .. d.signature
    elseif d.type == 'input_json_delta' then b.partial = b.partial .. d.partial_json end
  elseif t == 'content_block_stop' then
    local b = req.blocks[ev.index + 1]
    if b.type == 'tool_use' then
      local raw = b.partial ~= '' and b.partial or '{}'
      b.partial = nil
      b.parsed = json.decode(raw)
      b.input = json.raw(raw) -- sent back byte for byte
    end
  elseif t == 'message_delta' then
    req.stop_reason = ev.delta.stop_reason
    for k, v in pairs(ev.usage or {}) do req.usage[k] = v end
  elseif t == 'message_stop' then req.complete = true
  elseif t == 'error' then req.error = { kind = ev.error.type, message = ev.error.message } end
end

local function read_new(req)
  local f = io.open(path(req.id .. 'response.txt'), 'rb')
  if not f then return end
  f:seek('set', req.offset)
  local chunk = f:read('a')
  f:close()
  if not chunk or chunk == '' then return end
  req.offset = req.offset + #chunk
  req.buffer = req.buffer .. chunk
  while true do
    local line, rest = req.buffer:match('^([^\n]*)\n(.*)$')
    if not line then break end
    req.buffer = rest
    local data = line:match('^data: ?(.-)\r?$')
    if data and data ~= '' then
      local ok, err = pcall(function() handle_event(req, json.decode(data)) end)
      if not ok then req.error = { kind = 'bad_response', message = tostring(err) } end
    end
  end
end

local function failure(req)
  local code = tonumber((json.read_file(path(req.id .. 'status.txt')) or ''):match('%d+')) or 0
  local body = json.read_file(path(req.id .. 'response.txt')) or ''
  local ok, doc = pcall(json.decode, body)
  if ok and type(doc) == 'table' and type(doc.error) == 'table' then
    return { kind = doc.error.type, message = doc.error.message, status = code }
  end
  local detail = (json.read_file(path(req.id .. 'error.txt')) or ''):gsub('%s+$', '')
  return { kind = 'connection', status = code, message = detail ~= '' and detail or ('HTTP ' .. code) }
end

-- Call every frame. Returns 'running', 'done' or 'error' (see req.error).
function M.poll(req)
  if req.finished then return req.finished end
  -- check the marker first, so nothing written before it can be missed
  local ended = json.read_file(path(req.id .. 'done.txt')) ~= nil
  read_new(req)
  if req.error then req.finished = 'error'
  elseif req.complete then req.finished = 'done'
  elseif ended or reaper.time_precise() - req.started > MAX_SECONDS + 10 then
    req.error = failure(req)
    req.finished = 'error'
  elseif not req.launched then -- the shell creates status.txt as soon as it starts
    req.launched = json.read_file(path(req.id .. 'status.txt')) ~= nil
    if not req.launched and reaper.time_precise() - req.started > 15 then
      req.error = { kind = 'connection', message = 'curl başlatılamadı (' .. reaper.GetOS() .. ', ' .. dir .. ')' }
      req.finished = 'error'
    end
  end
  if req.finished then cleanup(req.id) end
  return req.finished or 'running'
end

-- The assistant message to append to the history (blocks are kept unchanged).
function M.assistant_message(req)
  local content = {}
  for _, b in ipairs(req.blocks) do
    if not (b.type == 'text' and b.text == '') then -- the API rejects empty text
      local copy = {}
      for k, v in pairs(b) do if k ~= 'parsed' then copy[k] = v end end
      content[#content + 1] = copy
    end
  end
  return { role = 'assistant', content = content }
end

return M
