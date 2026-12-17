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

-- layout
local W = 128
local DIAL_X0, DIAL_X1 = 5, 122   -- dial scale ends
local DIAL_Y = 31                 -- scale baseline
local SCOPE_Y = 42                -- scope centre line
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

-- visual state fed by engine polls
local vis = { carrier = 2800, lock = 0, crackle = 0, level = 0 }
local needle = nil                -- smoothed needle position (px)
local quality = 0                 -- smoothed signal quality 0..1
local snow = 0                    -- smoothed static on the scope 0..1
local phase = 0
local frame = 0

local ui_clock
local polls = {}

-- session: every setting is saved on exit and restored on the next start, in its own file
-- (not a numbered PSET, and it doesn't touch the PSET menu's "last" pointer)
local function session_file() return norns.state.data .. 'session.pset' end
local session_ready = false   -- only save after a complete init

-------------------------------------------------------------------------------
-- helpers

local function bypassed() return params:get('wilco_bypass') == 1 end
local function range() return params:get('wilco_range') end

-- dial position of a frequency, on the current range's scale
local function dial_x(hz)
  local span = wilco.ranges[range()]
  local k = math.log(math.max(hz, 1) / span[1]) / math.log(span[2] / span[1])
  return DIAL_X0 + k * (DIAL_X1 - DIAL_X0)
end

-- the left receiver's centre, as the engine has it (spread offsets the two sides)
local function receiver_hz()
  local k = params:get('wilco_shift')
  if params:get('wilco_stereo') > 1 then k = k - params:get('wilco_spread') * 0.2 * 0.5 end
  return wilco.shift_hz(k)
end

local function hot(id) return (util.time() - (touched[id] or 0)) < 1.5 end

-------------------------------------------------------------------------------
-- frame update (runs at FPS, independent of drawing)

local function tick()
  frame = frame + 1
  local b = bypassed()
  -- the needle rides the carrier: fast enough to show the FM wobble, smoothed against poll jitter
  local x = dial_x(vis.carrier)
  needle = needle and needle + (x - needle) * 0.5 or x
  -- quality: 1 in the middle of the lock range, falling to 0 at its edge, minus the crackle
  local u = math.abs(vis.lock)
  local q = b and 0 or (u < 1 and (1 - u * u) * (1 - vis.crackle * 0.6) or 0)
  quality = quality + (q - quality) * 0.25
  local s = b and 0 or util.clamp(math.max(u - 0.7, 0) * 1.5 + vis.crackle * 0.8 + params:get('wilco_static') * 0.25, 0, 1)
  snow = snow + (s - snow) * 0.3
  -- the scope's wave runs faster when out of lock (the whistle)
  phase = phase + 0.35 + math.max(u - 1, 0) * 2.5
end

-------------------------------------------------------------------------------
-- drawing

-- cairo's arc joins the pen's last position (e.g. the end of some text) to the
-- circle with a straight line; start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

local function status()
  if bypassed() then return 'off air', 4 end
  if hot('wilco_tune') then return params:string('wilco_tune'), 15 end
  if math.abs(vis.lock) >= 1 then return '...ksshh', 6 end
  if quality > 0.55 then return 'roger that', 12 end
  return 'say again?', 9
end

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
  -- signal strength
  local bars = math.floor(quality * 5 + 0.5)
  for i = 1, 5 do
    local x = 104 + (i - 1) * 5
    local h = 1 + i * 2
    screen.level(i <= bars and 12 or 2)
    screen.rect(x, 10 - h, 3, h)
    screen.fill()
  end
  local word, lvl = status()
  screen.level(lvl)
  screen.move(127, 17)
  screen.text_right(word)
end

local MAJOR = {
  { { 1000, '1k' }, { 2000, '2k' }, { 5000, '5k' }, { 10000, '10k' } },
  { { 100, '100' }, { 1000, '1k' }, { 10000, '10k' } },
}
local MINOR = {
  { 700, 800, 900, 3000, 4000, 6000, 7000, 8000, 9000 },
  { 50, 200, 300, 500, 2000, 3000, 5000, 20000 },
}

