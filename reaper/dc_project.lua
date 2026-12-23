-- DAW Copilot: everything that reads from or writes to the REAPER project.
-- Shared by the Export/Apply scripts and the assistant panel.
local M = {}
M.SCHEMA = 'dawcopilot/v0'

local MAX_TRACKS, MAX_MARKERS, MAX_NOTES, MAX_PARAMS, MAX_ITEMS = 200, 60, 500, 64, 20

local function db(lin)
  if lin <= 0 then return -150 end
  return 20 * math.log(lin, 10)
end

local function round(x, n)
  local m = 10 ^ (n or 4)
  return math.floor(x * m + 0.5) / m
end

local function bar_pos(t) return reaper.format_timestr_pos(t, '', 2) end
local function qn(t) return reaper.TimeMap2_timeToQN(0, t) end

---------------------------------------------------------------- full export

-- note start_qn is relative to the clip start (same as in apply)
local function export_take_notes(take, clip_start_qn, max)
  local notes = {}
  local _, note_count = reaper.MIDI_CountEvts(take)
  for i = 0, math.min(note_count, max or note_count) - 1 do
    local _, _, muted, sppq, eppq, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
    local s = qn(reaper.MIDI_GetProjTimeFromPPQPos(take, sppq))
    local e = qn(reaper.MIDI_GetProjTimeFromPPQPos(take, eppq))
    notes[#notes + 1] = {
      pitch = pitch, velocity = vel, channel = chan, muted = muted,
      start_qn = round(s - clip_start_qn), length_qn = round(e - s),
    }
  end
  return notes, note_count
end

local function fx_params(track, f, max)
  local params = {}
  for p = 0, math.min(reaper.TrackFX_GetNumParams(track, f), max) - 1 do
    local _, pname = reaper.TrackFX_GetParamName(track, f, p, '')
    local _, shown = reaper.TrackFX_GetFormattedParamValue(track, f, p, '')
    params[#params + 1] = {
      name = pname, display = shown,
      value = round(reaper.TrackFX_GetParamNormalized(track, f, p)),
    }
  end
  return params
end

