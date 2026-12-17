# per-segment report for test/render.scd output: channels L, R, dry source
import sys, numpy as np, soundfile as sf
x, sr = sf.read(sys.argv[1])
print(sr, x.shape, 'nan', np.isnan(x).any(), 'peak', np.abs(x[:, :2]).max().round(3))
def centroid(s):
    m = np.abs(np.fft.rfft(s * np.hanning(len(s)))); f = np.fft.rfftfreq(len(s), 1 / sr)
    return (m * f).sum() / max(m.sum(), 1e-12)
segs = [('locked', 0.3, 2), ('edge', 2.3, 4), ('no lock', 4.3, 6), ('drive', 6.3, 8), ('voice', 8.2, 9), ('bypass', 9.2, 10)]
for name, t0, t1 in segs:
    s = x[int(t0 * sr):int(t1 * sr)]
    rms = np.sqrt((s[:, :2] ** 2).mean(0))
    corr = np.corrcoef(s[:, 0], s[:, 2])[0, 1] if s[:, 0].std() > 0 else 0
    lr = np.corrcoef(s[:, 0], s[:, 1])[0, 1] if s[:, 1].std() > 0 else 0
    print(f'{name:8s} rms {rms.round(3)} corr(L,dry) {corr:+.2f} LRcorr {lr:+.2f} centroid {centroid(s[:, 0]):.0f} Hz')
