-- DAW Copilot: export the current REAPER project to the DAW-independent
-- JSON format (schema "dawcopilot/v0"). Positions are in quarter notes (qn)
-- so the same data works for any DAW. Output: project_state.json next to
-- this script.

local script_dir = debug.getinfo(1, 'S').source:match('@?(.*[\\/])') or './'
package.path = script_dir .. '?.lua;' .. package.path
local json = require('dc_json')

local function db(lin)
  if lin <= 0 then return -150 end
  return 20 * math.log(lin, 10)
end

local function round(x, n)
  local m = 10 ^ (n or 4)
  return math.floor(x * m + 0.5) / m
end

-- note start_qn is relative to the clip start (same as DawCopilot_Apply)
local function export_take_notes(take, clip_start_qn)
  local notes = {}
  local _, note_count = reaper.MIDI_CountEvts(take)
  for i = 0, note_count - 1 do
    local _, _, muted, sppq, eppq, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
    local s = reaper.TimeMap2_timeToQN(0, reaper.MIDI_GetProjTimeFromPPQPos(take, sppq))
    local e = reaper.TimeMap2_timeToQN(0, reaper.MIDI_GetProjTimeFromPPQPos(take, eppq))
    notes[#notes + 1] = {
      pitch = pitch, velocity = vel, channel = chan, muted = muted,
      start_qn = round(s - clip_start_qn), length_qn = round(e - s),
    }
  end
  return notes
end

local function export_track(track, index)
  local _, name = reaper.GetTrackName(track)
  local t = {
    index = index,
    name = name,
    volume_db = round(db(reaper.GetMediaTrackInfo_Value(track, 'D_VOL')), 2),
    pan = round(reaper.GetMediaTrackInfo_Value(track, 'D_PAN'), 3),
    mute = reaper.GetMediaTrackInfo_Value(track, 'B_MUTE') == 1,
    solo = reaper.GetMediaTrackInfo_Value(track, 'I_SOLO') > 0,
    fx = {},
    clips = {},
  }
  for f = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, fxname = reaper.TrackFX_GetFXName(track, f, '')
    local params = {}
    for p = 0, math.min(reaper.TrackFX_GetNumParams(track, f), 64) - 1 do
      local _, pname = reaper.TrackFX_GetParamName(track, f, p, '')
      params[#params + 1] = { name = pname, value = round(reaper.TrackFX_GetParamNormalized(track, f, p)) }
    end
    t.fx[#t.fx + 1] = {
      name = fxname,
      enabled = reaper.TrackFX_GetEnabled(track, f),
      params = params,
    }
  end
  for i = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local pos = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
    local len = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
    local take = reaper.GetActiveTake(item)
    local start_qn = reaper.TimeMap2_timeToQN(0, pos)
    local clip = {
      start_qn = round(start_qn),
      length_qn = round(reaper.TimeMap2_timeToQN(0, pos + len) - start_qn),
      type = 'empty',
    }
    if take then
      local _, take_name = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
      clip.name = take_name
      if reaper.TakeIsMIDI(take) then
        clip.type = 'midi'
        clip.notes = export_take_notes(take, start_qn)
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

local function export_project()
  local num, den, bpm = reaper.TimeMap_GetTimeSigAtTime(0, 0)
  local _, proj_file = reaper.EnumProjects(-1, '')
  local state = {
    schema = 'dawcopilot/v0',
    source_daw = 'reaper',
    project_file = proj_file,
    tempo_bpm = round(bpm, 3),
    time_signature = { num, den },
    length_qn = round(reaper.TimeMap2_timeToQN(0, reaper.GetProjectLength(0))),
    tracks = {},
  }
  for i = 0, reaper.CountTracks(0) - 1 do
    state.tracks[#state.tracks + 1] = export_track(reaper.GetTrack(0, i), i)
  end
  return state
end

local out = script_dir .. 'project_state.json'
json.write_file(out, json.encode(export_project(), true))
reaper.ShowConsoleMsg('DAW Copilot: exported ' .. reaper.CountTracks(0) .. ' tracks to ' .. out .. '\n')
