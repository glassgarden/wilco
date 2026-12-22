-- lib/mod.lua (the fx mod effect) against the real norns paramset and the fx mod's lib/fx.lua.
-- usage: lua mod_harness.lua <norns core dir> <project dir> <fx mod checkout> [preview out dir]
local CORE, PROJ, FX, OUT = arg[1], arg[2], arg[3], arg[4]
math.pow = math.pow or function(a, b) return a ^ b end
NOW = 100
_norns = { get_time = function() return math.floor(NOW), math.floor((NOW % 1) * 1e6) end }
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'
tab = require 'lib/tabutil'
controlspec = require 'core/controlspec'
_menu = { binarystates = { triggered = {}, on = {} }, rebuild_params = function() end }
norns = { state = { data = '/tmp/' }, pmap = { data = {} } }
local ParamSet = require 'core/paramset'

-- dust/code layout: <code>/wilco (this project) and <code>/fx
local CODE = os.tmpname() .. '.code/'
os.execute('mkdir -p "' .. CODE .. '" && ln -s "' .. PROJ .. '" "' .. CODE .. 'wilco" && ln -s "' .. FX .. '" "' .. CODE .. 'fx"')
_path = { code = CODE }
package.path = CODE .. '?.lua;' .. package.path

local osc_out = {}
osc = { send = function(to, path, args) osc_out[#osc_out + 1] = { path, args[1], args[2] } end }
-- the script's own osc handler, which the page must chain and give back
local script_osc = {}
local function script_event(path) script_osc[#script_osc + 1] = path end
local hooks = {}
local enabled = { fx = true }
local menu, exited, redraws = nil, 0, 0
package.loaded['core/mods'] = {
  this_name = 'wilco',
  is_enabled = function(n) return enabled[n] == true end,
  hook = { register = function(which, name, fn) hooks[which .. ':' .. name] = fn end },
  menu = {
    register = function(name, m) assert(name == 'wilco'); menu = m end,
    redraw = function() redraws = redraws + 1; menu.redraw() end,
    exit = function() exited = exited + 1 end,
  },
}

-- screen: valid levels, no NaNs; logs the draw calls for raster.py when a preview is wanted
local log, texts = nil, {}
screen = setmetatable({
  text_extents = function(t) return #tostring(t) * 4, 6 end,
}, { __index = function(_, k) return function(...)
  local a = { ... }
  if k == 'level' then assert(math.type(a[1]) == 'integer' and a[1] >= 0 and a[1] <= 15, 'bad level ' .. tostring(a[1])) end
  for _, v in ipairs(a) do if type(v) == 'number' then assert(v == v, 'NaN to screen.' .. k) end end
  if k:find('^text') then texts[#texts + 1] = a[1] end
  if log then local t = { k }; for _, v in ipairs(a) do t[#t + 1] = tostring(v) end; log:write(table.concat(t, '\t'), '\n') end
end end })
local function draw(name)
  texts = {}
  if OUT and name then log = io.open(OUT .. '/' .. name .. '.txt', 'w') end
  menu.redraw()
  if log then log:close(); log = nil end
  return table.concat(texts, ' | ')
end

local function load_mod()
  for k in pairs(package.loaded) do if k:find('^wilco/') then package.loaded[k] = nil end end
  hooks = {}
  return require 'wilco/lib/mod'
end

-- fx mod not enabled: the mod loads, registers nothing
enabled.fx = false
load_mod()
assert(next(hooks) == nil, 'hooks registered without the fx mod')
assert(menu, 'menu page not registered without the fx mod')
assert(draw('menu_nofx'):find('enable fx'), 'menu should say fx is off')
menu.enc(3, 1); menu.key(3, 1); menu.key(2, 1); assert(exited == 1, 'K2 should exit')
print('OK quiet without the fx mod enabled; menu says why')

enabled.fx = true
load_mod()
params = ParamSet.new() -- no script running yet
assert(draw('menu_noscript'):find('no script'), 'menu should ask for a script')
menu.enc(2, 1); menu.enc(3, 1); menu.key(3, 1)
local post = hooks['script_post_init:fx wilco post init']
assert(post, 'post init hook missing')
assert('fx wilco post init' > '_fx mod post init', 'must run after the fx mod builds its groups')

local KEYS = { 'tune', 'shift', 'drive', 'wet', 'dry', 'range', 'filter', 't_src', 't_depth', 't_rate',
  'static', 'leak', 'spread', 'volume', 'stereo', 'drywet' }
-- two script loads in a row, each with a fresh param set (as norns does)
for run = 1, 2 do
  params = ParamSet.new()
  osc_out = {}
  post()
  local slot, last_slot_msg
  local set = {}
  for i, m in ipairs(osc_out) do
    if m[1] == '/fx_wilco/slot' then slot = i; last_slot_msg = m[2]
    else assert(m[1] == '/fx_wilco/set', 'bad path ' .. m[1]); set[m[2]] = m[3] end
  end
  assert(last_slot_msg == 'none', 'slot not reset to none')
  assert(slot == #osc_out, 'slot must be sent after the values')
  for _, k in ipairs(KEYS) do assert(set[k] ~= nil, k .. ' not sent on load') end
  assert(set.tune == 0.5 and set.volume == 0 and set.stereo == 2 and set.range == 1, 'raw defaults wrong')
  local g = params:lookup_param('fx_wilco')
  local gi = params.lookup['fx_wilco']
  assert(gi + g.n == params.count, 'group count ' .. g.n .. ' vs ' .. (params.count - gi) .. ' params')
  print('OK run ' .. run .. ': ' .. g.n .. ' params, defaults sent, slot none')
end
assert(#params:lookup_param('fx_wilco_t_src').options == 3, 'no crow source in the effect')

osc_out = {}
params:set('fx_wilco_slot', 4)
params:set('fx_wilco_volume', -6)
params:set('fx_wilco_range', 2)
params:set('fx_wilco_t_src', 3)
local got = {}
for _, m in ipairs(osc_out) do got[m[2]] = m[3] end
assert(osc_out[1][2] == 'insert', 'slot insert not sent')
assert(got.volume == -6 and got.range == 2 and got.t_src == 3, 'raw values not sent as they are')
for _, id in ipairs { 'fx_wilco_tune', 'fx_wilco_shift', 'fx_wilco_drive', 'fx_wilco_wet', 'fx_wilco_dry',
  'fx_wilco_t_depth', 'fx_wilco_t_rate', 'fx_wilco_static', 'fx_wilco_leak', 'fx_wilco_spread', 'fx_wilco_volume' } do
  for d = 1, 300 do params:delta(id, 1) end
  for d = 1, 600 do params:delta(id, -1) end
  assert(type(params:string(id)) == 'string')
end
params:set('fx_wilco_tune', 0)
assert(params:string('fx_wilco_tune') == '40 Hz', 'tune formatter ignores the range: ' .. params:string('fx_wilco_tune'))
params:set('fx_wilco_tune', 0.5)
print('OK actions', params:string('fx_wilco_volume'), params:string('fx_wilco_tune'), params:string('fx_wilco_range'))

-- the SYSTEM > MODS page edits the same params
params:set('fx_wilco_slot', 1); params:set('fx_wilco_range', 1)
osc_out = {}
local shown = draw()
assert(shown:find('TUNE') and shown:find('none'), 'panel: ' .. shown)
menu.enc(2, -10) -- to SLOT
for i = 1, 3 do menu.enc(3, 1) end
assert(params:string('fx_wilco_slot') == 'insert', 'E3 on SLOT should reach insert')
assert(osc_out[#osc_out][2] == 'insert')
draw('menu_slot')
menu.enc(2, 1) -- TUNE
local before = params:get('fx_wilco_tune')
menu.enc(3, 5); assert(params:get('fx_wilco_tune') > before, 'E3 should raise tune')
menu.enc(2, 5) -- MIX
menu.enc(3, -10); assert(draw():find('MIX'))
draw('menu_mix')
menu.enc(2, 10); assert(draw():find('FILTER'), 'E2 should stop at the last control')
for i = 1, 9 do
  menu.enc(2, -10); menu.enc(2, i - 1)
  for d = 1, 200 do menu.enc(3, 1) end
  for d = 1, 400 do menu.enc(3, -1) end
end
params:set('fx_wilco_slot', 2)
menu.enc(2, -10); menu.enc(2, 6) -- MIX
assert(draw():find('insert only'), 'MIX outside insert should say so')
local f = params:get('fx_wilco_filter')
menu.key(3, 1); menu.key(3, 0)
assert(params:get('fx_wilco_filter') ~= f, 'K3 should flip the voice filter')
params:set('fx_wilco_slot', 4); params:set('fx_wilco_tune', 0.6); params:set('fx_wilco_shift', 0.45)
menu.enc(2, -10); menu.enc(2, 1)
draw('menu_tune')

-- live: opening the page turns telemetry on and chains osc.event; readings redraw the page
osc.event = script_event
osc_out = {}
menu.init()
assert(osc_out[1][1] == '/fx_wilco/set' and osc_out[1][2] == 'tele' and osc_out[1][3] == 1, 'telemetry not switched on')
assert(osc.event ~= script_event, 'osc.event not chained')
osc.event('/some/script/path', {}); assert(script_osc[1] == '/some/script/path', 'script osc not passed on')
params:set('fx_wilco_tune', 0.5); params:set('fx_wilco_shift', 0.5)
local r0 = redraws
math.randomseed(3)
for i = 1, 40 do
  NOW = NOW + 0.04
  osc.event('/fx_wilco/tele', { 2780 * (1 + 0.2 * math.sin(i * 0.7)), 0.15 + 0.1 * math.sin(i * 0.7), 0, 0.25 })
end
assert(redraws - r0 == 40, 'each reading should redraw')
assert(#script_osc == 1, 'telemetry leaked to the script')
local live = draw('menu_live')
assert(live:find('roger'), 'locked readings should say roger: ' .. live)
for i = 1, 40 do NOW = NOW + 0.04; osc.event('/fx_wilco/tele', { 9000, 2.4, 0.3, 0.3 }) end
assert(draw('menu_nolock'):find('ksshh'), 'out of lock should say so')
-- the still view: no readings for a while, then an input settles the page on what TUNE/SHIFT imply
NOW = NOW + 2
menu.enc(3, 1)
assert(draw():find('roger'), 'still view at tune = shift should be locked')
params:set('fx_wilco_slot', 1); menu.enc(2, 0)
assert(draw('menu_off'):find('off air'), 'slot none is off air')
osc_out = {}
menu.deinit()
assert(osc_out[1][2] == 'tele' and osc_out[1][3] == 0, 'telemetry not switched off')
assert(osc.event == script_event, 'osc.event not given back')
local n = redraws
osc.event('/fx_wilco/tele', { 1000, 0, 0, 0 }); assert(redraws == n, 'closed page redrew')
print('OK live page: telemetry on/off, osc.event chained and restored, still view')
-- something else hooks osc.event on top of the page's handler while it's open: another input chains
-- again without a loop, and after the page closes the script still gets its messages, once each
do
  local got = 0
  osc.event = function() got = got + 1 end
  menu.init()
  local ours = osc.event
  local hook = function(...) ours(...) end
  osc.event = hook
  menu.enc(2, 0)
  osc.event('/some/script/path', {}); assert(got == 1, 'hooked on top: script osc came ' .. got .. ' times')
  menu.deinit()
  assert(osc.event == hook, 'deinit should leave the hook on top')
  osc.event('/some/script/path', {}); assert(got == 2, 'after close the script lost its osc')
  -- closed while hooked, with no input in between; then opened and closed again
  osc.event = function() got = got + 1 end
  menu.init(); ours = osc.event; osc.event = hook; menu.deinit()
  osc.event('/some/script/path', {}); assert(got == 3, 'closed under a hook: the script lost its osc')
  menu.init(); osc.event('/some/script/path', {}); assert(got == 4, 'opened again: ' .. got)
  menu.deinit(); osc.event('/some/script/path', {}); assert(got == 5 and osc.event == hook, 'closed again: ' .. got)
  print('OK a hook on top of the page: the script keeps its osc')
end
print('OK mods menu: ' .. redraws .. ' redraws, ' .. draw())
os.execute('rm -rf "' .. CODE .. '"')
print('OK mod harness')
