// usage: sclang -l lang.yaml fx_rack.scd <outdir>
// FxWilco against the vehka/fx rack (v2 branch) compiled beside it: wilco must be a native
// FxUnit (not a v1 legacy plugin), and its def must run in the rack's wrapper. NRT-renders a
// 440 Hz pulsed tone through it in place on bus 0, full wet and clean (drive 0, spread 0, no
// static, so the level is deterministic), to <outdir>/fx_rack.wav; at 2 s
// volume drops by 6 dB (RMS should halve).
var dir = thisProcess.argv[0];
var fails = 0;
var check = { arg what, ok; ("% %".format(if(ok) { "OK  " } { "FAIL" }, what)).postln; if(ok.not) { fails = fails + 1 } };
var unit = FxUnit.all[\wilco];
var def, src, score, opts;

check.("native unit \\wilco registered", unit.notNil and: { unit.isLegacy.not });
check.("no v1 legacy unit", FxUnit.all[\fx_wilco].isNil);
check.("no auto params from the SC side (Lua declares them)", unit.notNil and: { unit.specs.isEmpty });
def = unit.buildDef;
check.("def builds: " ++ def.name, def.notNil);
check.("telemetry: SendReply in the unit def", def.notNil and: { def.children.any { arg u; u.isKindOf(SendReply) } });
src = SynthDef(\src, { arg out = 0;
	var env = Decay2.ar(Impulse.ar(1.0), 0.01, 0.8);
	var sig = SinOsc.ar(440) * (0.15 + (env * 0.35));
	Out.ar(out, [sig, sig]);
});
def.writeDefFile(dir); src.writeDefFile(dir);
score = Score([
	[0.0, ['/d_load', dir +/+ def.name ++ ".scsyndef"]],
	[0.0, ['/d_load', dir +/+ "src.scsyndef"]],
	[0.01, ['/s_new', \src, 1000, 0, 0, \out, 0]],
	[0.01, ['/s_new', def.name, 1001, 3, 1000, \fx_bus, 0, \fx_mix, 1, \static, 0, \drive, 0, \spread, 0,
		\range, 1, \stereo, 2, \volume, 0]],
	[2.0, ['/n_set', 1001, \volume, -6]],
	[4.0, ['/c_get', 0]]
]);
opts = ServerOptions.new.numOutputBusChannels_(2).numInputBusChannels_(2).sampleRate_(48000);
score.recordNRT(dir +/+ "fx_rack.osc", dir +/+ "fx_rack.wav", nil, 48000, "WAV", "float", opts, "", 4,
	{ "FX CHECKS %".format(if(fails == 0) { "PASSED" } { "FAILED: " ++ fails }).postln; "RENDER DONE".postln; 0.exit });
