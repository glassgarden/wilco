// Engine_Wilco
// an FM modulator/demodulator, after the signal flow of a two-PLL "radio link" pedal:
//
//   in -> JFET preamp (DRIVE) -+-> VCO (TUNE + T) ~~ carrier ~~> PLL receiver (SHIFT) -> loop filter
//                              |                                     -> invert -> voice filter (F) -> WET -+
//                              +------------------------------------------------------------------ DRY ---+-> out
//
// The receiver is a behavioural model of a CD4046-style PLL with an XOR phase comparator, run
// feed-forward (SuperCollider can't close a one-sample feedback loop), see *channel:
//   in lock:   the phase error follows the frequency offset through the loop's first-order
//              response; the XOR comparator turns it into the demodulated audio (linear in the
//              middle of the range, folding at the edges)
//   no lock:   the part of the offset outside the lock range slips the phase at the beat
//              frequency: whistles and squeals, like tuning between stations
//   ripple:    the comparator's square at twice the carrier leaks through the loop filter
//   static:    phase noise, and random full-cycle phase slips (pops) that get much more frequent
//              near the edge of lock
//
// All controls take the values of the Lua params as they are (knobs 0..1, options 1-based,
// volume in dB), so the script, the v1 fx mod and the fx rack can all send them unconverted.
//
// commands:
//   tune f      0..1, the carrier: 700 Hz..11 kHz (range 1) or 40 Hz..20 kHz (range 2), exponential
//   shift f     0..1, the receiver's centre: 700 Hz..11 kHz; lock range is +-50 % of it
//   drive f     0..1, preamp gain 0..+36 dB into an asymmetric soft clip (feeds wet and dry);
//               the output gets half of that back as makeup, so DRIVE is +18 dB at most
//   wet f       0..1, wet level (audio taper, unity at 0.8); the wet path is phase-inverted
//   dry f       0..1, dry level (same taper)
//   range i     1 normal, 2 extended
//   filter i    1 off, 2 voice filter (300 Hz..3 kHz) on the wet signal
//   t_src i     T input source: 1 off, 2 lfo, 3 envelope, 4 external (the cv command)
//   t_depth f   -1..1, how far the T source moves TUNE (in knob units)
//   t_rate f    lfo rate in Hz
//   cv f        external CV for T, -1..1 (the script sends crow input 1 here)
//   static f    0..1, RF interference: hiss and pops
//   leak f      0..1, carrier ripple through the loop filter
//   spread f    0..1, receiver offset between the two sides (wide and mono > wide)
//   volume f    output level in dB
//   stereo i    1 mono (L+R, one link, same on both outs), 2 wide (L and R, a link each),
//               3 mono > wide (L+R into two links: one guitar, stereo out)
//   bypass i    0/1, short crossfade to the untouched input
//   send_a f, send_b f   0..1 to the fx mod's ~sendA / ~sendB (post-volume, includes bypass)
//
// polls: wilco_carrier (left carrier in Hz, with its modulation), wilco_lock (left receiver's
//        normalised offset: |x| < 1 is in lock), wilco_crackle (pop activity 0..1),
//        wilco_level (left wet level 0..1)