local function draw_dial(b)
  local r = range()
  -- the receiver's lock window: where the needle has to be to hear anything clean
  local fc = receiver_hz()
  local x0, x1 = dial_x(fc * 0.5), dial_x(fc * 1.5)
  x0, x1 = math.max(x0, DIAL_X0), math.min(x1, DIAL_X1)
  if x1 > x0 then
    screen.level(b and 1 or 2)
    screen.rect(x0, DIAL_Y - 6, x1 - x0, 9)
    screen.fill()
    screen.level(b and 2 or 5)
    screen.move(dial_x(fc), DIAL_Y - 6)
    screen.line(dial_x(fc), DIAL_Y + 3)
    screen.stroke()
  end
  -- scale
  screen.level(b and 3 or 6)
  screen.move(DIAL_X0, DIAL_Y)
  screen.line(DIAL_X1, DIAL_Y)
  screen.stroke()
  for _, hz in ipairs(MINOR[r]) do
    local x = math.floor(dial_x(hz)) + 0.5
    screen.move(x, DIAL_Y)
    screen.line(x, DIAL_Y - 2)
    screen.stroke()
  end
  for _, m in ipairs(MAJOR[r]) do
    local x = math.floor(dial_x(m[1])) + 0.5
    screen.level(b and 3 or 8)
    screen.move(x, DIAL_Y)
    screen.line(x, DIAL_Y - 4)
    screen.stroke()
    screen.level(b and 2 or 4)
    screen.move(x, DIAL_Y - 6)
    screen.text_center(m[2])
  end
  -- needle: the carrier, wobbling with your playing; an arrow when it's off the scale
  local nx = needle or DIAL_X0
  screen.level(b and 5 or 15)
  if nx < DIAL_X0 or nx > DIAL_X1 then
    local ex = nx < DIAL_X0 and DIAL_X0 - 3 or DIAL_X1 + 3
    local dx = nx < DIAL_X0 and 2 or -2
    screen.move(ex, DIAL_Y - 3)
    screen.line(ex + dx, DIAL_Y - 5)
    screen.line(ex + dx, DIAL_Y - 1)
    screen.close()
    screen.fill()
  else
    screen.move(math.floor(nx) + 0.5, DIAL_Y - 9)
    screen.line(math.floor(nx) + 0.5, DIAL_Y + 4)
    screen.stroke()
  end
end

-- the received signal: a calm wave when locked, rough with static, a zig-zag whistle out of lock
local function draw_scope(b)
  local amp = b and 0 or math.min(4.5, 0.6 + vis.level * 12)
  local whistle = not b and math.abs(vis.lock) >= 1
  screen.level(b and 2 or (whistle and 7 or 10))
  for x = 0, W - 1, 2 do
    local y
    if whistle then
      y = SCOPE_Y + ((x // 2) % 2 == 0 and -1 or 1) * (2 + snow * 2)
    else
      y = SCOPE_Y + math.sin(x * 0.18 + phase) * amp
    end
    y = y + (math.random() * 2 - 1) * snow * 4
    if x == 0 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
  -- snow: static as stray pixels
  local n = math.floor(snow * 40)
  for i = 1, n do
    screen.level(math.random(2, 8))
    screen.pixel(math.random(0, W - 1), math.random(SCOPE_Y - 6, SCOPE_Y + 6))
    screen.fill()
  end
end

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
  draw_header()
  draw_dial(b)
  draw_scope(b)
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
    wilco_carrier = function(v) vis.carrier = v end,
    wilco_lock = function(v) vis.lock = v end,
    wilco_crackle = function(v) vis.crackle = v end,
    wilco_level = function(v) vis.level = v end,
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
  wilco.add_params()
  -- startup policy: restore the last session if there is one, else defaults; then apply once.
  -- bypass always starts off, so the script never loads silently bypassed
  if util.file_exists(session_file()) then params:read(session_file(), true) end
  params:set('wilco_bypass', 0, true)
  params:bang()
  session_ready = true

  start_polls()
  ui_clock = clock.run(function()
    while true do
      clock.sleep(1 / FPS)
      tick()
      redraw()
    end
  end)
end

function cleanup()
  -- params still exist here (core resets them after cleanup); SLEEP runs this too
  if session_ready then params:write(session_file()) end
  if ui_clock then clock.cancel(ui_clock); ui_clock = nil end
  for _, p in ipairs(polls) do p:stop() end
  polls = {}
  wilco.crow_cv(false)
  -- core doesn't reset the input monitor between scripts: hand it back
  wilco.restore_monitor()
end
