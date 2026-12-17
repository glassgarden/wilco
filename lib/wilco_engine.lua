-- params for Engine_Wilco
-- actions drive the engine; the host script decides when to bang / load PSETs.
-- Every engine control takes the param's own value (knobs 0..1, options 1-based, volume in dB),
-- so the same values work for the script, the v1 fx mod and the fx rack.

local Wilco = {}

Wilco.specs = {
  tune    = controlspec.new(0, 1, 'lin', 0, 0.5, '', 0.001), -- 1000 detents: the finest control
  shift   = controlspec.new(0, 1, 'lin', 0, 0.5, '', 0.004),
  drive   = controlspec.new(0, 1, 'lin', 0, 0.3, ''),
  wet     = controlspec.new(0, 1, 'lin', 0, 0.8, ''),
  dry     = controlspec.new(0, 1, 'lin', 0, 0, ''),
  t_depth = controlspec.new(-1, 1, 'lin', 0, 0.1, ''),
  t_rate  = controlspec.new(0.02, 20, 'exp', 0, 0.5, 'Hz'),
  static  = controlspec.new(0, 1, 'lin', 0, 0.1, ''),
  leak    = controlspec.new(0, 1, 'lin', 0, 0.15, ''),
  spread  = controlspec.new(0, 1, 'lin', 0, 0.15, ''),
  volume  = controlspec.new(-40, 12, 'lin', 0, 0, 'dB'),
  send    = controlspec.new(0, 1, 'lin', 0, 0, ''),
}

-- the five front-panel knobs, in panel order (TUNE is the big one)
Wilco.panel = {
  { id = 'wilco_tune',  label = 'TUNE' },
  { id = 'wilco_shift', label = 'SHIFT' },
  { id = 'wilco_drive', label = 'DRIVE' },
  { id = 'wilco_wet',   label = 'WET' },
  { id = 'wilco_dry',   label = 'DRY' },
}

-- option order is PSET-stable: append new choices, never reorder
Wilco.range_options = { '1 normal', '2 extended' }
Wilco.filter_options = { '0 off', '1 voice' }
Wilco.t_src_options = { 'off', 'lfo', 'envelope', 'crow in 1' }
Wilco.stereo_options = { 'mono', 'wide', 'mono > wide' }

-- frequency spans, matching Engine_Wilco.channel
Wilco.ranges = { { 700, 11000 }, { 40, 20000 } }
Wilco.shift_span = { 700, 11000 }

local function expmap(k, span) return span[1] * (span[2] / span[1]) ^ util.clamp(k, 0, 1) end
function Wilco.tune_hz(k, range) return expmap(k, Wilco.ranges[range or 1]) end
function Wilco.shift_hz(k) return expmap(k, Wilco.shift_span) end

local function fmt_hz(hz)
  if hz >= 1000 then return string.format('%.2f kHz', hz / 1000) end
  return string.format('%d Hz', math.floor(hz + 0.5))
end
Wilco.fmt_hz = fmt_hz

local function pct(p) return string.format('%d%%', math.floor(p:get() * 100 + 0.5)) end

-- WET and DRY: the engine's audio taper, (k * 1.25)^2, shown in dB (unity at 0.8)
local function level(p)
  local a = (p:get() * 1.25) ^ 2
  if a < 0.001 then return 'off' end
  return string.format('%+.1f dB', 20 * math.log(a, 10))
end

-- param formatters, shared with the fx mod effect (lib/mod.lua). TUNE's formatter needs to know the
-- range, so it takes the id of the range param.
Wilco.fmt = {
  pct = pct,
  level = level,
  shift = function(p) return fmt_hz(Wilco.shift_hz(p:get())) end,
  tune = function(range_id)
    return function(p)
      local r = params.lookup[range_id] and params:get(range_id) or 1
      return fmt_hz(Wilco.tune_hz(p:get(), r))
    end
  end,
  depth = function(p) return string.format('%+d%%', math.floor(p:get() * 100 + (p:get() < 0 and -0.5 or 0.5))) end,
  rate = function(p) return string.format('%.2f Hz', p:get()) end,
  volume = function(p) return string.format('%+.1f dB', p:get()) end,
}
local fmt = Wilco.fmt