-- opts.max_notes / opts.max_params limit the size (nil = no note limit)
function M.export_track(track, index, opts)
  opts = opts or {}
  local _, name = reaper.GetTrackName(track)
  local t = {
    index = index, name = name,
    volume_db = round(db(reaper.GetMediaTrackInfo_Value(track, 'D_VOL')), 2),
    pan = round(reaper.GetMediaTrackInfo_Value(track, 'D_PAN'), 3),
    mute = reaper.GetMediaTrackInfo_Value(track, 'B_MUTE') == 1,
    solo = reaper.GetMediaTrackInfo_Value(track, 'I_SOLO') > 0,
    fx = {}, clips = {},
  }
  for f = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, fxname = reaper.TrackFX_GetFXName(track, f, '')
    t.fx[#t.fx + 1] = {
      name = fxname,
      enabled = reaper.TrackFX_GetEnabled(track, f),
      params = fx_params(track, f, opts.max_params or MAX_PARAMS),
    }
  end
  for i = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local pos = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
    local len = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
    local take = reaper.GetActiveTake(item)
    local start_qn = qn(pos)
    local clip = {
      start_qn = round(start_qn), length_qn = round(qn(pos + len) - start_qn), type = 'empty',
    }
    if take then
      local _, take_name = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
      clip.name = take_name
      if reaper.TakeIsMIDI(take) then
        clip.type = 'midi'
        local total
        clip.notes, total = export_take_notes(take, start_qn, opts.max_notes)
        if total > #clip.notes then clip.notes_omitted = total - #clip.notes end
      else
        clip.type = 'audio'
        local src = reaper.GetMediaItemTake_Source(take)
        clip.source_file = src and reaper.GetMediaSourceFileName(src, '') or nil
      end
    end
    t.clips[#t.clips + 1] = clip
  end
  return t
end

function M.export_project()
  local num, den, bpm = reaper.TimeMap_GetTimeSigAtTime(0, 0)
  local _, proj_file = reaper.EnumProjects(-1, '')
  local state = {
    schema = M.SCHEMA, source_daw = 'reaper', project_file = proj_file,
    tempo_bpm = round(bpm, 3), time_signature = { num, den },
    length_qn = round(qn(reaper.GetProjectLength(0))), tracks = {},
  }
  for i = 0, reaper.CountTracks(0) - 1 do
    state.tracks[#state.tracks + 1] = M.export_track(reaper.GetTrack(0, i), i)
  end
  return state
end

------------------------------------------------- compact live view for the AI

local AUTOMATION = { [0] = 'trim/read', 'read', 'touch', 'write', 'latch', 'latch preview' }

local function track_number(track)
  return math.floor(reaper.GetMediaTrackInfo_Value(track, 'IP_TRACKNUMBER'))
end

local function peak_hold(track)
  local p = math.max(reaper.Track_GetPeakHoldDB(track, 0, false),
    reaper.Track_GetPeakHoldDB(track, 1, false)) * 100
  if p > -140 and p < 140 then return round(p, 1) end
end

local function fx_list(track)
  local list = {}
  for f = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, n = reaper.TrackFX_GetFXName(track, f, '')
    if not reaper.TrackFX_GetEnabled(track, f) then n = n .. ' [bypassed]' end
    if reaper.TrackFX_GetOffline(track, f) then n = n .. ' [offline]' end
    list[#list + 1] = n
  end
  if #list > 0 then return list end
end

-- Only non-default settings are included, so the text stays small.
local function live_track(track, index)
  local function v(k) return reaper.GetMediaTrackInfo_Value(track, k) end
  local _, name = reaper.GetTrackName(track)
  local t = {
    index = index, number = index + 1, name = name,
    volume_db = round(db(v('D_VOL')), 1), fx = fx_list(track), peak_hold_db = peak_hold(track),
  }
  if v('D_PAN') ~= 0 then t.pan = round(v('D_PAN'), 2) end
  if v('B_MUTE') == 1 then t.mute = true end
  if v('I_SOLO') > 0 then t.solo = true end
  if v('B_PHASE') == 1 then t.phase_inverted = true end
  if v('I_FXEN') == 0 then t.fx_chain_bypassed = true end
  if v('B_MAINSEND') == 0 then t.master_or_parent_send_off = true end
  if v('I_NCHAN') ~= 2 then t.channels = math.floor(v('I_NCHAN')) end
  if v('I_SELECTED') == 1 then t.selected = true end
  if v('I_RECARM') == 1 then
    t.record_armed = true
    t.input_monitoring = ({ [0] = 'off', 'on', 'auto' })[math.floor(v('I_RECMON'))]
    local input = math.floor(v('I_RECINPUT'))
    t.record_input = input < 0 and 'none' or (input & 4096 ~= 0 and 'MIDI' or 'audio')
  end
  if v('I_FOLDERDEPTH') == 1 then t.is_folder = true end
  local parent = reaper.GetParentTrack(track)
  if parent then t.parent_track_number = track_number(parent) end
  local auto = math.floor(reaper.GetTrackAutomationMode(track))
  if auto ~= 0 then t.automation_mode = AUTOMATION[auto] end
  local envs = {}
  for e = 0, reaper.CountTrackEnvelopes(track) - 1 do
    local _, en = reaper.GetEnvelopeName(reaper.GetTrackEnvelope(track, e))
    envs[#envs + 1] = en
  end
  if #envs > 0 then t.envelopes = envs end
  local sends = {}
  for s = 0, reaper.GetTrackNumSends(track, 0) - 1 do
    local function sv(k) return reaper.GetTrackSendInfo_Value(track, 0, s, k) end
    local dest = sv('P_DESTTRACK')
    sends[#sends + 1] = {
      to_track_number = type(dest) == 'userdata' and track_number(dest) or nil,
      volume_db = round(db(sv('D_VOL')), 1),
      mute = sv('B_MUTE') == 1 or nil,
      dest_channel = math.floor(sv('I_DSTCHAN')) & 1023 > 0
        and (math.floor(sv('I_DSTCHAN')) & 1023) + 1 or nil,
    }
  end
  if #sends > 0 then t.sends = sends end
  local midi, audio = 0, 0
  for i = 0, reaper.CountTrackMediaItems(track) - 1 do
    local take = reaper.GetActiveTake(reaper.GetTrackMediaItem(track, i))
    if take and reaper.TakeIsMIDI(take) then midi = midi + 1 else audio = audio + 1 end
  end
  if midi > 0 then t.midi_items = midi end
  if audio > 0 then t.audio_items = audio end
  return t
end

local function selected_items()
  local list, total = {}, reaper.CountSelectedMediaItems(0)
  for i = 0, math.min(total, MAX_ITEMS) - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local function v(k) return reaper.GetMediaItemInfo_Value(item, k) end
    local take = reaper.GetActiveTake(item)
    local it = {
      track_number = track_number(reaper.GetMediaItem_Track(item)),
      start = bar_pos(v('D_POSITION')), length_sec = round(v('D_LENGTH'), 3),
      volume_db = round(db(v('D_VOL')), 1), mute = v('B_MUTE') == 1 or nil,
      fade_in_sec = round(v('D_FADEINLEN'), 3), fade_out_sec = round(v('D_FADEOUTLEN'), 3),
    }
    if take then
      it.type = reaper.TakeIsMIDI(take) and 'midi' or 'audio'
      it.playrate = round(reaper.GetMediaItemTakeInfo_Value(take, 'D_PLAYRATE'), 4)
      local _, n = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
      it.name = n
    end
    list[#list + 1] = it
  end
  if total > 0 then return list, total end
end

local function last_touched_fx()
  if not reaper.GetTouchedOrFocusedFX then return end
  local ok, tr, item, _, fx, parm = reaper.GetTouchedOrFocusedFX(0)
  if not ok or item ~= -1 then return end
  local track = tr == -1 and reaper.GetMasterTrack(0) or reaper.GetTrack(0, tr)
  if not track then return end
  local _, fxname = reaper.TrackFX_GetFXName(track, fx, '')
  local _, pname = reaper.TrackFX_GetParamName(track, fx, parm, '')
  local _, shown = reaper.TrackFX_GetFormattedParamValue(track, fx, parm, '')
  return { track_number = tr + 1, fx = fxname, param = pname, display = shown }
end

function M.project_name()
  local _, file = reaper.EnumProjects(-1, '')
  file = (file or ''):match('[^\\/]+$') or ''
  return file ~= '' and file or '(unsaved project)'
end

function M.live_state()
  local num, den, bpm = reaper.TimeMap_GetTimeSigAtTime(0, reaper.GetCursorPositionEx(0))
  local play = reaper.GetPlayStateEx(0)
  local s = {
    reaper_version = reaper.GetAppVersion(),
    project = M.project_name(),
    tempo_bpm = round(bpm, 3), time_signature = num .. '/' .. den,
    project_length_sec = round(reaper.GetProjectLength(0), 2),
    transport = play & 4 ~= 0 and 'recording' or play & 2 ~= 0 and 'paused'
      or play & 1 ~= 0 and 'playing' or 'stopped',
    edit_cursor = bar_pos(reaper.GetCursorPositionEx(0)),
    repeat_on = reaper.GetSetRepeat(-1) == 1,
    last_touched_fx_param = last_touched_fx(),
    tracks = {},
  }
  local a, b = reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  if b > a then s.time_selection = { from = bar_pos(a), to = bar_pos(b) } end
  local dev = {}
  for key, attr in pairs({ mode = 'MODE', output = 'IDENT_OUT', sample_rate = 'SRATE', block_size = 'BSIZE' }) do
    local ok, d = reaper.GetAudioDeviceInfo(attr, '')
    if ok and d ~= '' then dev[key] = d end
  end
  s.audio_device = next(dev) and dev or 'not open'
  local markers, i = {}, 0
  while #markers < MAX_MARKERS do
    local r, isrgn, pos, rgnend, name, id = reaper.EnumProjectMarkers2(0, i)
    if r == 0 then break end
    markers[#markers + 1] = {
      type = isrgn and 'region' or 'marker', id = id, name = name,
      at = bar_pos(pos), to = isrgn and bar_pos(rgnend) or nil,
    }
    i = i + 1
  end
  if #markers > 0 then s.markers = markers end
  local master = reaper.GetMasterTrack(0)
  s.master = {
    volume_db = round(db(reaper.GetMediaTrackInfo_Value(master, 'D_VOL')), 1),
    mute = reaper.GetMediaTrackInfo_Value(master, 'B_MUTE') == 1 or nil,
    fx = fx_list(master), peak_hold_db = peak_hold(master),
  }
  s.selected_items, s.selected_item_count = selected_items()
  local n = reaper.CountTracks(0)
  for t = 0, math.min(n, MAX_TRACKS) - 1 do s.tracks[t + 1] = live_track(reaper.GetTrack(0, t), t) end
  if n > MAX_TRACKS then s.tracks_not_listed = n - MAX_TRACKS end
  return s
end

function M.track_details(index)
  if index == -1 then return M.export_track(reaper.GetMasterTrack(0), -1, { max_params = 200 }) end
  local track = reaper.GetTrack(0, index)
  if not track then error('no track at index ' .. tostring(index), 0) end
  return M.export_track(track, index, { max_notes = MAX_NOTES, max_params = 200 })
end

-- Search the action list of this REAPER install (names, ids, real shortcuts).
function M.search_actions(query)
  if not reaper.kbd_enumerateActions then error('this REAPER version cannot list actions', 0) end
  local words, found, total = {}, {}, 0
  for w in query:lower():gmatch('%S+') do words[#words + 1] = w end
  if #words == 0 then error('empty query', 0) end
  for _, sec in ipairs({ { 0, 'Main' }, { 32060, 'MIDI Editor' } }) do
    local section, i = reaper.SectionFromUniqueID(sec[1]), 0
    while section do
      local id, name = reaper.kbd_enumerateActions(section, i)
      if not id or id == 0 then break end
      local low, hit = name:lower(), true
      for _, w in ipairs(words) do if not low:find(w, 1, true) then hit = false; break end end
      if hit then
        total = total + 1
        if #found < 40 then
          local keys = {}
          for k = 0, reaper.CountActionShortcuts(section, id) - 1 do
            local _, d = reaper.GetActionShortcutDesc(section, id, k)
            keys[#keys + 1] = d
          end
          found[#found + 1] = { section = sec[2], id = id, name = name, shortcuts = #keys > 0 and keys or nil }
        end
      end
      i = i + 1
    end
  end
  return { total_matches = total, actions = found }
end

------------------------------------------------------------- applying actions

local function find_track(ref)
  if type(ref) == 'number' then
    local t = reaper.GetTrack(0, ref)
    if not t then error('no track at index ' .. ref, 0) end
    return t
  end
  for i = 0, reaper.CountTracks(0) - 1 do
    local t = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(t)
    if name == ref then return t end
  end
  error('no track named "' .. tostring(ref) .. '"', 0)
end

local function need(a, ...)
  for _, k in ipairs({ ... }) do
    if type(a[k]) ~= 'number' then error('"' .. k .. '" must be a number', 0) end
  end
end

local handlers = {}

function handlers.create_track(a)
  local idx = math.max(0, math.min(a.index or math.huge, reaper.CountTracks(0)))
  reaper.InsertTrackAtIndex(idx, true)
  local t = reaper.GetTrack(0, idx)
  if a.name then reaper.GetSetMediaTrackInfo_String(t, 'P_NAME', a.name, true) end
  return 'track ' .. (a.name or idx) .. ' created'
end

function handlers.create_midi_clip(a)
  need(a, 'start_qn', 'length_qn')
  for _, n in ipairs(a.notes or {}) do need(n, 'pitch', 'start_qn', 'length_qn') end
  local track = find_track(a.track)
  local item = reaper.CreateNewMIDIItemInProj(track, a.start_qn, a.start_qn + a.length_qn, true)
  local take = reaper.GetActiveTake(item)
  if a.name then reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', a.name, true) end
  for _, n in ipairs(a.notes or {}) do
    local s = reaper.MIDI_GetPPQPosFromProjQN(take, a.start_qn + n.start_qn)
    local e = reaper.MIDI_GetPPQPosFromProjQN(take, a.start_qn + n.start_qn + n.length_qn)
    reaper.MIDI_InsertNote(take, false, n.muted or false, s, e, n.channel or 0, n.pitch, n.velocity or 96, true)
  end
  reaper.MIDI_Sort(take)
  return 'midi clip with ' .. #(a.notes or {}) .. ' notes'
end

function handlers.set_volume(a)
  need(a, 'volume_db')
  if a.volume_db > 12 then error('volume_db above +12 is not allowed', 0) end
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'D_VOL', 10 ^ (a.volume_db / 20))
  return 'volume ' .. a.volume_db .. ' dB'
end

function handlers.set_pan(a)
  need(a, 'pan')
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'D_PAN', math.max(-1, math.min(1, a.pan)))
  return 'pan ' .. a.pan
end

function handlers.set_mute(a)
  if type(a.mute) ~= 'boolean' then error('"mute" must be true or false', 0) end
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'B_MUTE', a.mute and 1 or 0)
  return 'mute ' .. tostring(a.mute)
end

function handlers.set_tempo(a)
  need(a, 'bpm')
  reaper.SetCurrentBPM(0, a.bpm, true)
  return 'tempo ' .. a.bpm
end

function handlers.add_fx(a)
  if type(a.fx_name) ~= 'string' then error('"fx_name" must be text', 0) end
  local idx = reaper.TrackFX_AddByName(find_track(a.track), a.fx_name, false, -1)
  if idx < 0 then error('FX not found: ' .. a.fx_name, 0) end
  return 'fx ' .. a.fx_name .. ' added'
end

-- Applies all actions as one undo step. Returns a list of text results and
-- the number that succeeded.
function M.apply(actions)
  local results, ok_count = {}, 0
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  for i, a in ipairs(actions) do
    local h = type(a) == 'table' and handlers[a.type]
    local ok, res
    if h then ok, res = pcall(h, a)
    else ok, res = false, 'unknown action "' .. tostring(type(a) == 'table' and a.type or a) .. '"' end
    if ok then ok_count = ok_count + 1 end
    results[i] = string.format('#%d %s%s', i, ok and '' or 'failed: ', res)
  end
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('DAW Copilot: ' .. ok_count .. ' actions', -1)
  return results, ok_count
end

return M
