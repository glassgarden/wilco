// usage: sclang -l lang.yaml render.scd <outdir> [stereo 1|2|3] [both|left] [out-name] [send-a level]
// NRT-renders a plucked 110 Hz saw (a guitar stand-in) through \wilco_rf to <outdir>/<out-name>,
// stepping through the scenarios that analyze.py reports per segment:
//   0-2 s default (tune = shift: locked)      2-4 s tune 0.6 (edge of lock)
//   4-6 s tune 0.85 (out of lock: whistles)    6-8 s tune back, drive 1
//   8-9 s voice filter on                      9-10 s bypass
// send A is pointed at the main output, so a level of 1 should double the output RMS
var dir = thisProcess.argv[0];
var mode = (thisProcess.argv[1] ? "2").asInteger;
var feed = thisProcess.argv[2] ? "both";
var name = thisProcess.argv[3] ? "out.wav";
var sendA = (thisProcess.argv[4] ? "0").asFloat;
var def = Engine_Wilco.synthDef;
var src = SynthDef(\src, { arg out = 10, right = 1;
	var env = Decay2.ar(Impulse.ar(2.0), 0.005, 0.4);
	var sig = LPF.ar(Saw.ar(110), 2500) * (0.05 + (env * 0.3));
	Out.ar(out, [sig, sig * right]);
	Out.ar(2, sig); // the dry source on the third output, for analyze.py
});
var score, opts;
def.writeDefFile(dir); src.writeDefFile(dir);
score = Score([
	[0.0, ['/d_load', dir +/+ "wilco_rf.scsyndef"]],
	[0.0, ['/d_load', dir +/+ "src.scsyndef"]],
	[0.01, ['/s_new', \src, 1000, 0, 0, \out, 10, \right, if(feed == "left") { 0 } { 1 }]],
	[0.01, ['/s_new', \wilco_rf, 1001, 3, 1000, \inL, 10, \inR, 11, \out, 0,
		\stereo, mode, \sendABus, 0, \sendA, sendA]],
	[2.0, ['/n_set', 1001, \tune, 0.6]],
	[4.0, ['/n_set', 1001, \tune, 0.85]],
	[6.0, ['/n_set', 1001, \tune, 0.5, \drive, 1]],
	[8.0, ['/n_set', 1001, \filter, 2]],
	[9.0, ['/n_set', 1001, \bypass, 1]],
	[10.0, ['/c_get', 0]]
]);
opts = ServerOptions.new.numOutputBusChannels_(3).numInputBusChannels_(2).sampleRate_(48000);
score.recordNRT(dir +/+ "score.osc", dir +/+ name, nil, 48000, "WAV", "float", opts, "", 10,
	{ "RENDER DONE".postln; 0.exit });
