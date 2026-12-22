-- wilco.lua against the real norns paramset/controlspec (no norns needed).
-- usage: lua harness.lua <norns core dir> <project dir> [fresh data dir]
local CORE, PROJ = arg[1], arg[2]
math.pow = math.pow or function(a, b) return a ^ b end
math.log10 = math.log10 or function(x) return math.log(x, 10) end
_norns = { get_time = function() return 1, 0 end }
audio = { level_monitor = function(l) MON = l end }
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'
tab = require 'lib/tabutil'
controlspec = require 'core/controlspec'
_menu = { binarystates = { triggered = {}, on = {} }, rebuild_params = function() end }
-- a fresh data dir per run (arg[3], from run_tests.sh), so no old session file leaks in
local DATA = arg[3] or (os.tmpname() .. '.d/')
os.execute('rm -rf "' .. DATA .. '" && mkdir -p "' .. DATA .. '"')
norns = { state = { data = DATA, mix = { monitor = -6 } }, pmap = { data = {} } }
local ParamSet = require 'core/paramset'
params = ParamSet.new()
local sent = {}
engine = setmetatable({}, { __index = function(_, k) return function(...) sent[k] = { ... } end end })
-- crow: input 1 in stream mode feeds the T input
local crow_mode
crow = { input = { { mode = function(m) crow_mode = m end } } }
local nprim = 0
screen = setmetatable({
  level = function(l) assert(math.type(l) == 'integer' and l >= 0 and l <= 15, 'bad level ' .. tostring(l)) end,
}, { __index = function(_, k) return function(...) nprim = nprim + 1
  for _, v in ipairs({ ... }) do if type(v) == 'number' then assert(v == v, 'NaN to screen.' .. k) end end end end })
