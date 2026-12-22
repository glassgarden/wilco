-- wilco
-- FM modulator / demodulator:
-- your signal, sent over a
-- radio link that can't
-- quite hold on to it
--
-- v1.0.0
--
-- E1: TUNE (the dial)
-- E2/E3: the two lit knobs
-- K2: next page
-- K3: footswitch (bypass)
--
-- more in PARAMS
--
-- what we have here is a
-- failure to communicate.

engine.name = 'Wilco'

local wilco = include('lib/wilco_engine')
local session = include('lib/session')
local UI = include('lib/wilco_ui')

-- layout (the dial and scope sit where lib/wilco_ui puts them)
local KNOB_Y = 57
local FPS = 30

-- E2/E3 pages: panel knobs by index (see wilco.panel), then the two switches
local PAGES = {
  { 'wilco_shift', 'wilco_drive' },
  { 'wilco_wet', 'wilco_dry' },
  { 'wilco_range', 'wilco_filter' },
}
local LABELS = {
  wilco_tune = 'TUNE', wilco_shift = 'SHIFT', wilco_drive = 'DRIVE', wilco_wet = 'WET', wilco_dry = 'DRY',
  wilco_range = 'R', wilco_filter = 'F',
}
local page = 1
local touched = {}                -- util.time() of the last turn, per param id

-- the dial, meter and scope, fed by the engine polls
local ui = UI.new(wilco)

local ui_clock
local polls = {}

-- session: every setting of the script is saved on exit and restored on the next start, in its own
-- file; norns' own params (reverb, compressor...) aren't (lib/session.lua)
-- (not a numbered PSET, and it doesn't touch the PSET menu's "last" pointer)
local function session_file() return norns.state.data .. 'session.pset' end
local session_ready = false   -- only save after a complete init

-------------------------------------------------------------------------------
-- helpers

local function bypassed() return params:get('wilco_bypass') == 1 end

-- the left receiver's centre, as the engine has it (spread offsets the two sides)
local function receiver_hz()
  local k = params:get('wilco_shift')
  if params:get('wilco_stereo') > 1 then k = k - params:get('wilco_spread') * 0.2 * 0.5 end
  return wilco.shift_hz(k)
end

local function hot(id) return (util.time() - (touched[id] or 0)) < 1.5 end

-- this frame's view of the link, for lib/wilco_ui
local function link()
  return {
    range = params:get('wilco_range'),
    fc = receiver_hz(),
    off = bypassed(),
    static = params:get('wilco_static'),
    -- turning TUNE shows its frequency where the status word goes
    note = hot('wilco_tune') and params:string('wilco_tune') or nil,
  }
end

-------------------------------------------------------------------------------
-- drawing

local function draw_header()
  -- the lit pair
  for row, id in ipairs(PAGES[page]) do
    local h = hot(id)
    local y = 7 + (row - 1) * 9
    screen.level(h and 15 or 5)
    screen.move(1, y)
    screen.text(id == 'wilco_range' and 'RANGE' or id == 'wilco_filter' and 'FILTER' or LABELS[id])
    screen.level(h and 15 or 3)
    screen.move(34, y)
    screen.text(params:string(id))
  end
end

local circle = UI.circle

local function draw_panel(b)
  local lit = {}
  for _, id in ipairs(PAGES[page]) do lit[id] = true end
  for i, c in ipairs(wilco.panel) do
    local big = c.id == 'wilco_tune'
    local x = 8 + (i - 1) * 17 + (big and 0 or 2)
    local r = big and 5 or 4
    local raw = params:get_raw(c.id)
    local a = math.pi * 0.75 + raw * math.pi * 1.5
    local on = lit[c.id] or (big and hot(c.id))
    screen.level(on and (b and 6 or 12) or 3)
    circle(x, KNOB_Y, r)
    screen.stroke()
    screen.level(on and 15 or 5)
    screen.move(x, KNOB_Y)
    screen.line(x + math.cos(a) * r, KNOB_Y + math.sin(a) * r)
    screen.stroke()
  end
  -- switches
  local sw = { { 'wilco_range', 'R', 94 }, { 'wilco_filter', 'F', 106 } }
  for _, s in ipairs(sw) do
    local on = lit[s[1]]
    screen.level(on and 15 or 5)
    screen.move(s[3], KNOB_Y + 3)
    screen.text(s[2] .. (s[1] == 'wilco_range' and params:get(s[1]) or params:get(s[1]) - 1))
  end
  -- the LED: lit when the effect is on
  circle(123, KNOB_Y, 2)
  if b then
    screen.level(3)
    screen.stroke()
  else
    screen.level(15)
    screen.fill()
  end
  -- page marker under the lit pair
  local first = PAGES[page][1]
  local x0
  if first == 'wilco_range' then x0 = 92
  else
    for i, c in ipairs(wilco.panel) do if c.id == first then x0 = 10 + (i - 1) * 17 - 4 end end
  end
  screen.level(b and 3 or 6)
  screen.move(x0, 63)
  screen.line(x0 + (first == 'wilco_range' and 22 or 25), 63)
  screen.stroke()
end

function redraw()
  local b = bypassed()
  screen.clear()
  screen.aa(0)
  screen.line_width(1)
  local l = link()
  draw_header()
  ui:draw_meter(l)
  ui:draw_dial(l)
  ui:draw_scope(l)
  draw_panel(b)
  screen.update()
end

-------------------------------------------------------------------------------
-- input

function enc(n, d)
  if n == 1 then
    params:delta('wilco_tune', d)
    touched['wilco_tune'] = util.time()
  elseif n == 2 or n == 3 then
    local id = PAGES[page][n - 1]
    params:delta(id, d)
    touched[id] = util.time()
  end
end

function key(n, z)
  if z ~= 1 then return end
  if n == 2 then
    page = page % #PAGES + 1
    local now = util.time()
    for _, id in ipairs(PAGES[page]) do touched[id] = now end
  elseif n == 3 then
    params:set('wilco_bypass', bypassed() and 0 or 1)
  end
end

-------------------------------------------------------------------------------
-- lifecycle

local function start_polls()
  local sinks = {
    wilco_carrier = function(v) ui.vis.carrier = v end,
    wilco_lock = function(v) ui.vis.lock = v end,
    wilco_crackle = function(v) ui.vis.crackle = v end,
    wilco_level = function(v) ui.vis.level = v end,
  }
  for name, fn in pairs(sinks) do
    local p = poll.set(name, fn)
    if p then
      p.time = 1 / FPS
      p:start()
      table.insert(polls, p)
    else
      print('wilco: missing poll ' .. name)
    end
  end
end

function init()
  session.track(wilco.add_params)
  -- startup policy: restore the last session if there is one, else defaults; then apply once.
  -- bypass always starts off, so the script never loads silently bypassed
  session.read(session_file())
  params:set('wilco_bypass', 0, true)
  params:bang()
  session_ready = true

  start_polls()
  ui_clock = clock.run(function()
    while true do
      clock.sleep(1 / FPS)
      ui:tick(link())
      redraw()
    end
  end)
end

function cleanup()
  -- params still exist here (core resets them after cleanup); SLEEP runs this too
  if session_ready then session.write(session_file()) end
  if ui_clock then clock.cancel(ui_clock); ui_clock = nil end
  for _, p in ipairs(polls) do p:stop() end
  polls = {}
  wilco.crow_cv(false)
  -- core doesn't reset the input monitor between scripts: hand it back
  wilco.restore_monitor()
end
