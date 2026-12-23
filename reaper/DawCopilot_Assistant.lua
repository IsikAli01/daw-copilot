-- DAW Copilot: AI assistant panel inside REAPER. Follows the open project
-- live and answers questions about it. Run it from the action list.
local script_dir = debug.getinfo(1, 'S').source:match('@?(.*[\\/])') or './'
package.path = script_dir .. '?.lua;' .. package.path
local claude = require('dc_claude')
local chat = require('dc_chat')
local project = require('dc_project')

local EXT = 'DawCopilot'
local COLORS = {
  bg = { 0.13, 0.13, 0.14 }, bar = { 0.18, 0.18, 0.20 }, input = { 0.09, 0.09, 0.10 },
  text = { 0.90, 0.90, 0.90 }, dim = { 0.58, 0.58, 0.62 }, user = { 0.45, 0.78, 1.0 },
  live = { 0.35, 0.85, 0.45 }, button = { 0.27, 0.27, 0.31 }, hover = { 0.36, 0.36, 0.42 },
}
local EXAMPLES = {
  'Örnek sorular:',
  '- Seçili track\'ten neden ses gelmiyor?',
  '- Bu projede sidechain\'i nasıl kurarım?',
  '- Az önce ne yaptım, nasıl geri alırım?',
  '- Master neden kırmızıya giriyor?',
}

local input, cursor = {}, 0 -- input is a list of UTF-8 characters
local scroll, stick = 0, true
local scale, line_h -- set by setup_fonts
local mouse_was_down = false

local function color(c) gfx.set(c[1], c[2], c[3], 1) end
local function px(n) return math.floor(n * scale + 0.5) end

local function setup_fonts()
  local s = math.max(1, gfx.ext_retina or 1)
  if s == scale then return end
  scale = s
  gfx.setfont(1, 'Arial', px(16))
  gfx.setfont(2, 'Arial', px(13))
  gfx.setfont(1)
  line_h = gfx.texth + px(4)
end

---------------------------------------------------------------- text layout