local polls = {}
poll = { set = function(name, cb) local p = { cb = cb, start = function() end, stop = function() end }; polls[name] = p; return p end }
local clocks = {}
clock = { run = function(f) clocks[#clocks + 1] = f; return #clocks end, cancel = function() end, sleep = function() end }
function include(p) return dofile(PROJ .. '/' .. p .. '.lua') end
-- pretend the fx mod is enabled so the FX SENDS params get created
package.loaded['core/mods'] = { is_loaded = function(n) return n == 'fx' end }

local ENGINE = { 'tune', 'shift', 'drive', 'wet', 'dry', 'range', 'filter', 't_src', 't_depth', 't_rate',
  'static', 'leak', 'spread', 'volume', 'stereo', 'bypass', 'send_a', 'send_b' }

dofile(PROJ .. '/wilco.lua')
params = ParamSet.new() -- a fresh param set per script load, like norns
init(); assert(MON == 0, 'monitor not muted')
for _, n in ipairs(ENGINE) do assert(sent[n], 'engine.' .. n .. ' not banged') end
assert(sent.cv == nil and crow_mode == nil, 'crow touched with T source off')
assert(sent.range[1] == 1 and sent.stereo[1] == 2 and sent.volume[1] == 0, 'engine gets raw param values')
assert(params:string('wilco_wet') == '+0.0 dB' and params:string('wilco_dry') == 'off', 'wet/dry taper display')
print('OK bang', params:string('wilco_tune'), params:string('wilco_shift'), params:string('wilco_wet'))

local t = 0
local function frames(n, lock)
  for i = 1, n do
    t = t + 1
    polls.wilco_carrier.cb(2800 * (1 + 0.3 * math.sin(t * 0.2)))
    polls.wilco_lock.cb(lock or math.sin(t * 0.02) * 1.5)
    polls.wilco_crackle.cb((t % 40) / 40)
    polls.wilco_level.cb(math.abs(math.sin(t * 0.1)) * 0.4)
    redraw()
  end
end
frames(50)
-- E1 is TUNE, in fine steps
local before = params:get('wilco_tune')
enc(1, 1); assert(math.abs(params:get('wilco_tune') - before - 0.001) < 1e-9, 'E1 should move TUNE by one fine step')
for d = 1, 1200 do enc(1, 1); redraw() end; assert(params:get('wilco_tune') == 1)
for d = 1, 1200 do enc(1, -1) end; assert(params:get('wilco_tune') == 0)
-- every page, both directions
for p = 1, 3 do
  for d = 1, 120 do enc(2, 1); enc(3, 1); frames(1) end
  for d = 1, 240 do enc(2, -1); enc(3, -1); frames(1) end
  key(2, 1); key(2, 0)
end
params:set('wilco_range', 2); frames(20, 2.5)
assert(params:string('wilco_tune') == '40 Hz', 'tune at 0 in range 2: ' .. params:string('wilco_tune'))
params:set('wilco_range', 1)
key(3, 1); assert(params:get('wilco_bypass') == 1 and sent.bypass[1] == 1); frames(10); key(3, 1)
assert(params:get('wilco_bypass') == 0)
-- T from crow
params:set('wilco_t_src', 4)
assert(crow_mode == 'stream' and crow.input[1].stream, 'crow input 1 not streaming')
crow.input[1].stream(2.5); assert(math.abs(sent.cv[1] - 0.5) < 1e-9, 'crow volts not scaled to cv')
crow.input[1].stream(9); assert(sent.cv[1] == 1, 'cv not clamped')
params:set('wilco_t_src', 2); assert(crow_mode == 'none', 'crow not released')
print('OK crow T input')
params:set('wilco_send_a', 0.5); assert(sent.send_a[1] == 0.5)
for _, id in ipairs { 'wilco_tune', 'wilco_shift', 'wilco_drive', 'wilco_wet', 'wilco_dry', 'wilco_range', 'wilco_filter',
  'wilco_t_src', 'wilco_t_depth', 'wilco_t_rate', 'wilco_static', 'wilco_leak', 'wilco_spread', 'wilco_volume', 'wilco_stereo' } do
  print(id, params:string(id))
end
cleanup()
print('OK prims', nprim)

clock.sleep = coroutine.yield
params = ParamSet.new()
init(); assert(MON == 0, 'monitor not muted')
local co = coroutine.wrap(clocks[#clocks])
for i = 1, 600 do
  polls.wilco_carrier.cb(i < 200 and 2800 or (i < 400 and 30 or 25000)) -- in range, off each end
  polls.wilco_lock.cb(i < 300 and 0.2 or 1.7)
  polls.wilco_crackle.cb(i % 50 == 0 and 1 or 0)
  polls.wilco_level.cb(0.2)
  if i == 300 then key(3, 1) end
  if i == 400 then key(3, 1); key(2, 1) end
  co()
end
print('OK clock frames, monitor muted while running', MON)
params:set('wilco_tune', 0.7); params:set('wilco_stereo', 3); params:set('wilco_bypass', 1); params:set('wilco_t_src', 4)
cleanup()
assert(MON and MON > 0, 'monitor not restored'); print('OK monitor restored', MON)
assert(crow_mode == 'none', 'crow not released on cleanup')

-- session: a fresh script instance restores the settings, with bypass forced off
assert(util.file_exists(DATA .. 'session.pset'), 'session not written')
params = ParamSet.new(); sent = {}; crow_mode = nil
dofile(PROJ .. '/wilco.lua')
init()
assert(math.abs(params:get('wilco_tune') - 0.7) < 0.001, 'tune not restored: ' .. params:get('wilco_tune'))
assert(params:get('wilco_stereo') == 3, 'field not restored')
assert(params:get('wilco_bypass') == 0 and sent.bypass[1] == 0, 'bypass should start off')
assert(sent.stereo[1] == 3 and crow_mode == 'stream', 'restored values should reach the engine and crow')
print('OK session restored', params:string('wilco_tune'), params:string('wilco_stereo'))
cleanup()
-- norns' own params are in the same paramset: the session neither saves nor restores them, not even
-- from a session file written before lib/session.lua, which has them
do
  local function launch(rev)
    params = ParamSet.new()
    params:add_control('rev_return_level', 'rev', controlspec.new(-math.huge, 18, 'db', 0, 0, 'dB'))
    params:add_number('system_number', 'system', 0, 10, 0)
    params:set('rev_return_level', rev); params:set('system_number', 3)
    dofile(PROJ .. '/wilco.lua')
    init()
  end
  local FILE = DATA .. 'session.pset'
  launch(-6)
  params:set('wilco_volume', -3)
  local vol = params:get('wilco_volume')
  cleanup()
  local text = io.open(FILE):read('a')
  assert(text:find('"wilco_volume"', 1, true), 'the script\'s own params should be saved')
  assert(not text:find('rev_return_level', 1, true) and not text:find('system_number', 1, true), 'system params saved')
  local fd = io.open(FILE, 'a'); fd:write('"rev_return_level": -6\n"system_number": 9\n"gone": 1\n'); fd:close()
  launch(-20)
  assert(math.abs(params:get('rev_return_level') + 20) < 0.01, 'the session moved the reverb: ' .. params:get('rev_return_level'))
  assert(params:get('system_number') == 3, 'the session moved a system param')
  assert(math.abs(params:get('wilco_volume') - vol) < 0.01, 'volume not restored')
  cleanup()
  print('OK session leaves the system params alone')
end
print('OK harness')
