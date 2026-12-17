-- the radio-dial screen pieces, shared by the script (wilco.lua) and the SYSTEM > MODS page
-- (lib/mod_menu.lua): the dial with the carrier needle and the receiver's lock window, the signal
-- meter and status word, and the scope band. The caller keeps one UI object, feeds it the
-- engine's readings (vis) and describes the link on each frame:
--   link = { range = 1|2, fc = receiver centre in Hz, off = bool, off_word = 'off air',
--            static = 0..1, note = optional text shown instead of the status word }

local UI = {}
UI.__index = UI

local W = 128
UI.DIAL_X0, UI.DIAL_X1, UI.DIAL_Y = 5, 122, 31
UI.SCOPE_Y = 42

-- cairo's arc joins the pen's last position (e.g. the end of some text) to the
-- circle with a straight line; start the pen on the circle so nothing stray is drawn
function UI.circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

-- Wilco: the lib/wilco_engine module (frequency spans)
function UI.new(Wilco)
  return setmetatable({
    Wilco = Wilco,
    vis = { carrier = 2800, lock = 0, crackle = 0, level = 0 },
    needle = nil,   -- smoothed needle position (px)
    quality = 0,    -- smoothed signal quality 0..1
    snow = 0,       -- smoothed static on the scope 0..1
    phase = 0,
  }, UI)
end

-- dial position of a frequency, on the range's scale
function UI:dial_x(hz, range)
  local span = self.Wilco.ranges[range]
  local k = math.log(math.max(hz, 1) / span[1]) / math.log(span[2] / span[1])
  return UI.DIAL_X0 + k * (UI.DIAL_X1 - UI.DIAL_X0)
end

-- one frame of motion (the script runs it at 30 fps). snap: jump to the targets, for a still page
function UI:tick(link, snap)
  local vis, off = self.vis, link.off
  local k = snap and 1 or nil
  -- the needle rides the carrier: fast enough to show the FM wobble, smoothed against poll jitter
  local x = self:dial_x(vis.carrier, link.range)
  self.needle = self.needle and self.needle + (x - self.needle) * (k or 0.5) or x
  -- quality: 1 in the middle of the lock range, falling to 0 at its edge, minus the crackle
  local u = math.abs(vis.lock)
  local q = off and 0 or (u < 1 and (1 - u * u) * (1 - vis.crackle * 0.6) or 0)
  self.quality = self.quality + (q - self.quality) * (k or 0.25)
  local s = off and 0 or util.clamp(math.max(u - 0.7, 0) * 1.5 + vis.crackle * 0.8 + (link.static or 0) * 0.25, 0, 1)
  self.snow = self.snow + (s - self.snow) * (k or 0.3)
  -- the scope's wave runs faster when out of lock (the whistle)
  self.phase = self.phase + 0.35 + math.max(u - 1, 0) * 2.5
end

function UI:status(link)
  if link.off then return link.off_word or 'off air', 4 end
  if link.note then return link.note, 15 end
  if math.abs(self.vis.lock) >= 1 then return '...ksshh', 6 end
  if self.quality > 0.55 then return 'roger', 12 end
  return 'say again?', 9
end

-- signal bars at the top right, the status word under them
function UI:draw_meter(link)
  local bars = math.floor(self.quality * 5 + 0.5)
  for i = 1, 5 do
    local x = 104 + (i - 1) * 5
    local h = 1 + i * 2
    screen.level(i <= bars and 12 or 2)
    screen.rect(x, 10 - h, 3, h)
    screen.fill()
  end
  local word, lvl = self:status(link)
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

function UI:draw_dial(link)
  local b, r, y = link.off, link.range, UI.DIAL_Y
  local X0, X1 = UI.DIAL_X0, UI.DIAL_X1
  -- the receiver's lock window: where the needle has to be to hear anything clean
  local fc = link.fc
  local x0, x1 = math.max(self:dial_x(fc * 0.5, r), X0), math.min(self:dial_x(fc * 1.5, r), X1)
  if x1 > x0 then
    screen.level(b and 1 or 2)
    screen.rect(x0, y - 6, x1 - x0, 9)
    screen.fill()
    local xc = self:dial_x(fc, r)
    if xc >= X0 and xc <= X1 then
      screen.level(b and 2 or 5)
      screen.move(xc, y - 6)
      screen.line(xc, y + 3)
      screen.stroke()
    end
  end
  -- scale
  screen.level(b and 3 or 6)
  screen.move(X0, y)
  screen.line(X1, y)
  screen.stroke()
  for _, hz in ipairs(MINOR[r]) do
    local x = math.floor(self:dial_x(hz, r)) + 0.5
    screen.move(x, y)
    screen.line(x, y - 2)
    screen.stroke()
  end
  for _, m in ipairs(MAJOR[r]) do
    local x = math.floor(self:dial_x(m[1], r)) + 0.5
    screen.level(b and 3 or 8)
    screen.move(x, y)
    screen.line(x, y - 4)
    screen.stroke()
    screen.level(b and 2 or 4)
    screen.move(x, y - 6)
    screen.text_center(m[2])
  end
  -- needle: the carrier, wobbling with the playing; an arrow when it's off the scale
  local nx = self.needle or X0
  screen.level(b and 5 or 15)
  if nx < X0 or nx > X1 then
    local ex = nx < X0 and X0 - 3 or X1 + 3
    local dx = nx < X0 and 2 or -2
    screen.move(ex, y - 3)
    screen.line(ex + dx, y - 5)
    screen.line(ex + dx, y - 1)
    screen.close()
    screen.fill()
  else
    screen.move(math.floor(nx) + 0.5, y - 9)
    screen.line(math.floor(nx) + 0.5, y + 4)
    screen.stroke()
  end
end

-- the received signal: a calm wave when locked, rough with static, a zig-zag whistle out of lock
function UI:draw_scope(link)
  local b, y0, snow = link.off, UI.SCOPE_Y, self.snow
  -- the wet level in dB: -54 dBFS rests at a faint ripple, -6 dBFS fills the band (a linear
  -- scale left real instruments, around 0.05, as a flat line)
  local db = 20 * math.log(math.max(self.vis.level, 1e-6), 10)
  local amp = b and 0 or 0.5 + util.clamp((db + 54) / 48, 0, 1) * 4.5
  local whistle = not b and math.abs(self.vis.lock) >= 1
  screen.level(b and 2 or (whistle and 7 or 10))
  for x = 0, W - 1, 2 do
    local y
    if whistle then
      y = y0 + ((x // 2) % 2 == 0 and -1 or 1) * (2 + snow * 2)
    else
      y = y0 + math.sin(x * 0.18 + self.phase) * amp
    end
    y = util.clamp(y + (math.random() * 2 - 1) * snow * 4, y0 - 6, y0 + 6)
    if x == 0 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
  -- snow: static as stray pixels
  for i = 1, math.floor(snow * 40) do
    screen.level(math.random(2, 8))
    screen.pixel(math.random(0, W - 1), math.random(y0 - 6, y0 + 6))
    screen.fill()
  end
end

return UI