Engine_Wilco : CroneEngine {
	var synth;
	var buses;
	var sinkBus; // owned fallback for the sends when the fx mod isn't there

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	// one radio link: preamp output in, (wet:, carrier:, lock:, pops:) out.
	// CPU: this runs twice per synth on a Pi, so the audio-rate graph is kept small: merged
	// multiply-adds, control-rate pops, a sine for the ripple (see the notes in AGENTS.md).
	*channel { arg pre, tuneK, shiftK, range, static, leak;
		var sr = SampleRate.ir;
		var lo = Select.kr(range, [700, 40]), hi = Select.kr(range, [11000, 20000]);
		var f0 = lo * ((hi / lo) ** tuneK.clip(0, 1));
		// the modulator: a linear VCO (4046-style) that stops at a floor when driven below zero
		var f1 = pre.madd(f0 * 0.45, f0).clip(5, 30000);
		// the receiver: centre, lock range (VCO span) and tracking bandwidth all follow SHIFT
		var fc = 700 * ((11000 / 700) ** shiftK.clip(0, 1));
		var k = fc * 0.5, invK = k.reciprocal;
		var u = f1.madd(invK, fc.neg * invK);               // (f1 - fc) / k; |u| <= 1 is lockable
		var ul = OnePole.ar(u, exp(-2pi * fc * 0.7 / sr));  // the loop's tracking response
		var locked = ul.clip(-1, 1);
		// static: phase noise, plus pops (one full cycle of phase slip in under 2 ms), more and
		// more of them towards the edge of lock. The pops are decided at control rate: they start
		// on a 1.3 ms block, which their own length hides.
		var edge = ((A2K.kr(ul).abs - 0.6) * 2.5).clip(0, 1);
		var trig = Dust.kr((edge.squared * 40) + (static * (1 + (edge * 300))));
		var pop = EnvGen.ar(Env([0, 0, 1], [0, 1]), trig,
			levelScale: TRand.kr(-1, 1, trig).sign, timeScale: TRand.kr(0.0002, 0.0018, trig));
		var slip = Phasor.ar(0, (ul - locked) * (k / sr), 0, 1); // beat outside the lock range
		var hiss = LFNoise1.ar(fc, static.squared * 0.025);
		// XOR phase comparator, in cycles (0.25 is the centre of lock); v = 2 * duty - 1
		var e = Sum4(locked.madd(0.25, 0.25), slip, hiss, pop);
		var v = (1 - (2 * e.wrap(0, 1))).abs.madd(-2, 1);
		// ripple: the comparator's square at twice the carrier, by its fundamental (the loop
		// filter takes the rest): 4/pi sin(pi * duty) = 4/pi cos(pi/2 * v)
		var ripple = SinOsc.ar((2 * f1).min(19000), 0, (v * 0.5pi).cos * (leak.squared * 4 / pi), v);
		var demod = LeakDC.ar(LPF.ar(ripple, (fc * 0.8).min(9000)));
		^(wet: demod, carrier: f1, lock: ul, pops: trig)
	}

	// the whole pedal, shared by this engine and the fx mod effect (FxWilco). It makes its own
	// named controls (see the commands above, minus bypass and the sends); the caller gives the
	// raw inputs and bypass (smoothed; nil for none, as the effect has) and gets back
	// (out: stereo array, carrier:, lock:, crackle:, level:).
	*rf { arg rawL, rawR, bypass;
		var tune = \tune.kr(0.5), shift = \shift.kr(0.5), drive = \drive.kr(0.3);
		var wet = \wet.kr(0.8), dry = \dry.kr(0), range = \range.kr(1), filter = \filter.kr(1);
		var tSrc = \t_src.kr(1), tDepth = \t_depth.kr(0.1), tRate = \t_rate.kr(0.5), cv = \cv.kr(0);
		var static = \static.kr(0.1), leak = \leak.kr(0.15), spread = \spread.kr(0.15);
		var volume = \volume.kr(0), stereo = \stereo.kr(2);

		var mode = stereo.round - 1;                       // 0 mono, 1 wide, 2 mono > wide
		var sep = BinaryOpUGen('==', mode, 1).lag(0.05);   // inputs kept separate (wide)
		var indep = (mode > 0).lag(0.05);                  // a link of its own on the right
		var sum = rawL + rawR;
		var srcs = [(rawL - sum).madd(sep, sum), (rawR - sum).madd(sep, sum)];

		// the T input, summed with TUNE in knob units
		var env = ((Amplitude.kr(sum, 0.01, 0.2).max(1e-6).ampdb + 54) / 48).clip(0, 1);
		var tSig = Select.kr((tSrc.round - 1).clip(0, 3), [DC.kr(0), LFTri.kr(tRate), env, cv.lag(0.01)]);
		var tuneK = tune.lag(0.03) + (tDepth.lag(0.05) * tSig);
		var shiftK = shift.lag(0.03);
		var rangeK = (range.round - 1).clip(0, 1);
		var g = (drive.lag(0.05).clip(0, 1) * 36).dbamp, b = 0.25;
		// JFET-ish preamp: unity gain when clean, asymmetric soft clip when pushed
		var norm = (1 - b.tanh.squared).reciprocal;
		var preamp = { arg x; x.madd(g, b).tanh.madd(norm, b.tanh.neg * norm) };
		var taper = { arg kn; (kn.lag(0.05).clip(0, 1) * 1.25).squared };
		// output gains: partial level makeup (DRIVE still gets louder, by half its gain in dB);
		// the wet path is out of phase
		var outG = g.sqrt.reciprocal * volume.lag(0.05).dbamp;
		var dryG = taper.(dry) * outG, wetG = taper.(wet) * outG.neg;
		var voice = filter.round.lag(0.05) - 1;
		var spreadK = spread.lag(0.05) * 0.2 * indep;   // up to 0.2 of the SHIFT knob between the sides

		var links = 2.collect { arg i;
			var pre = LeakDC.ar(preamp.(srcs[i]));
			var side = (i * 2) - 1;                        // L -1, R +1
			var l = this.channel(pre, tuneK, shiftK + (side * spreadK * 0.5), rangeK, static.lag(0.1), leak.lag(0.1));
			var w = l[\wet];
			// voice filter, 12 dB/oct each side (gentler than 2 x 2 poles, so no makeup), crossfaded in
			w = (LPF.ar(HPF.ar(w, 300), 3000) - w).madd(voice, w);
			l[\out] = pre.madd(dryG, w * wetG);
			l
		};
		var outL = links[0][\out];
		var outR = (links[1][\out] - outL).madd(indep, outL);
		var final = [outL, outR];
		var pops = links[0][\pops] + (links[1][\pops] * indep);
		var wetL = links[0][\wet];
		if(bypass.notNil) {
			final = [(outL - srcs[0]).madd(1 - bypass, srcs[0]), (outR - srcs[1]).madd(1 - bypass, srcs[1])];
		};
		^(
			out: final,
			carrier: A2K.kr(links[0][\carrier]),
			lock: A2K.kr(links[0][\lock]),
			crackle: LagUD.kr(Trig1.kr(pops, 0.03), 0, 0.25),
			// the wet level for the screens, from one sample per control block (cheaper than
			// following every sample; the screens draw at 30 fps)
			level: LagUD.kr(A2K.kr(wetL).abs, 0.01, 0.15)
		)
	}

	*synthDef {
		^SynthDef(\wilco_rf, {
			arg inL = 0, inR = 1, out = 0,
			busCarrier = 0, busLock = 1, busCrackle = 2, busLevel = 3,
			bypass = 0, sendABus = 0, sendBBus = 0, sendA = 0, sendB = 0;
			var r = this.rf(In.ar(inL), In.ar(inR), bypass.lag(0.02));
			Out.kr(busCarrier, r[\carrier]);
			Out.kr(busLock, r[\lock]);
			Out.kr(busCrackle, r[\crackle]);
			Out.kr(busLevel, r[\level]);
			Out.ar(out, r[\out]);
			// the final output also feeds the fx mod sends (post-volume, like a pedal into the next one)
			Out.ar(sendABus, r[\out] * sendA.lag(0.05));
			Out.ar(sendBBus, r[\out] * sendB.lag(0.05));
		});
	}

	alloc {
		var sendBusA, sendBusB;
		buses = Array.fill(4, { Bus.control(context.server, 1) });
		// fx mod's global stereo send buses (sixolet/fx makes them at startup, the
		// sonocircuit fork at script_pre_init, before engine load)
		sendBusA = ~sendA;
		sendBusB = ~sendB;
		if(sendBusA.isNil or: { sendBusB.isNil }) {
			sinkBus = Bus.audio(context.server, 2);
			sendBusA = sendBusA ? sinkBus;
			sendBusB = sendBusB ? sinkBus;
			"Engine_Wilco: fx mod send buses not found; sends are silent".postln;
		};
		this.class.synthDef.send(context.server);
		context.server.sync;

		synth = Synth.new(\wilco_rf, [
			\inL, context.in_b[0].index,
			\inR, context.in_b[1].index,
			\out, context.out_b.index,
			\busCarrier, buses[0].index,
			\busLock, buses[1].index,
			\busCrackle, buses[2].index,
			\busLevel, buses[3].index,
			\sendABus, sendBusA.index,
			\sendBBus, sendBusB.index
		], context.xg);

		[
			[\tune, 0, 1], [\shift, 0, 1], [\drive, 0, 1], [\wet, 0, 1], [\dry, 0, 1],
			[\t_depth, -1, 1], [\t_rate, 0.01, 20], [\cv, -1, 1], [\static, 0, 1], [\leak, 0, 1],
			[\spread, 0, 1], [\volume, -60, 12]
		].do { arg spec;
			var name = spec[0], lo = spec[1], hi = spec[2];
			this.addCommand(name, "f", { arg msg; synth.set(name, msg[1].clip(lo, hi)) });
		};
		[[\range, 1, 2], [\filter, 1, 2], [\t_src, 1, 4], [\stereo, 1, 3], [\bypass, 0, 1]].do { arg spec;
			var name = spec[0], lo = spec[1], hi = spec[2];
			this.addCommand(name, "i", { arg msg; synth.set(name, msg[1].clip(lo, hi)) });
		};
		this.addCommand(\send_a, "f", { arg msg; synth.set(\sendA, msg[1].clip(0, 1)) });
		this.addCommand(\send_b, "f", { arg msg; synth.set(\sendB, msg[1].clip(0, 1)) });

		this.addPoll(\wilco_carrier, { buses[0].getSynchronous });
		this.addPoll(\wilco_lock, { buses[1].getSynchronous });
		this.addPoll(\wilco_crackle, { buses[2].getSynchronous });
		this.addPoll(\wilco_level, { buses[3].getSynchronous });
	}

	free {
		if(synth.notNil) { synth.free; synth = nil };
		if(buses.notNil) { buses.do(_.free); buses = nil };
		if(sinkBus.notNil) { sinkBus.free; sinkBus = nil };
	}
}
