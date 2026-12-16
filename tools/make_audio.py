import numpy as np, wave
from scipy.io import wavfile
from scipy import signal
from scipy.signal import savgol_filter
from scipy.interpolate import interp1d

OUT = '/home/claude/windward-horizon/res/assets/audio/'
SRC = '/path/to/original_audio/'

def save(name, x, sr):
    x = np.clip(x, -1, 1)
    wavfile.write(OUT + name, sr, (x * 32767).astype(np.int16))

def norm(x, peak_db=-3.0):
    return x / (np.abs(x).max() + 1e-9) * 10 ** (peak_db / 20)

# ---------- ĐỘNG CƠ: khử Doppler + chuẩn hoá biên độ + loop liền mạch ----------
sr, d = wavfile.read(SRC + 'engine_flyby.wav')
x = d.astype(np.float64) / 2**31
x = x.mean(axis=1)
# 1. theo dõi hài bậc 2 (~145-175Hz) liên tục
win, hop = int(0.25 * sr), int(0.02 * sr)
t_frames, f_frames = [], []
prev = 170.0
for i in range(int(3.0 * sr), int(11.5 * sr), hop):
    seg = x[i:i + win] * np.hanning(win)
    n = 1 << 17
    sp = np.abs(np.fft.rfft(seg, n)); fr = np.fft.rfftfreq(n, 1 / sr)
    m = (fr > prev - 4) & (fr < prev + 4)
    k = np.argmax(sp[m]); idx = np.where(m)[0][k]
    # nội suy parabol
    a, b, c = np.log(sp[idx - 1] + 1e-12), np.log(sp[idx] + 1e-12), np.log(sp[idx + 1] + 1e-12)
    off = 0.5 * (a - c) / (a - 2 * b + c)
    f = fr[idx] + off * (fr[1] - fr[0])
    prev = 0.8 * prev + 0.2 * f
    t_frames.append((i + win / 2) / sr); f_frames.append(f)
t_frames = np.array(t_frames); f_frames = savgol_filter(np.array(f_frames), 51, 2)
print("tracked f: %.1f -> %.1f Hz" % (f_frames[0], f_frames[-1]))

# 2. dải thời gian đủ lớn: 3.8 .. 10.6 s
t0, t1 = 3.8, 10.6
sel = (t_frames >= t0) & (t_frames <= t1)
tt, ff = t_frames[sel], f_frames[sel]
f_target = float(np.median(ff))
# thời gian đầu ra tích luỹ τ(t) = ∫ f/f_target dt
tau = np.concatenate([[0], np.cumsum(0.5 * (ff[1:] + ff[:-1]) / f_target * np.diff(tt))])
tau_to_t = interp1d(tau, tt, kind='linear')
out_len = tau[-1]
n_out = int(out_len * sr)
tau_grid = np.arange(n_out) / sr
src_pos = tau_to_t(np.clip(tau_grid, 0, tau[-1])) * sr
flat = np.interp(src_pos, np.arange(len(x)), x)
# 3. chuẩn hoá biên độ (loại bỏ tiếng to dần/nhỏ dần do máy bay lại gần/xa)
env = np.sqrt(signal.sosfiltfilt(signal.butter(2, 3.0, 'low', fs=sr, output='sos'), flat ** 2) + 1e-10)
flat = flat / np.maximum(env, env.max() * 0.08)
flat = norm(flat)
# bỏ rung trầm < 28Hz
flat = signal.sosfilt(signal.butter(2, 28, 'high', fs=sr, output='sos'), flat)
print("flattened length %.2fs, base f=%.1fHz" % (out_len, f_target))

# 4. loop liền mạch: tìm điểm nối có tương quan chéo cao nhất rồi crossfade công suất đều
def make_loop(sig, loop_sec=3.2, xf_sec=0.45):
    xf = int(xf_sec * sr)
    start = int(0.5 * sr)
    head = sig[start:start + xf]
    target_end = start + int(loop_sec * sr)
    best, best_e = -2, target_end
    for e in range(target_end - int(0.08 * sr), target_end + int(0.08 * sr)):
        tail = sig[e:e + xf]
        if len(tail) < xf: break
        c = np.dot(head, tail) / (np.linalg.norm(head) * np.linalg.norm(tail) + 1e-9)
        if c > best: best, best_e = c, e
    seg = sig[start:best_e + xf].copy()
    n = best_e - start
    fade = np.linspace(0, 1, xf)
    loop = seg[:n].copy()
    loop[:xf] = seg[:xf] * np.sin(fade * np.pi / 2) + seg[n:n + xf] * np.cos(fade * np.pi / 2)
    print("loop corr=%.3f len=%.2fs" % (best, n / sr))
    return loop

base = make_loop(flat)
BASE_RPM = 2300.0   # giả định: 156Hz = hài bậc 2 của xung nổ (2 xung/vòng) ~ 2340 vòng/phút

def resample(sig, factor):
    # factor>1: nhanh/cao hơn
    n_new = int(len(sig) / factor)
    return np.interp(np.arange(n_new) * factor, np.arange(len(sig)), sig)

def exciter(sig, drive):
    return np.tanh(sig * drive) / np.tanh(drive)

# 3 lớp kiểu Forza: thấp / giữa / cao (mỗi lớp ứng với một vùng RPM, ghép chéo khi chạy)
layers = {
    'engine_low.wav':  (1100.0, 3.2),
    'engine_mid.wav':  (1800.0, 1.8),
    'engine_high.wav': (2500.0, 1.2),
}
for name, (ref, drive) in layers.items():
    f = ref / BASE_RPM
    y = resample(base, f)
    y = exciter(y, drive)
    # làm mượt đường nối sau resample (độ dài đổi nhưng vẫn là vòng khép kín)
    y = norm(y, -4.0)
    save(name, y, sr if False else sr)
    print(name, "ref_rpm", ref, "len %.2fs" % (len(y) / sr), "sr", sr)

# hạ mix rate về 44.1k bằng ffmpeg sau (giữ nguyên ở 48k cho đơn giản)

# ---------- SÓNG BIỂN: loop liền mạch, mono 32k ----------
sr2, d2 = wavfile.read(SRC + 'sea_waves.wav')
y = d2.astype(np.float64) / 32768.0
y = y.mean(axis=1)
xf = int(2.0 * sr2)
fade = np.linspace(0, 1, xf)
n = len(y) - xf
loop = y[:n].copy()
loop[:xf] = y[:xf] * np.sin(fade * np.pi / 2) + y[n:n + xf] * np.cos(fade * np.pi / 2)
loop = norm(loop, -4.0)
ratio = 32000 / sr2
loop = signal.resample_poly(loop, 2, 3)   # 48k -> 32k
save('sea_loop.wav', loop, 32000)
print("sea loop %.1fs" % (len(loop) / 32000))

# ---------- HẢI ÂU: mono 44.1k, cắt khoảng lặng ----------
sr3, d3 = wavfile.read(SRC + 'seagull.wav')
g = d3.astype(np.float64) / 32768.0
g = g.mean(axis=1)
idx = np.where(np.abs(g) > 0.01)[0]
g = g[idx[0]:idx[-1]]
g = norm(g, -3.0)
fade_n = int(0.02 * sr3)
g[:fade_n] *= np.linspace(0, 1, fade_n); g[-fade_n:] *= np.linspace(1, 0, fade_n)
save('seagull.wav', g, sr3)
print("seagull %.2fs" % (len(g) / sr3))
