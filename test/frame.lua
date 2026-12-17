-- renders wilco's screen in a few states, as draw-call logs for raster.py
-- usage: lua frame.lua <norns core dir> <project dir> <out dir>
local CORE, PROJ, OUT = arg[1], arg[2], arg[3]
math.pow = math.pow or function(a, b) return a ^ b end
local NOW = 100
_norns = { get_time = function() return math.floor(NOW), math.floor((NOW % 1) * 1e6) end }
audio = { level_monitor = function() end }
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'; tab = require 'lib/tabutil'; controlspec = require 'core/controlspec'
norns = { state = { data = '/tmp/x/' }, pmap = { data = {} } }
_menu = { binarystates = { triggered = {}, on = {} } }
params = require('core/paramset').new()
engine = setmetatable({}, { __index = function() return function() end end })
local log
screen = setmetatable({}, { __index = function(_, k) return function(...)
  if log then local t = { k }; for _, v in ipairs({ ... }) do t[#t + 1] = tostring(v) end; log:write(table.concat(t, '\t'), '\n') end end end })
local polls = {}
poll = { set = function(name, cb) local p = { cb = cb, start = function() end, stop = function() end }; polls[name] = p; return p end }
local clocks = {}
clock = { run = function(f) clocks[#clocks + 1] = f; return 1 end, cancel = function() end, sleep = coroutine.yield }
function include(p) return dofile(PROJ .. '/' .. p .. '.lua') end
math.randomseed(7)
dofile(PROJ .. '/wilco.lua')
init()
local co = coroutine.wrap(clocks[1])
local wilco = dofile(PROJ .. '/lib/wilco_engine.lua')
-- run n frames with the carrier wobbling around tune (FM by your playing)
local t = 0
local function run(n, lock, crackle, level)
  local f0 = wilco.tune_hz(params:get('wilco_tune'), params:get('wilco_range'))
  for i = 1, n do
    t = t + 1
    polls.wilco_carrier.cb(f0 * (1 + 0.25 * math.sin(t * 0.7)))
    polls.wilco_lock.cb(lock + 0.1 * math.sin(t * 0.7))
    polls.wilco_crackle.cb(crackle)
    polls.wilco_level.cb(level)
    NOW = NOW + 1 / 30
    co()
  end
end
local function shot(name) log = io.open(OUT .. '/' .. name .. '.txt', 'w'); redraw(); log:close(); log = nil end
run(60, 0.1, 0, 0.25); shot('locked')
params:set('wilco_tune', 0.62); run(60, 0.85, 0.5, 0.3); shot('edge')
params:set('wilco_tune', 0.9); run(60, 2.2, 0, 0.4); shot('nolock')
enc(1, 1); run(5, 2.2, 0, 0.4); shot('tuning')
params:set('wilco_range', 2); params:set('wilco_tune', 0.75); key(2, 1); key(2, 1); run(60, 0.3, 0.1, 0.2); shot('extended')
params:set('wilco_bypass', 1); run(40, 0, 0, 0); shot('bypass')
