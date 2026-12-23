-- DAW Copilot: apply DAW-independent actions from actions.json (next to this
-- script) to the current REAPER project. All actions are one undo step:
-- Ctrl+Z reverts everything the copilot did.
--
-- actions.json: { "schema": "dawcopilot/v0", "actions": [ {...}, ... ] }
-- Track references ("track") may be a 0-based index or a track name.
local script_dir = debug.getinfo(1, 'S').source:match('@?(.*[\\/])') or './'
package.path = script_dir .. '?.lua;' .. package.path
local json = require('dc_json')
local project = require('dc_project')

local function log(msg) reaper.ShowConsoleMsg('DAW Copilot: ' .. msg .. '\n') end

local text = json.read_file(script_dir .. 'actions.json')
if not text then
  log('actions.json not found in ' .. script_dir)
  return
end
local actions = json.decode(text).actions or {}
local results, ok_count = project.apply(actions)
for _, r in ipairs(results) do log(r) end
log(ok_count .. '/' .. #actions .. ' actions applied')