-- put the input monitor back to the user's system MIX setting
function Wilco.restore_monitor()
  local db = params.lookup['monitor_level'] and params:get('monitor_level') or norns.state.mix.monitor
  audio.level_monitor(util.dbamp(db))
end

-- the fx mod is installed in dust/code/fx; mods load at boot, so is_loaded() is true only when
-- it's enabled and norns has restarted since
function Wilco.fx_mod_loaded()
  local ok, mods = pcall(require, 'core/mods')
  return ok and type(mods) == 'table' and mods.is_loaded ~= nil and mods.is_loaded('fx') or false
end

-- T input from crow: input 1 streams volts; +-5 V moves TUNE by the full T depth
local crow_on = false
function Wilco.crow_cv(on)
  if crow == nil or crow.input == nil then return end
  if on then
    crow.input[1].stream = function(v) engine.cv(util.clamp(v / 5, -1, 1)) end
    crow.input[1].mode('stream', 0.01)
    crow_on = true
  elseif crow_on then
    crow.input[1].mode('none')
    crow_on = false
  end
end

function Wilco.add_params(on_change)
  local function changed() if on_change then on_change() end end
  local function ctl(id, name, spec, key, formatter)
    params:add_control(id, name, spec, formatter)
    params:set_action(id, function(v) engine[key](v); changed() end)
  end
  local function opt(id, name, options, default, key, extra)
    params:add_option(id, name, options, default)
    params:set_action(id, function(i) engine[key](i); if extra then extra(i) end; changed() end)
  end

  params:add_separator('wilco_panel', 'WILCO')
  ctl('wilco_tune', 'tune', Wilco.specs.tune, 'tune', fmt.tune('wilco_range'))
  ctl('wilco_shift', 'shift', Wilco.specs.shift, 'shift', fmt.shift)
  ctl('wilco_drive', 'drive', Wilco.specs.drive, 'drive', pct)
  ctl('wilco_wet', 'wet', Wilco.specs.wet, 'wet', level)
  ctl('wilco_dry', 'dry', Wilco.specs.dry, 'dry', level)
  opt('wilco_range', 'range (R)', Wilco.range_options, 1, 'range')
  opt('wilco_filter', 'voice filter (F)', Wilco.filter_options, 1, 'filter')

  params:add_separator('wilco_t', 'T INPUT')
  opt('wilco_t_src', 'T source', Wilco.t_src_options, 1, 't_src', function(i) Wilco.crow_cv(i == 4) end)
  ctl('wilco_t_depth', 'T depth', Wilco.specs.t_depth, 't_depth', fmt.depth)
  ctl('wilco_t_rate', 'T lfo rate', Wilco.specs.t_rate, 't_rate', fmt.rate)

  params:add_separator('wilco_inside', 'INSIDE')
  ctl('wilco_static', 'static', Wilco.specs.static, 'static', pct)
  ctl('wilco_leak', 'carrier leak', Wilco.specs.leak, 'leak', pct)
  ctl('wilco_spread', 'spread', Wilco.specs.spread, 'spread', pct)
  ctl('wilco_volume', 'volume', Wilco.specs.volume, 'volume', fmt.volume)
  opt('wilco_stereo', 'field', Wilco.stereo_options, 2, 'stereo')
  -- the system input monitor sends dry input straight to the outputs, beside the engine;
  -- muting it here never writes the saved system mix level (see Wilco.restore_monitor)
  params:add_option('wilco_monitor', 'dry monitor', { 'muted', 'system level' }, 1)
  params:set_action('wilco_monitor', function(i)
    if i == 1 then audio.level_monitor(0) else Wilco.restore_monitor() end
    changed()
  end)
  params:add_binary('wilco_bypass', 'bypass', 'toggle', 0)
  params:set_action('wilco_bypass', function(v) engine.bypass(v); changed() end)

  -- sends to the fx mod's "send a" / "send b" effects; inserts need nothing from us
  if Wilco.fx_mod_loaded() then
    params:add_separator('wilco_fx', 'FX SENDS')
    ctl('wilco_send_a', 'send a', Wilco.specs.send, 'send_a', pct)
    ctl('wilco_send_b', 'send b', Wilco.specs.send, 'send_b', pct)
  end
end

return Wilco
