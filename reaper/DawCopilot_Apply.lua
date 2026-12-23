-- DAW Copilot: apply DAW-independent actions from actions.json (next to this
-- script) to the current REAPER project. All actions are one undo step:
-- Ctrl+Z reverts everything the copilot did.
--
-- actions.json: { "schema": "dawcopilot/v0", "actions": [ {...}, ... ] }
-- Track references ("track") may be a 0-based index or a track name.

local script_dir = debug.getinfo(1, 'S').source:match('@?(.*[\\/])') or './'
package.path = script_dir .. '?.lua;' .. package.path
local json = require('dc_json')

local function log(msg) reaper.ShowConsoleMsg('DAW Copilot: ' .. msg .. '\n') end

local function find_track(ref)
  if type(ref) == 'number' then
    local t = reaper.GetTrack(0, ref)
    if not t then error('no track at index ' .. ref) end
    return t
  end
  for i = 0, reaper.CountTracks(0) - 1 do
    local t = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(t)
    if name == ref then return t end
  end
  error('no track named "' .. tostring(ref) .. '"')
end

local handlers = {}

function handlers.create_track(a)
  local idx = a.index or reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(idx, true)
  local t = reaper.GetTrack(0, idx)
  if a.name then reaper.GetSetMediaTrackInfo_String(t, 'P_NAME', a.name, true) end
  return 'track ' .. (a.name or idx) .. ' created'
end

function handlers.create_midi_clip(a)
  local track = find_track(a.track)
  local item = reaper.CreateNewMIDIItemInProj(track, a.start_qn, a.start_qn + a.length_qn, true)
  local take = reaper.GetActiveTake(item)
  if a.name then reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', a.name, true) end
  for _, n in ipairs(a.notes or {}) do
    -- note start is relative to clip start
    local s = reaper.MIDI_GetPPQPosFromProjQN(take, a.start_qn + n.start_qn)
    local e = reaper.MIDI_GetPPQPosFromProjQN(take, a.start_qn + n.start_qn + n.length_qn)
    reaper.MIDI_InsertNote(take, false, n.muted or false, s, e, n.channel or 0, n.pitch, n.velocity or 96, true)
  end
  reaper.MIDI_Sort(take)
  return 'midi clip with ' .. #(a.notes or {}) .. ' notes'
end

function handlers.set_volume(a)
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'D_VOL', 10 ^ (a.volume_db / 20))
  return 'volume ' .. a.volume_db .. ' dB'
end

function handlers.set_pan(a)
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'D_PAN', math.max(-1, math.min(1, a.pan)))
  return 'pan ' .. a.pan
end

function handlers.set_mute(a)
  reaper.SetMediaTrackInfo_Value(find_track(a.track), 'B_MUTE', a.mute and 1 or 0)
  return 'mute ' .. tostring(a.mute)
end

function handlers.set_tempo(a)
  reaper.SetCurrentBPM(0, a.bpm, true)
  return 'tempo ' .. a.bpm
end

function handlers.add_fx(a)
  local idx = reaper.TrackFX_AddByName(find_track(a.track), a.fx_name, false, -1)
  if idx < 0 then error('FX not found: ' .. a.fx_name) end
  return 'fx ' .. a.fx_name .. ' added'
end

local text = json.read_file(script_dir .. 'actions.json')
if not text then
  log('actions.json not found in ' .. script_dir)
  return
end
local doc = json.decode(text)

reaper.Undo_BeginBlock()
reaper.PreventUIRefresh(1)
local ok_count = 0
for i, a in ipairs(doc.actions or {}) do
  local h = handlers[a.type]
  if not h then
    log(string.format('#%d skipped: unknown action "%s"', i, tostring(a.type)))
  else
    local ok, res = pcall(h, a)
    if ok then ok_count = ok_count + 1; log(string.format('#%d %s', i, res))
    else log(string.format('#%d failed: %s', i, res)) end
  end
end
reaper.PreventUIRefresh(-1)
reaper.UpdateArrange()
reaper.Undo_EndBlock('DAW Copilot: ' .. ok_count .. ' actions', -1)
log(ok_count .. '/' .. #(doc.actions or {}) .. ' actions applied')
