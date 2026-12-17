// FxWilco: the radio link as an effect for the norns fx mod, so other scripts can use it as an
// insert or on send a / send b. The Lua side is lib/mod.lua. Three frameworks:
//   vehka/fx (the rack): a native FxUnit named \wilco (*rackField), nothing else below applies
//   sixolet/fx and the sonocircuit fork: the v1 plugin interface, duck-typed (the rest of this class)
//
// norns compiles every .sc under dust/code, enabled mod or not. A class that inherits from
// FxBase, or names FxSetup in its code, would break SuperCollider for everyone who runs the
// wilco script without the fx mod installed. So this class names neither: it looks FxSetup up
// at runtime, registers only if it's there, and implements the plugin interface that FxSetup calls
// (addSynthdefs, listenOSC) itself. handleSlot follows FxBase, for both framework variants:
//   sonocircuit fork: FxSetup.sendGroup, \FxReplacer (inBus/outBus), replacer after the effect
//   sixolet original: ~sendAGroup/~sendBGroup, \replacer (in/out), effect at the head
//
// Telemetry for the SYSTEM > MODS page (lib/mod_menu.lua): while the page is open it sets the
// effect's tele control to 1, and the effect sends its readings (carrier Hz, lock, crackle, level)
// 25 times a second; *relay forwards them to matron as /fx_wilco/tele, like the rack's meters.
// tele is 0 otherwise, so nothing is sent while the page is closed.
//
// The effect never bypasses itself: the fx mod's insert dry/wet does the mixing, and a send's
// return is added to the dry signal already on the main bus. Engine_Wilco's controls take the
// Lua param values as they are, so nothing needs converting here.

FxWilco {
	classvar setup, relay;
	var <syn, <slot, <params, <replacer, <drywet;

	*new {
		^super.new.init;
	}

	init {
		slot = \none;
		drywet = 1;
		params = (tune: 0.5, shift: 0.5, drive: 0.3, wet: 0.8, dry: 0, range: 1, filter: 1,
			t_src: 1, t_depth: 0.1, t_rate: 0.5, static: 0.1, leak: 0.15, spread: 0.15,
			volume: 0, stereo: 2);
	}

	*initClass {
		var rack = \FxUnit.asClass;
		// vehka/fx (the rack): a native unit. Its FxSetup is a v1 shim; don't register there too.
		if(rack.notNil) {
			Class.initClassTree(rack);
			\FxRack.asClass !? { |r| Class.initClassTree(r) };
			rack.register(\wilco, { arg in; this.rackField(in) }, (title: "wilco", tail: 0.1));
			StartUp.add { this.relay };
			^this
		};
		setup = \FxSetup.asClass;
		if(setup.notNil) {
			// FxSetup.initClass resets its plugin list, so it must run before we register
			Class.initClassTree(setup);
			setup.register(this.new);
			StartUp.add { this.relay };
		};
	}

	// the effect's readings, while tele is on
	*tele { arg r;
		SendReply.kr(Impulse.kr(25) * (\tele.kr(0) > 0), '/wilco_tele',
			[r[\carrier], r[\lock], r[\crackle], r[\level]]);
	}

	// server -> matron, for the mods page
	*relay {
		var matron = NetAddr("127.0.0.1", 10111);
		relay.free;
		relay = OSCFunc({ arg msg;
			matron.sendMsg('/fx_wilco/tele', msg[3], msg[4], msg[5], msg[6]);
		}, '/wilco_tele').fix;
	}

	// The rack's unit: it supplies the I/O, dry/wet, bypass and fades
	*rackField { arg in;
		var r = Engine_Wilco.rf(in[0], in[1], 0);
		this.tele(r);
		^r[\out]
	}

	subPath { ^"/fx_wilco" }
	symbol { ^\fxWilco }

	addSynthdefs {
		SynthDef(\fxWilco, { arg inBus, outBus;
			var in = In.ar(inBus, 2);
			var r = Engine_Wilco.rf(in[0], in[1], 0);
			this.class.tele(r); // a class method: this is the plugin instance here
			Out.ar(outBus, r[\out]);
		}).add;
	}

	// the fork has a single send group; the original has one per send
	sendGroup { arg which;
		if(setup.respondsTo(\sendGroup)) { ^setup.sendGroup };
		^if(which == \sendA) { ~sendAGroup } { ~sendBGroup };
	}

	handleSlot { arg newSlot;
		var forked = setup.respondsTo(\sendGroup);
		var group, bus;
		if(newSlot == slot) { ^this };
		// after a script change the fx groups (and our nodes) are already gone: freeing a stale
		// node only posts a FAILURE /n_free line, as it does for FxBase
		if(syn.notNil) { syn.free; syn = nil };
		if(replacer.notNil) { replacer.free; replacer = nil };
		switch(newSlot)
		{ \sendA } { group = this.sendGroup(\sendA); bus = ~sendA }
		{ \sendB } { group = this.sendGroup(\sendB); bus = ~sendB }
		{ \insert } {
			group = setup.insertGroup;
			if(group.notNil) {
				if(forked) {
					syn = Synth.new(this.symbol, [\inBus, Server.default.outputBus, \outBus, setup.wet]
						++ params.asPairs, group, \addToTail);
					replacer = Synth.new(\FxReplacer, [\inBus, setup.wet,
						\outBus, Server.default.outputBus, \drywet, drywet], group, \addToTail);
				} {
					replacer = Synth.new(\replacer, [\in, setup.wet,
						\out, Server.default.outputBus, \drywet, drywet], group, \addToTail);
					syn = Synth.new(this.symbol, [\inBus, Server.default.outputBus, \outBus, setup.wet]
						++ params.asPairs, group, \addToHead);
				};
			};
			group = nil; // done
		};
		if(group.notNil and: { bus.notNil }) {
			syn = Synth.new(this.symbol, [\inBus, bus, \outBus, Server.default.outputBus]
				++ params.asPairs, group);
		};
		slot = newSlot;
		"fx_wilco: slot %\n".postf(slot);
	}

	listenOSC {
		OSCFunc.new({ arg msg;
			this.handleSlot(msg[1].asSymbol);
		}, this.subPath ++ "/slot");

		OSCFunc.new({ arg msg;
			var key = msg[1].asSymbol, value = msg[2].asFloat;
			if(key == \drywet) {
				drywet = value;
				if(replacer.notNil) { replacer.set(\drywet, value) };
			} {
				params[key] = value;
				if(syn.notNil) { syn.set(key, value) };
			};
		}, this.subPath ++ "/set");
	}
}
