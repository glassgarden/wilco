# AGENTS.md: wilco

A norns script with a custom SuperCollider engine: an **FM modulator/demodulator**, after the signal
flow of the Fairfield Circuitry _Roger That_ pedal. Audio in → JFET-ish preamp → VCO (FM carrier) →
PLL receiver → inverted wet + dry → out, stereo, with an animated radio-dial screen. It is also an
fx mod effect (insert / send a / send b), built the same way as the sibling project `../shallows`.

The name is deliberately not "Roger That": it's an homage, not the product ("wilco" = "will comply",
the radio reply). Keep Fairfield's name only in the README credit.

## Status (2026-12-17)

- Runs on the user's norns shield (vehka/fx rack), script and MODS page (live telemetry) both
  confirmed working. The user tests by ear and reports; tune from their notes.
- CPU: as a rack insert with no script, the first version showed ~26 % in the norns monitor (scsynth
  ~16 % in top). The DSP was then cut by ~45 % (see "CPU" below); not yet re-measured on the device.

## Files

```
wilco.lua               entry: radio-dial UI, enc/key, polls, animation clock, crow T, cleanup
lib/wilco_engine.lua    params (specs, formatters, actions → engine), panel table, monitor + crow helpers
lib/Engine_Wilco.sc     Engine_Wilco : CroneEngine; *channel (one radio link), *rf (the whole pedal, shared); SynthDef \wilco_rf
lib/FxWilco.sc          the fx mod effect (\fxWilco v1 plugin, duck-typed; native \wilco unit on the vehka rack)
lib/mod.lua             the fx mod effect's Lua side: the "fx wilco" group (DECL table shared by v1 and rack)
lib/wilco_ui.lua        the dial, signal meter/status and scope: shared by the script and the MODS page
lib/mod_menu.lua        SYSTEM > MODS > WILCO page (the same dial, live from telemetry, + knobs)
test/run_tests.sh       offline suite (see Testing)
```

Install on the device: copy the folder to `dust/code/wilco/`. **SYSTEM > RESTART** only when a
`.sc` changes.

## Source of truth for the design

The spec sheet: <https://cdn.shopify.com/s/files/1/0234/8231/files/RF-specs.pdf> (`pdftotext -layout`;
2 pages of controls/notes; page 3 is safety boilerplate, **no schematic**). The PCB photo the user
supplied shows IC5/IC6 = CD4046BE (PLL ×2: modulator VCO + demodulator), IC2/IC4 = dual
comparators/op-amps, IC1/IC3 op-amps, Q1 (JFET preamp), VR1–VR5 (SHIFT, DRIVE, WET, DRY, TUNE),
TR1 trimmer, SW1/SW2 = R/F. Everything below is a behavioural reading of the manual, not a circuit
trace.

| Manual says                                                                 | Here                                                                                                 |
| --------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| JFET pre-amp; DRIVE = input level, clean to dirty, affects wet and dry       | gain 0..+36 dB into `tanh(x·g + 0.25) − tanh(0.25)` (normalised to unity small-signal slope); output gets `g^−0.5` makeup |
| TUNE: "like the dial on your receiver", widest, most non-linear, finest       | carrier `f1 = f0·(1 + 0.45·pre)` (linear VCO, clipped 5 Hz..30 kHz); `f0` exp over the range; param quantum 0.001 |
| R: range 1 normal / 2 extended                                               | 700 Hz–11 kHz / 40 Hz–20 kHz                                                                         |
| SHIFT: accuracy of tracking, sometimes a filter, near-same control as TUNE   | receiver centre `fc` 700 Hz–11 kHz; lock half-range `K = 0.5·fc`; tracking pole `0.7·fc`; loop LPF `0.8·fc` (so SHIFT also sets bandwidth) |
| T: CV summed with TUNE                                                       | `t_src` off/lfo/envelope/crow in 1 × `t_depth`, added in knob units before the exp map               |
| wet path intentionally out of phase; dry cancels the original                | wet × −1; wet/dry taper `(k·1.25)²` (unity at 0.8)                                                   |
| F: voice filter ~300 Hz–3 kHz on wet                                          | HPF 300 + LPF 3k (12 dB/oct each), no makeup, crossfaded                                             |
| noise, pop, crackle, squeal; RFI/EMI approximator                            | `static` (phase noise + pops), lock-edge pops always, out-of-lock beat, `leak` (carrier ripple)      |
| (extra)                                                                      | `field` mono / wide / mono > wide (option order PSET-stable, append only), `spread`, `volume`, `bypass`, fx sends, dry monitor |

