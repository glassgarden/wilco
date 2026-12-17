-- SYSTEM > MODS > WILCO: a small panel for the fx mod effect (lib/mod.lua).
-- E2 picks a control, E3 changes it, K3 flips the voice filter, K2 goes back. (E1 belongs to the
-- system menu.) It edits the real fx_wilco_* params, so PSETs and PMAP stay in step. It's
-- static: the menu redraws only on input, and the effect has no polls to animate from, so the
-- dial shows where TUNE sits against the receiver's lock window, not the live carrier.

local mods = require 'core/mods'
local Wilco = require(mods.this_name .. '/lib/wilco_engine')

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
local DIAL_X0, DIAL_X1, DIAL_Y = 5, 122, 28

-- cairo's arc joins the pen's last position to the circle with a straight line;
-- start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

-- unavailable: nil when the effect can run, else the reason, shown instead of the panel
return function(unavailable)
  local sel = 2 -- start on TUNE: the slot is a deliberate choice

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

  -- the dial: TUNE against the receiver's lock window (SHIFT)
  local function draw_dial()
    local range = params:get('fx_wilco_range')
    local span = Wilco.ranges[range]
    local function x_of(hz)
      local k = math.log(math.max(hz, 1) / span[1]) / math.log(span[2] / span[1])
      return util.clamp(DIAL_X0 + k * (DIAL_X1 - DIAL_X0), DIAL_X0, DIAL_X1)
    end
    local fc = Wilco.shift_hz(params:get('fx_wilco_shift'))
    local x0, x1 = x_of(fc * 0.5), x_of(fc * 1.5)
    screen.level(2)
    screen.rect(x0, DIAL_Y - 5, math.max(x1 - x0, 1), 8)
    screen.fill()
    screen.level(slot_on() and 6 or 3)
    screen.move(DIAL_X0, DIAL_Y)
    screen.line(DIAL_X1, DIAL_Y)
    screen.stroke()
    local nx = math.floor(x_of(Wilco.tune_hz(params:get('fx_wilco_tune'), range))) + 0.5
    screen.level(slot_on() and 15 or 5)
    screen.move(nx, DIAL_Y - 8)
    screen.line(nx, DIAL_Y + 4)
    screen.stroke()
  end

  local function draw_knobs()
    for i = 2, MIX do
      local x = 9 + (i - 2) * 16
      local on = sel == i
      local dim = i == MIX and not is_insert()
      local a = math.pi * 0.75 + params:get_raw(pid(ITEMS[i])) * math.pi * 1.5
      screen.level(on and 12 or (dim and 1 or 3))
      circle(x, KNOB_Y, 4)
      screen.stroke()
      screen.level(on and 15 or (dim and 2 or 5))
      screen.move(x, KNOB_Y)
      screen.line(x + math.cos(a) * 4, KNOB_Y + math.sin(a) * 4)
      screen.stroke()
    end
    for i = MIX + 1, #ITEMS do
      local item = ITEMS[i]
      local v = params:get(item.id)
      screen.level(sel == i and 15 or 5)
      screen.move(102 + (i - MIX - 1) * 13, KNOB_Y + 3)
      screen.text(item.switch .. (item.switch == 'R' and v or v - 1))
    end
  end

  local function draw_panel()
    -- header: name, and the slot (bright when it's in use or selected)
    screen.level(4)
    screen.move(1, 7)
    screen.text('WILCO')
    local slot = params:string('fx_wilco_slot')
    screen.level(sel == 1 and 15 or (slot_on() and 8 or 3))
    screen.move(127, 7)
    screen.text_right(slot)
    if sel == 1 then
      screen.move(127 - screen.text_extents(slot), 9)
      screen.line(127, 9)
      screen.stroke()
    end
    draw_dial()
    -- the selected control, large enough to read at a glance
    local item = ITEMS[sel]
    local value = params:string(pid(item))
    if sel == MIX and not is_insert() then value = 'insert only' end
    screen.level(6)
    screen.move(1, 45)
    screen.text(item.label)
    screen.level(15)
    screen.move(127, 45)
    screen.text_right(value)
    draw_knobs()
  end

  local menu = {}

  function menu.init() end
  function menu.deinit() end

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
    if n == 2 then
      sel = util.clamp(sel + d, 1, #ITEMS)
    elseif n == 3 then
      params:delta(pid(ITEMS[sel]), d)
    end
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
      draw_panel()
    end
    screen.update()
  end

  return menu
end
