# wilco

An FM modulator/demodulator for norns. Your signal becomes the frequency modulation of a carrier, and a PLL receiver tries to decode it. Get the two to agree and you hear your sound through a lo-fi radio link. Push them apart and the link breaks into crackle, pops, dropouts, squeals and heterodyne whistles.

![wilco display](wilco.png)

It's an homage to the signal flow of the Fairfield Circuitry _Roger That_ (a pedal with a JFET preamp and two CD4046 PLLs), rebuilt in SuperCollider. It isn't a circuit model, and it has no affiliation with Fairfield.

```txt
in ─ preamp (DRIVE) ─┬─ VCO (TUNE + T) ~~ carrier ~~> PLL receiver (SHIFT) ─ loop filter ─ invert ─ voice filter (F) ─ WET ─┐
                     └──────────────────────────────────────────────────────────────────────────────────────── DRY ─┴─ out
```

## Install

Copy this folder to `dust/code/wilco/`, then:

1. Run **SYSTEM > RESTART** once, so SuperCollider compiles `lib/Engine_Wilco.sc`.
2. Select `wilco` from the script list.

wilco mutes the system **monitor** level while it runs, because the engine supplies the dry signal itself (for DRY and bypass). Your previous monitor level comes back when you leave the script.

## Controls

|         |                                                       |
| ------- | ----------------------------------------------------- |
| E1      | TUNE, the big knob, in fine steps (spin it for speed) |
| E2 / E3 | the two lit controls                                  |
| K2      | next page: SHIFT·DRIVE / WET·DRY / RANGE·FILTER       |
| K3      | footswitch: bypass                                    |

## The screen

- **Dial:** the needle is the carrier, so it wobbles as you play. The shaded window is the receiver's lock range, set by SHIFT. You hear your signal clearly with the needle inside the window. At the window's edges you get crackle. Outside it, you get whistles.
- **Signal bars and status:** _roger_ (clean lock), _say again?_ (losing it), _...ksshh_ (no lock), _off air_ (bypassed). The status shows TUNE's frequency while you turn E1.
- **Scope:** a calm wave when locked. Static makes it rough, and it turns into a zig-zag when the receiver whistles.
- **Panel:** the five knobs, the R and F switches, and the LED.

## Params

**WILCO**: these mirror the pedal's panel.

- **tune:** the carrier frequency, 700 Hz–11 kHz in range 1 and 40 Hz–20 kHz in range 2. It's the radio dial. Small moves change a lot near the edge of the lock window.
- **shift:** the receiver's centre frequency, 700 Hz–11 kHz. The lock range is ±50 % around it. A higher SHIFT also tracks faster, so it brightens the decoded sound, which is why it "sometimes acts as a filter". TUNE and SHIFT work almost as one control: what matters is how far apart they are.
- **drive:** preamp gain, from clean to dirty. More drive means more FM deviation, so the decoded signal hits the edges of the lock range: more artifacts. It feeds the dry signal too. The output gets half the gain back, so the level still rises with drive.
- **wet:** the decoded signal's level. The wet path is phase-inverted, as on the pedal.
- **dry:** the preamp signal's level. Because the wet path is inverted, adding dry to a clean lock cancels the original signal and leaves mostly the distortion artifacts.
- **range (R):** _1 normal_ or _2 extended_. Extended reaches low carriers (squealing, audible ripple) and moves where the lock window sits on the dial.
- **voice filter (F):** a 300 Hz–3 kHz band-pass on the wet signal. Mixed with dry, it becomes a mid scoop.

**T INPUT**: the pedal's CV jack on TUNE, summed with the knob.

- **T source:** _off_, _lfo_ (a triangle), _envelope_ (your playing level), or _crow in 1_ (±5 V).
- **T depth:** how far the source moves TUNE, ±100 % of the knob.
- **T lfo rate:** the LFO's speed.

**INSIDE**: the trims you'd find in the box, plus norns extras.

- **static:** RF interference: hiss, and random pops. Pops get much more frequent near the edge of lock, even at 0.
- **carrier leak:** how much of the comparator's carrier ripple gets through the loop filter. It's a thin whine, louder with low carriers.
- **spread:** offsets the two sides' receivers, for _wide_ and _mono > wide_.
- **volume:** output level; 0 dB is unity.
- **field:** how the two inputs and outputs are used.
  - _mono_: sums L+R into one link, with the same result on both outputs (like the pedal).
  - _wide_ (default): L and R go through a link each. Best for stereo sources.
  - _mono > wide_: sums L+R into both links. One guitar, in either jack, comes out stereo. While both sides are locked and clean they sound nearly the same. The width comes when each side starts losing lock in its own way.

  In both mono modes, bypass sends the dry sum to both outputs. In _wide_ it passes L and R straight through.

- **dry monitor:** _muted_ (default) or _system level_. The norns input monitor sends the dry input straight to the outputs, beside the engine. wilco mutes it while it runs and restores your MIX setting on exit.
- **bypass**.

**FX SENDS**: these appear only when the [fx mod](https://splines.cc/guides/fx/) is installed and enabled.

- **send a** / **send b:** how much of wilco's output goes to the effects in the fx mod's _send a_ and _send b_ slots. The sends take the final output, after volume.

Your settings are saved when you leave the script (or put norns to sleep) and restored the next time you load it. Bypass always starts off. Only the script's own settings are kept: norns' reverb, compressor and mix stay as you left them. This session file is separate from your presets: save and load PSETs from PARAMS as usual. Every param can be MIDI-mapped with PMAP.

## Tips

- Start with TUNE and SHIFT together (the defaults), then nudge TUNE until the status flickers between _roger_ and _say again?_. That's where the crackle lives.
- Turn up DRIVE to make your playing dynamics push it in and out of lock.
- A slow T LFO with a small depth is a radio drifting off station.
- WET and DRY together, voice filter on: a scooped, hollow broadcast.

## As an effect in other scripts

wilco is also an effect for the [fx mod](https://splines.cc/guides/fx/), so you can put the radio link on any script that uses a SuperCollider engine (or nb voices).

1. Install the fx mod in `dust/code/fx`: sixolet's original, the sonocircuit fork, or vehka's rack (`v2` branch). On the rack, wilco is a native unit: place it from the rack page or its **slot**, like any other effect.
2. In **SYSTEM > MODS**, enable **fx** and **wilco**, then **SYSTEM > RESTART**.
3. Load any script. In PARAMS, open the **fx wilco** group and set **slot**:
   - **insert**: processes the script's whole output, and **dry/wet** appears.
   - **send a** / **send b**: processes only what the script sends to that bus. The return is added to the dry sound.

For quick access, open **SYSTEM > MODS > WILCO** while a script runs. It has the script's radio dial, signal meter and scope, live: the needle follows the effect's carrier and the meter its lock, as long as the effect is in a slot and the page is open. **E2** picks a control (SLOT, TUNE, SHIFT, DRIVE, WET, DRY, MIX, RANGE, FILTER), **E3** changes it, **K3** flips the voice filter, and **K2** goes back. With the slot at _none_ the page reads _off air_. It edits the same params as the PARAMS group, so PSETs and MIDI mapping still work.

The group has every control above except bypass, the dry monitor and the sends. T source offers _off_, _lfo_ and _envelope_: crow belongs to the host script. The effect's settings are saved in the host script's PSETs, but they aren't restored when a script starts. Each script load starts with the defaults and the slot at _none_.

Without the fx mod nothing changes: the wilco script works as before, and the mod stays off.