local function wrap(text, width)
  local lines = {}
  for para in (text .. '\n'):gmatch('(.-)\r?\n') do
    local line = ''
    for word, space in para:gmatch('([^ ]*)( *)') do
      if word ~= '' or space ~= '' then
        if line ~= '' and gfx.measurestr(line .. word) > width then
          lines[#lines + 1] = line
          line = ''
        end
        -- a single word wider than the panel: break it by characters
        while gfx.measurestr(word) > width and utf8.len(word) and utf8.len(word) > 1 do
          local n = utf8.len(word)
          while n > 1 and gfx.measurestr(word:sub(1, utf8.offset(word, n + 1) - 1)) > width do n = n - 1 end
          local cut = utf8.offset(word, n + 1)
          lines[#lines + 1] = word:sub(1, cut - 1)
          word = word:sub(cut)
        end
        line = line .. word .. space
      end
    end
    lines[#lines + 1] = line
  end
  return lines
end

local function entry_lines(e, width)
  if e.cache_text ~= e.text or e.cache_width ~= width then
    e.lines, e.cache_text, e.cache_width = wrap(e.text, width), e.text, width
  end
  return e.lines
end

------------------------------------------------------------------- widgets

local clicked = false
local function button(label, x, y, h)
  gfx.setfont(2)
  local w = gfx.measurestr(label) + px(14)
  x = x - w
  local over = gfx.mouse_x >= x and gfx.mouse_x < x + w and gfx.mouse_y >= y and gfx.mouse_y < y + h
  color(over and COLORS.hover or COLORS.button)
  gfx.rect(x, y, w, h, 1)
  color(COLORS.text)
  gfx.x, gfx.y = x + px(7), y + (h - gfx.texth) / 2
  gfx.drawstr(label)
  gfx.setfont(1)
  return over and clicked, x - px(6)
end

local function ask_for_key()
  local ok, key = reaper.GetUserInputs('DAW Copilot', 1, '*Claude API anahtarı (sk-ant-...):,extrawidth=260', '')
  if not ok then return false end
  if claude.set_key(key) then chat.need_key = false; return true end
  if key == '' then
    reaper.ShowMessageBox('Kutu boş kaldı. Önce kutuya tıkla, sonra anahtarı yapıştır.', 'DAW Copilot', 0)
    return false
  end
  reaper.ShowMessageBox('Bu bir Claude API anahtarına benzemiyor. Anahtar "sk-ant-" ile başlar.\n\n'
    .. 'platform.claude.com > API keys bölümünden oluşturabilirsin.', 'DAW Copilot', 0)
  return false
end

local function submit()
  local text = table.concat(input):match('^ *(.-) *$')
  if text == '' or chat.busy then return end
  if (chat.need_key or not claude.has_key()) and not ask_for_key() then return end
  input, cursor, stick = {}, 0, true
  chat.ask(text)
end

local function insert(text)
  for _, c in utf8.codes(text) do
    if c >= 32 then
      cursor = cursor + 1
      table.insert(input, cursor, utf8.char(c))
    elseif c == 10 then
      cursor = cursor + 1
      table.insert(input, cursor, ' ')
    end
  end
end

local KEY = { left = 0x6C656674, right = 0x72676874, home = 0x686F6D65, last = 0x656E64, del = 0x64656C,
  up = 0x7570, down = 0x646F776E, pgup = 0x70677570, pgdn = 0x7067646E }

local function on_key(ch, uni)
  if ch == 13 then submit()
  elseif ch == 8 then if cursor > 0 then table.remove(input, cursor); cursor = cursor - 1 end
  elseif ch == 27 then if chat.busy then chat.cancel() else input, cursor = {}, 0 end
  elseif ch == 22 then
    if reaper.CF_GetClipboard then
      local text = reaper.CF_GetClipboard('')
      if utf8.len(text) then insert(text) end
    else
      local ok, text = reaper.GetUserInputs('DAW Copilot', 1, 'Yapıştır:,extrawidth=360,separator=\n', '')
      if ok and utf8.len(text) then insert(text) end
    end
  elseif ch == KEY.left then cursor = math.max(0, cursor - 1)
  elseif ch == KEY.right then cursor = math.min(#input, cursor + 1)
  elseif ch == KEY.home then cursor = 0
  elseif ch == KEY.last then cursor = #input
  elseif ch == KEY.del then if cursor < #input then table.remove(input, cursor + 1) end
  elseif ch == KEY.up then scroll, stick = scroll - line_h * 2, false
  elseif ch == KEY.down then scroll = scroll + line_h * 2
  elseif ch == KEY.pgup then scroll, stick = scroll - gfx.h * 0.7, false
  elseif ch == KEY.pgdn then scroll = scroll + gfx.h * 0.7
  else
    -- 'u' in the top byte marks a Unicode character
    if (not uni or uni == 0) and ch >> 24 == 0x75 then uni = ch & 0xFFFFFF end
    if (not uni or uni == 0) and ch >= 32 and ch < 256 and ch ~= 127 then uni = ch end
    if uni and uni >= 32 and uni ~= 127 and uni <= 0x10FFFF then insert(utf8.char(uni)) end
  end
end

-------------------------------------------------------------------- drawing

local function draw_header(w)
  local h = px(52)
  color(COLORS.bar)
  gfx.rect(0, 0, w, h, 1)
  local pad, bh = px(8), px(22)
  local right = w - pad
  local hit
  hit, right = button('Dock', right, px(5), bh)
  if hit then gfx.dock(gfx.dock(-1) & 1 == 0 and 1 or 0) end
  hit, right = button('Anahtar', right, px(5), bh)
  if hit then ask_for_key() end
  if chat.busy then
    hit, right = button('Durdur', right, px(5), bh)
    if hit then chat.cancel() end
  else
    hit, right = button('Yeni sohbet', right, px(5), bh)
    if hit then chat.reset(); scroll, stick = 0, true end
  end
  gfx.setfont(2)
  color(COLORS.live)
  gfx.circle(pad + px(4), px(16), px(3), 1, 1)
  gfx.x, gfx.y = pad + px(13), px(16) - gfx.texth / 2
  gfx.drawstr('Canlı', 0, right, h)
  local sel = reaper.GetSelectedTrack2(0, 0, true)
  local info = project.project_name() .. '  |  ' .. reaper.CountTracks(0) .. ' track'
  if sel then
    local _, name = reaper.GetTrackName(sel)
    info = info .. '  |  Seçili: ' .. name
  end
  if chat.last_change() then info = info .. '  |  Son: ' .. chat.last_change() end
  color(COLORS.dim)
  gfx.x, gfx.y = pad, px(32)
  gfx.drawstr(info, 0, w - pad, h)
  gfx.setfont(1)
  return h
end

local function draw_input(w, h)
  local pad = px(8)
  local before = table.concat(input, '', 1, cursor)
  local lines = wrap(table.concat(input), w - pad * 4)
  local shown = math.min(#lines, 5)
  local box = shown * line_h + pad * 2
  local top = h - box
  color(COLORS.bar)
  gfx.rect(0, top - pad, w, box + pad, 1)
  color(COLORS.input)
  gfx.rect(pad, top, w - pad * 2, box - pad, 1)
  local x, y = pad * 2, top + (box - pad - shown * line_h) / 2
  if #input == 0 then
    color(COLORS.dim)
    gfx.x, gfx.y = x, y
    gfx.drawstr(chat.busy and (chat.status or 'Düşünüyor...') or 'Projen veya Reaper hakkında sor, Enter ile gönder')
  end
  -- cursor line: walk the wrapped lines until the text before it is used up
  local left, cl, cx = #before, 1, 0
  for i, l in ipairs(lines) do
    cl = i
    if left <= #l then cx = gfx.measurestr(l:sub(1, left)); break end
    left = left - #l
    cx = gfx.measurestr(l)
  end
  local first = math.max(1, math.min(cl, #lines - shown + 1))
  color(COLORS.text)
  for i = first, first + shown - 1 do
    gfx.x, gfx.y = x, y + (i - first) * line_h
    gfx.drawstr(lines[i])
  end
  if gfx.getchar(65536) & 2 ~= 0 and reaper.time_precise() % 1 < 0.6 then
    gfx.rect(x + cx, y + (cl - first) * line_h, math.max(1, px(1)), gfx.texth, 1)
  end
  return top - pad
end

local function draw_log(top, bottom, w)
  local pad = px(10)
  local width, view = w - pad * 2, bottom - top
  local rows = {}
  local function push(text, c) rows[#rows + 1] = { text, c } end
  if #chat.log == 0 then
    chat.intro = chat.intro or {}
    for i, t in ipairs(EXAMPLES) do
      chat.intro[i] = chat.intro[i] or { text = t }
      for _, l in ipairs(entry_lines(chat.intro[i], width)) do push(l, COLORS.dim) end
    end
  end
  for _, e in ipairs(chat.log) do
    local c = e.role == 'user' and COLORS.user or e.role == 'note' and COLORS.dim or COLORS.text
    if e.text == '' then push(chat.status or 'Düşünüyor...', COLORS.dim)
    else for _, l in ipairs(entry_lines(e, width)) do push(l, c) end end
    push('', c)
  end
  local total = #rows * line_h + pad * 2
  local max_scroll = math.max(0, total - view)
  if gfx.mouse_wheel ~= 0 then
    scroll = scroll - gfx.mouse_wheel / 120 * line_h * 3
    stick, gfx.mouse_wheel = false, 0
  end
  if stick then scroll = max_scroll end
  scroll = math.max(0, math.min(scroll, max_scroll))
  if scroll >= max_scroll then stick = true end
  for i, r in ipairs(rows) do
    local y = top + pad + (i - 1) * line_h - scroll
    if y > top - line_h and y < bottom then
      color(r[2])
      gfx.x, gfx.y = pad, y
      gfx.drawstr(r[1])
    end
  end
end

----------------------------------------------------------------------- loop

local function frame()
  chat.watch()
  chat.update()
  if chat.unanswered then
    if #input == 0 then insert(chat.unanswered) end
    chat.unanswered = nil
  end
  for _ = 1, 64 do -- handle fast typing
    local ch, uni = gfx.getchar()
    if ch == -1 then return false end
    if ch == 0 then break end
    on_key(ch, uni)
  end
  local down = gfx.mouse_cap & 1 == 1
  clicked = down and not mouse_was_down
  mouse_was_down = down
  setup_fonts()
  color(COLORS.bg)
  gfx.rect(0, 0, gfx.w, gfx.h, 1)
  local bottom = gfx.h
  -- the log is drawn first, then the bars over its clipped edges
  local lines_top = px(52)
  local input_h = math.min(5, #wrap(table.concat(input), gfx.w - px(8) * 4)) * line_h + px(8) * 3
  draw_log(lines_top, bottom - input_h, gfx.w)
  draw_input(gfx.w, gfx.h)
  draw_header(gfx.w)
  gfx.update()
  return true
end

local function loop()
  if frame() then reaper.defer(loop) end
end

reaper.atexit(function()
  local dock, x, y, w, h = gfx.dock(-1, 0, 0, 0, 0)
  reaper.SetExtState(EXT, 'window', string.format('%d %d %d %d %d', dock, x, y, w, h), true)
  gfx.quit()
end)

local saved = {}
for n in reaper.GetExtState(EXT, 'window'):gmatch('%-?%d+') do saved[#saved + 1] = tonumber(n) end
gfx.ext_retina = 1
gfx.init('DAW Copilot', saved[4] or 460, saved[5] or 640, saved[1] or 0, saved[2] or 120, saved[3] or 120)
claude.cleanup_old()
loop()
