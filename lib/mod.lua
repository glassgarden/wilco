-- wilco as an effect for the norns fx mod (vehka/fx, sixolet/fx or the sonocircuit fork):
-- puts the radio link on any script's output (insert) or on its send a / send b.
-- Enable both "fx" and "wilco" in SYSTEM > MODS, then restart. The SuperCollider side is
-- lib/FxWilco.sc. The effect's params appear in every script, in the "fx wilco" group, and on
-- the SYSTEM > MODS > WILCO page (lib/mod_menu.lua).

local mods = require 'core/mods'

local NAME = mods.this_name -- the folder name, normally "wilco"
local SUBPATH = '/fx_wilco' -- must match FxWilco.subPath

-- without the fx framework there's nothing to plug into: stay quiet rather than fail the mod load.
-- The SYSTEM > MODS page (lib/mod_menu.lua) is registered either way, so it can say why.
local unavailable
if not util.file_exists(_path.code .. 'fx/lib/fx.lua') then
  unavailable = { 'needs the fx mod:', 'install it in dust/code/fx' }
elseif not mods.is_enabled('fx') then
  unavailable = { 'needs the fx mod:', 'enable fx, then restart' }
end
local page = require(NAME .. '/lib/mod_menu')(unavailable)
mods.menu.register(NAME, page)
if unavailable then
  print(NAME .. ': ' .. table.concat(unavailable, ' ') .. '; the wilco effect is off')
  return {}
end

local Fx = require 'fx/lib/fx'
local Wilco = require(NAME .. '/lib/wilco_engine')
local specs, fmt = Wilco.specs, Wilco.fmt

-- The T input's crow source needs the script's crow, so the effect offers the others only
-- (same order, so the values match the engine's).
local T_SRC = { 'off', 'lfo', 'envelope' }

-- the effect's params: id = the engine control (values go to SC unconverted)
local DECL = {
  { id = 'tune', name = 'tune', spec = specs.tune, formatter = fmt.tune('fx_wilco_range') },
  { id = 'shift', name = 'shift', spec = specs.shift, formatter = fmt.shift },
  { id = 'drive', name = 'drive', spec = specs.drive, formatter = fmt.pct },
  { id = 'wet', name = 'wet', spec = specs.wet, formatter = fmt.level },
  { id = 'dry', name = 'dry', spec = specs.dry, formatter = fmt.level },
  { id = 'range', name = 'range (R)', type = 'option', options = Wilco.range_options, default = 1 },
  { id = 'filter', name = 'voice filter (F)', type = 'option', options = Wilco.filter_options, default = 1 },
  { id = 't_src', name = 'T source', type = 'option', options = T_SRC, default = 1 },
  { id = 't_depth', name = 'T depth', spec = specs.t_depth, formatter = fmt.depth },
  { id = 't_rate', name = 'T lfo rate', spec = specs.t_rate, formatter = fmt.rate },
  { id = 'static', name = 'static', spec = specs.static, formatter = fmt.pct },
  { id = 'leak', name = 'carrier leak', spec = specs.leak, formatter = fmt.pct },
  { id = 'spread', name = 'spread', spec = specs.spread, formatter = fmt.pct },
  { id = 'volume', name = 'volume', spec = specs.volume, formatter = fmt.volume },
  { id = 'stereo', name = 'field', type = 'option', options = Wilco.stereo_options, default = 2 },
}

-- vehka/fx (the rack) has a declarative API: it makes the group, slot, dry/wet ("fx_wilco_mix")
-- and bypass itself, adds the params after the script's init, restores them and places the unit.
-- SC side: the native unit \wilco (FxWilco.rackField). Param IDs are fx_wilco_<id>.
if Fx.register then
  local unit = Fx.register { name = 'wilco', title = 'fx wilco', params = DECL }
  -- the mods page's live readings: tele is a control of the unit's synth, not a param
  local core = require 'fx/lib/core'
  page.telemetry = function(on) core.set('wilco', 'tele', on and 1 or 0) end
  print(NAME .. ': registered with the fx rack')
  return unit
end

-- sixolet/fx and the sonocircuit fork (v1): our own params, added after the script's init
local FxWilco = Fx:new { subpath = SUBPATH }

local function send(key, val)
  osc.send({ 'localhost', 57120 }, SUBPATH .. '/set', { key, val })
end

page.telemetry = function(on) send('tele', on and 1 or 0) end

-- every param here except the slot's own pair, so they can be banged after the script's init
local ids = {}

-- param IDs are stable (PSET/PMAP): keep them. 17 params in the group.
function FxWilco:add_params()
  ids = {}
  params:add_group('fx_wilco', 'fx wilco', 2 + #DECL)
  -- slot ("fx_wilco_slot") and its dry/wet ("fx_wilco_slot_drywet", shown for insert only)
  self:add_slot('fx_wilco_slot', 'slot')
  for _, p in ipairs(DECL) do
    local id = 'fx_wilco_' .. p.id
    if p.type == 'option' then
      params:add_option(id, p.name, p.options, p.default)
    else
      params:add_control(id, p.name, p.spec, p.formatter)
    end
    params:set_action(id, function(v) send(p.id, v) end)
    table.insert(ids, id)
  end
end

-- After the script's init (its PSET loading and bang are done), so our values are sent here.
-- The name sorts after the fx mod's own "_fx mod post init", which builds the groups and adds the
-- "fx" separator. The slot is banged too: a new script starts at "none", which also clears a slot
-- left over from the previous script (its synth went with the old fx groups).
mods.hook.register('script_post_init', 'fx wilco post init', function()
  FxWilco:add_params()
  for _, id in ipairs(ids) do params:lookup_param(id):bang() end
  params:lookup_param('fx_wilco_slot_drywet'):bang()
  params:lookup_param('fx_wilco_slot'):bang()
end)

return FxWilco
