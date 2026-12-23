-- DAW Copilot: export the current REAPER project to the DAW-independent
-- JSON format (schema "dawcopilot/v0"). Positions are in quarter notes (qn)
-- so the same data works for any DAW. Output: project_state.json next to
-- this script.
local script_dir = debug.getinfo(1, 'S').source:match('@?(.*[\\/])') or './'
package.path = script_dir .. '?.lua;' .. package.path
local json = require('dc_json')
local project = require('dc_project')

local out = script_dir .. 'project_state.json'
json.write_file(out, json.encode(project.export_project(), true))
reaper.ShowConsoleMsg('DAW Copilot: exported ' .. reaper.CountTracks(0) .. ' tracks to ' .. out .. '\n')