### The receiver model (`*channel`)

SuperCollider can't close a one-sample feedback loop (LocalIn is a block late), so the PLL is
feed-forward, using the linearised first-order loop:

- `u = (f1 − fc)/K`; `ul = OnePole(u)` (the loop's tracking response); `locked = clip(ul, ±1)`.
- XOR phase comparator in cycles: `e = 0.25 + locked/4 + slip + hiss + pop`; duty `w = 1 − |1 − 2·wrap(e)|`;
  demod `v = 2w − 1` (= `locked` in lock: linear in the middle, folding at the edges).
- Out of lock: `slip = Phasor((ul − locked)·K)`, the phase slipping at the beat frequency → whistles.
- Pops: `Dust.kr` triggers a full ±1-cycle phase ramp (`EnvGen.ar`) of 0.2–1.8 ms (invisible once done:
  the comparator is periodic). Rate `edge²·40 + static·(1 + edge·300)`, `edge` = how close `|ul|` is to 1
  (from `A2K`). Pops start on a control block (1.3 ms), hidden by their length.
- Hiss: `LFNoise1.ar(fc) · static² · 0.025`.
- Ripple: the comparator's pulse at 2·f1 by its fundamental, `4/π·sin(π·duty) = 4/π·cos(π/2·v)`, as a
  `SinOsc` (the loop LPF removes the rest), times `leak²`.
- Then the loop LPF (`min(0.8·fc, 9 kHz)`) and LeakDC.

### CPU

`*channel` runs twice per synth (both sides, even in mono: SC can't skip a branch). Measured with
NRT on the desktop (16 instances × 60 s, guitar-ish input, static 0.3): 6.0 s → 3.3 s. Relative
UGen costs from a micro-benchmark (ms per copy per 30 s): `Pulse.ar` 8.6, `EnvGen.ar`+`Dust.ar` 8.1,
`Amplitude.kr` on audio 4.6, `LPF.ar` with an audio-rate cutoff 4.6, `OnePole.ar` 3.9, `HPF`/`LPF` 3.6,
`tanh` 3.5, `Dust.ar` 3.5, `Phasor` 2.8, `LeakDC` 2.7, `LFPulse` 2.7, `SinOsc` 2.5, `WhiteNoise` 2.6,
an audio-rate binary op ~1; control-rate UGens ~0.1. What was done: ripple `Pulse` → `SinOsc`
fundamental; pops decided at control rate; voice filter 4 → 2 filters; the redundant 9 kHz LPF
dropped; white noise + LPF → `LFNoise1`; maths merged into `madd`/`Sum4` with control-rate gains (the
wet inversion folded into the wet gain); the effect passes no bypass (`*rf` skips that mix when
`bypass` is nil); the screens' level is one sample per block (`A2K`) through `LagUD`, not
`Amplitude.kr`. Tried and dropped: folding the pops into the beat phasor (no measurable gain, and it
fixed the pop length). Traps: `Dust` impulses have random heights (use `trig > 0` if the height
matters); keep the audio-rate graph small when adding anything per channel.

Polls (Lua polls them at 30 Hz): `wilco_carrier` (left f1, Hz), `wilco_lock` (left `ul`; |x| < 1 = in
lock), `wilco_crackle` (pop activity 0..1), `wilco_level` (left wet amplitude).

**Engine units = param units.** Every engine control takes the Lua param's own value (knobs 0..1,
options 1-based, volume in dB), so the script, the v1 fx mod and the rack all send values unconverted.
The rack's param IDs are its default `fx_wilco_<id>` with `id` = the engine control; v1 uses the same
IDs. Keep it that way: it's why there's no conversion layer (unlike shallows' `volume_db`/`time_ms` keys).

## fx mod effect

Same architecture as shallows (read `../shallows/AGENTS.md` "fx mod effect" for the reasons):
no FxBase subclass, `\FxSetup.asClass`/`\FxUnit.asClass` lookups only, v1 fork-vs-original slot
handling, `script_post_init` hook `fx wilco post init` (sorts after `_fx mod post init`), rack via
`Fx.register` with a native `\wilco` unit. The group has 17 params (slot, slot dry/wet, 15 controls).
The effect's T source has no crow option (the host script owns crow). MODS page K3 flips the voice filter.

**Live MODS page.** Both effect defs carry `FxWilco.tele`: `SendReply.kr(Impulse.kr(25) · (tele > 0),
'/wilco_tele', [carrier, lock, crackle, level])`. `FxWilco.relay` (an OSCFunc added with `StartUp.add`
when a framework is found) forwards each reply to matron (127.0.0.1:10111) as `/fx_wilco/tele`, like
the rack's `/fx/meter`. The page's `init` calls `menu.telemetry(true)` (set by `lib/mod.lua`: rack →
`core.set('wilco', 'tele', 1)`, v1 → `/fx_wilco/set tele 1`) and chains `osc.event` (it belongs to the
script: chain, re-check on each input, restore on `deinit` only if still ours). Every reading ticks the
shared UI and redraws, so there's no timer. No reading for 0.5 s → on input, the page "settles" on what
TUNE and SHIFT imply (`snap` tick). `deinit` sends `tele 0`. `tele` is not a Lua param. In
`addSynthdefs` (an instance method) it's `this.class.tele`: `this.tele` broke the v1 def once.

## UI

- E1 = TUNE (always). E2/E3 = lit pair; K2 cycles pages SHIFT·DRIVE / WET·DRY / RANGE·FILTER; K3 = bypass.
- Dial (log scale of the current range): needle = polled carrier (smoothed ×0.5/frame), off-scale →
  arrow; shaded window = left receiver's lock range (`shift − spread·0.1` in the stereo modes).
- Status word: TUNE Hz for 1.5 s after E1, else `...ksshh` (|lock| ≥ 1), `roger` (quality > 0.55),
  `say again?`; `off air` bypassed. Signal bars = smoothed quality `(1 − u²)(1 − 0.6·crackle)`.
- Scope band: sine with amplitude from level; zig-zag when out of lock; jitter + snow pixels from `snow`.
- Rendering: `clock.run` at 30 fps → `tick()` + global `redraw()`.

## Lessons carried over from shallows (don't regress)

1. Mute the system input monitor with `audio.level_monitor(0)` from the `wilco_monitor` action; restore
   in `cleanup()` from `params:get('monitor_level')`. Never `params:set('monitor_level')`.
2. Always draw circles with the local `circle()` helper (cairo joins the pen to the arc).
3. Mono sources in one jack: bypass and the field must route the same way (mono modes send the sum to both).
4. Never ship a `.sc` stub here (the test stub is `.sc.stub`); never name optional classes in a `.sc`.
5. No engine commands from `cleanup()`. Crow input is released there (`mode('none')`).
6. `controlspec.new(min, max, warp, step, default, units, quantum)`: the 4th arg rounds the *output*;
   the per-detent step is `quantum` (7th). That bit TUNE once here.

## Testing

```bash
FX_RACK=../fx-vehka-v2 test/run_tests.sh [path/to/norns-checkout] [tag]   # defaults: ../norns, v2.9.4
```

1. `luac -p`; `harness.lua` against the real paramset (bangs, raw engine values, E1 fine step and full
   sweeps, pages, crow stream/scale/clamp/release, 600 clock frames, session round-trip with bypass
   forced off, monitor mute/restore).
2. `mod_harness.lua` (against `../fx`, sixolet-style) and `mod_rack_harness.lua` (vehka rack): group
   counts, raw values on the wire, the MODS page. `menu_*.png` previews.
3. `frame.lua` + `raster.py` → `locked/edge/nolock/tuning/extended/bypass.png`.
4. NRT renders (`render.scd`, a plucked 110 Hz saw; third output = dry reference; `analyze.py` per
   segment). Expected (wide, both inputs): locked corr(L,dry) ≈ −0.86 (inverted, clean); edge and
   no-lock corr ≈ 0 (artifacts / whistle, centroid ~3 kHz); voice centroid ~950 Hz; bypass corr 1.0.
   Mono with the left input only: LRcorr 1.0 and equal RMS; mono > wide: both sides sound. send A at
   1 doubles RMS (0.044 → 0.087).
5. `fx.scd` against both v1 frameworks (nodes/groups per slot, /set, /slot none); `fx_rack.scd`: native
   unit, clean render, volume −6 dB halves RMS exactly (0.124 → 0.062).

Environment: local Lua is 5.5 (harnesses shim `math.pow`); Python deps through `uv run --with`.
Target stable 260102 / v2.9.4. The noseda skill (`.claude/skills/noseda`) holds the norns conventions.
