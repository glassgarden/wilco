-- SYSTEM > MODS > WILCO: the fx mod effect's panel (lib/mod.lua), with the script's radio dial.
-- E2 picks a control, E3 changes it, K3 flips the voice filter, K2 goes back. (E1 belongs to the
-- system menu.) It edits the real fx_wilco_* params, so PSETs and PMAP stay in step.
--
-- Live: while the page is open it switches the effect's telemetry on (menu.telemetry, set by
-- lib/mod.lua), and SuperCollider sends /fx_wilco/tele (carrier Hz, lock, crackle, level) about 25
-- times a second. Each message moves the needle, meter and scope and redraws the page, so there's
-- no timer of our own (the rack's page does its meters the same way). osc.event belongs to the
-- script, so the page chains it while open and puts it back on close.
-- Still: with the slot at none, or no readings arriving, the page draws what TUNE and SHIFT
-- imply (the needle at TUNE, the lock offset from the two), without playing dynamics.

local mods = require 'core/mods'
local Wilco = require(mods.this_name .. '/lib/wilco_engine')
local UI = require(mods.this_name .. '/lib/wilco_ui')

-- what the effect's controls are called on the panel, in E2 order; knobs for TUNE..MIX
local ITEMS = {
  { id = 'fx_wilco_slot', label = 'SLOT' },
  { id = 'fx_wilco_tune', label = 'TUNE' },
  { id = 'fx_wilco_shift', label = 'SHIFT' },
  { id = 'fx_wilco_drive', label = 'DRIVE' },
  { id = 'fx_wilco_wet', label = 'WET' },
  { id = 'fx_wilco_dry', label = 'DRY' },
  -- the slot's dry/wet: v1 frameworks (our add_slot) and the vehka/fx rack name it differently
  { ids = { 'fx_wilco_slot_drywet', 'fx_wilco_mix' }, label = 'MIX' },
  { id = 'fx_wilco_range', label = 'RANGE', switch = 'R' },
  { id = 'fx_wilco_filter', label = 'FILTER', switch = 'F' },
}
local MIX = 7
local KNOB_Y = 57
local KNOB_X = { [2] = 8, [3] = 26, [4] = 42, [5] = 58, [6] = 74, [7] = 90 } -- TUNE (the big one) .. MIX
local SWITCH_X = { [8] = 99, [9] = 111 }
local STALE = 0.5 -- seconds without readings before the page falls back to the still view

-- unavailable: nil when the effect can run, else the reason, shown instead of the panel
return function(unavailable)
  local sel = 2 -- start on TUNE: the slot is a deliberate choice
  local ui = UI.new(Wilco)
  local open = false
  local last_tele = nil -- util.time() of the last reading

  local menu = {}
  menu.telemetry = function() end -- replaced by lib/mod.lua once the fx framework is known

  -- the param id of an item, for items whose id depends on the fx framework
  local function pid(item)
    if item.id then return item.id end
    for _, id in ipairs(item.ids) do
      if params.lookup[id] then return id end
    end
    return item.ids[1]
  end

  local function ready()
    return unavailable == nil and params.lookup['fx_wilco_slot'] ~= nil and params.lookup[pid(ITEMS[MIX])] ~= nil
  end
  local function is_insert() return params:get('fx_wilco_slot') == 4 end
  local function slot_on() return params:get('fx_wilco_slot') ~= 1 end
  local function live() return last_tele ~= nil and (util.time() - last_tele) < STALE end

  local function link()
    local k = params:get('fx_wilco_shift')
    if params:get('fx_wilco_stereo') > 1 then k = k - params:get('fx_wilco_spread') * 0.2 * 0.5 end
    return {
      range = params:get('fx_wilco_range'),
      fc = Wilco.shift_hz(k),
      off = not slot_on(),
      off_word = 'off air',
      static = params:get('fx_wilco_static'),
    }
  end

  -- the still view: what TUNE and SHIFT imply, with nothing playing
  local function settle()
    local l = link()
    local f0 = Wilco.tune_hz(params:get('fx_wilco_tune'), l.range)
    ui.vis.carrier = f0
    ui.vis.lock = (f0 - l.fc) / (l.fc * 0.5)
    ui.vis.crackle = 0
    ui.vis.level = 0
    ui:tick(l, true)
  end

  -- readings from SC, via osc.event while the page is open
  local function on_reading(args)
    if open and ready() then
      ui.vis.carrier = tonumber(args[1]) or ui.vis.carrier
      ui.vis.lock = tonumber(args[2]) or 0
      ui.vis.crackle = tonumber(args[3]) or 0
      ui.vis.level = tonumber(args[4]) or 0
      last_tele = util.time()
      ui:tick(link())
      mods.menu.redraw()
    end
  end
  -- osc.event is one slot that belongs to the script: chain what is there, and look again on
  -- every input in case a script was started meanwhile. Each time we chain, it's a new handler
  -- with its own link to the one before: if something hooks in on top of ours, the old one stays
  -- in the chain and still passes the script's messages on.
  local handler, previous
  local function listen()
    if handler and osc.event == handler then return end
    local below = osc.event
    handler = function(path, args, from)
      if path == '/fx_wilco/tele' then
        on_reading(args)
      elseif below then
        below(path, args, from)
      end
    end
    previous = below
    osc.event = handler
  end
  local function unlisten()
    if handler and osc.event == handler then osc.event = previous end
    handler, previous = nil, nil
  end

  local function message(lines)
    screen.level(15)
    screen.move(64, 12)
    screen.text_center('WILCO')
    screen.level(5)
    for i, l in ipairs(lines) do
      screen.move(64, 26 + i * 10)
      screen.text_center(l)
    end
  end

  local function draw_header(l)
    -- the selected control, and the slot underneath
    local item = ITEMS[sel]
    if sel ~= 1 then
      local value = params:string(pid(item))
      if sel == MIX and not is_insert() then value = 'insert only' end
      screen.level(6)
      screen.move(1, 7)
      screen.text(item.label)
      screen.level(15)
      screen.move(34, 7)
      screen.text(value)
    else
      screen.level(6)
      screen.move(1, 7)
      screen.text('WILCO')
    end
    local slot = 'slot ' .. params:string('fx_wilco_slot')
    screen.level(sel == 1 and 15 or (slot_on() and 8 or 3))
    screen.move(1, 16)
    screen.text(slot)
    ui:draw_meter(l)
  end

  local function draw_panel(l)
    local off = l.off
    for i = 2, MIX do
      local x, big = KNOB_X[i], i == 2
      local r = big and 5 or 4
      local on = sel == i
      local dim = i == MIX and not is_insert()
      local a = math.pi * 0.75 + params:get_raw(pid(ITEMS[i])) * math.pi * 1.5
      screen.level(on and (off and 8 or 12) or (dim and 1 or 3))
      UI.circle(x, KNOB_Y, r)
      screen.stroke()
      screen.level(on and 15 or (dim and 2 or 5))
      screen.move(x, KNOB_Y)
      screen.line(x + math.cos(a) * r, KNOB_Y + math.sin(a) * r)
      screen.stroke()
    end
    for i = MIX + 1, #ITEMS do
      local item = ITEMS[i]
      local v = params:get(item.id)
      screen.level(sel == i and 15 or 5)
      screen.move(SWITCH_X[i], KNOB_Y + 3)
      screen.text(item.switch .. (item.switch == 'R' and v or v - 1))
    end
    -- the LED: lit when the effect is in a slot
    UI.circle(124, KNOB_Y, 2)
    if off then
      screen.level(3)
      screen.stroke()
    else
      screen.level(15)
      screen.fill()
    end
    -- marker under the selected control
    local x0, x1
    if sel == 1 then
      x0, x1 = 1, 1 + screen.text_extents('slot ' .. params:string('fx_wilco_slot'))
      screen.move(x0, 18)
    else
      local x = KNOB_X[sel] or (SWITCH_X[sel] + 4)
      x0, x1 = x - 5, x + 5
      screen.move(x0, 63)
    end
    screen.level(6)
    screen.line(x1, sel == 1 and 18 or 63)
    screen.stroke()
  end

  function menu.init()
    open = true
    last_tele = nil
    listen()
    menu.telemetry(true)
    if ready() then settle() end
  end

  function menu.deinit()
    open = false
    menu.telemetry(false)
    unlisten()
  end

  function menu.key(n, z)
    if z ~= 1 then return end
    if n == 2 then
      mods.menu.exit()
    elseif n == 3 and ready() then
      params:set('fx_wilco_filter', params:get('fx_wilco_filter') == 1 and 2 or 1)
      mods.menu.redraw()
    end
  end

  function menu.enc(n, d)
    if not ready() then return end
    listen()
    if n == 2 then
      sel = util.clamp(sel + d, 1, #ITEMS)
    elseif n == 3 then
      local was_off = not slot_on()
      params:delta(pid(ITEMS[sel]), d)
      -- a slot that just came on needs telemetry again (it's a new synth on v1 frameworks)
      if sel == 1 and was_off and slot_on() then menu.telemetry(true) end
    end
    if not live() then settle() end
    mods.menu.redraw()
  end

  function menu.redraw()
    screen.clear()
    screen.aa(0)
    screen.line_width(1)
    if unavailable then
      message(unavailable)
    elseif not ready() then
      message({ 'no script running:', 'load one to use the effect' })
    else
      local l = link()
      draw_header(l)
      ui:draw_dial(l)
      ui:draw_scope(l)
      draw_panel(l)
    end
    screen.update()
  end

  return menu
end
