extends Node
## AircraftAudio.gd - Âm thanh máy bay "kiểu Forza", thiết kế để RẺ cho CPU.
##
## NGUYÊN TẮC TỐI ƯU
##  • KHÔNG tổng hợp từng mẫu âm trong GDScript (AudioStreamGenerator sẽ ngốn 1 lõi CPU).
##    Mọi âm thanh đều là stream có sẵn (hoặc noise/sin sinh MỘT LẦN lúc khởi động) phát lặp,
##    chỉ điều khiển pitch_scale / volume_db / thông số hiệu ứng bus ở 30 Hz.
##  • Mixer của Godot (C++) làm phần nặng; script chỉ chạy ~11 phép gán mỗi 33 ms.
##  • Lớp nào im lặng thì stop() hẳn (không tốn mixing).
##
## ĐỘNG CƠ (multi-sample crossfade như game đua xe)
##  3 lớp loop đã khử Doppler: thấp / giữa / cao theo RPM, ghép chéo công suất đều, pitch_scale = (rpm/ref)^0.62.
##  Thêm lớp "tải" (đi qua bus Distortion) tăng theo engine_load, EQ nhấn 100-300 Hz khi tải nặng,
##  lowpass + giảm âm lượng khi nhả ga (off-throttle), reverb theo khoảng cách tới vách/đất (raycast 8 Hz).
## GIÓ (noise có sẵn qua bộ lọc)
##  gió trầm / gió rít theo áp suất động (~v²·ρ, ρ giảm theo độ cao), rung lắc stall theo AoA & G,
##  tiếng rít Strouhal f=St·v/d, bọt nước khi bay sát mặt biển.
## MÔI TRƯỜNG: sóng biển (loop) + hải âu ngẫu nhiên theo độ cao.

const ENGINE_LAYERS := [
	{"path": "res://res/assets/audio/engine_low.wav", "ref_rpm": 1100.0},
	{"path": "res://res/assets/audio/engine_mid.wav", "ref_rpm": 1800.0},
	{"path": "res://res/assets/audio/engine_high.wav", "ref_rpm": 2500.0},
]
const PITCH_EXP := 0.62
const UPDATE_HZ := 30.0

@export var plane_path: NodePath = ^"../PlayerPlane"

var _plane: Node
var _t: float = 0.0
var _acc: float = 0.0
var _cpu_ms: float = 0.0
var _closeness: float = 0.0
var _ray_acc: float = 0.0
var _gull_timer: float = 6.0
var _splash: float = 0.0
var _ray_query: PhysicsRayQueryParameters3D

var _eng: Array[AudioStreamPlayer] = []
var _grit: AudioStreamPlayer
var _wind_low: AudioStreamPlayer
var _wind_hi: AudioStreamPlayer
var _buffet: AudioStreamPlayer
var _spray: AudioStreamPlayer
var _whistle: AudioStreamPlayer
var _sea: AudioStreamPlayer
var _gull: AudioStreamPlayer
var _all: Array[AudioStreamPlayer] = []

var _fx_eng_eq: AudioEffectEQ6
var _fx_eng_lp: AudioEffectLowPassFilter
var _fx_eng_rev: AudioEffectReverb
var _fx_grit: AudioEffectDistortion
var _fx_wlow: AudioEffectLowPassFilter
var _fx_whi: AudioEffectBandPassFilter
var _fx_spray: AudioEffectBandPassFilter
var _fx_wind_master_lp: AudioEffectLowPassFilter
var _fx_amb_lp: AudioEffectLowPassFilter

var _bus_idx: Dictionary = {}


func _ready() -> void:
	_plane = get_node_or_null(plane_path)
	_ray_query = PhysicsRayQueryParameters3D.new()
	if _plane != null:
		_ray_query.exclude = [_plane.get_rid()]
		if _plane.has_signal("water_impact"):
			_plane.water_impact.connect(_on_water_impact)
	_build_buses()
	_build_players()
	_start_players()


# ------------------------------------------------------------------ buses & effects

func _bus(bus_name: String, send: String = "Master") -> int:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, send)
	_bus_idx[bus_name] = idx
	return idx


func _build_buses() -> void:
	# nhóm cha
	_bus("Engine")
	_bus("Wind")
	_bus("Ambience")
	# nhánh con
	_bus("EngineGrit", "Engine")
	_bus("WindLow", "Wind")
	_bus("WindHigh", "Wind")
	_bus("Buffet", "Wind")
	_bus("Spray", "Wind")
	_bus("Whistle", "Wind")

	_fx_eng_eq = AudioEffectEQ6.new()
	_fx_eng_lp = AudioEffectLowPassFilter.new()
	_fx_eng_lp.cutoff_hz = 16000.0
	_fx_eng_rev = AudioEffectReverb.new()
	_fx_eng_rev.room_size = 0.45
	_fx_eng_rev.damping = 0.6
	_fx_eng_rev.wet = 0.05
	_fx_eng_rev.dry = 1.0
	_add_fx("Engine", _fx_eng_eq)
	_add_fx("Engine", _fx_eng_lp)
	_add_fx("Engine", _fx_eng_rev)

	_fx_grit = AudioEffectDistortion.new()
	_fx_grit.mode = AudioEffectDistortion.MODE_ATAN
	_fx_grit.pre_gain = 4.0
	_fx_grit.drive = 0.35
	_fx_grit.post_gain = -6.0
	_add_fx("EngineGrit", _fx_grit)

	_fx_wlow = AudioEffectLowPassFilter.new()
	_fx_wlow.cutoff_hz = 400.0
	_add_fx("WindLow", _fx_wlow)
	_fx_whi = AudioEffectBandPassFilter.new()
	_fx_whi.cutoff_hz = 2000.0
	_add_fx("WindHigh", _fx_whi)
	var lp_buf := AudioEffectLowPassFilter.new()
	lp_buf.cutoff_hz = 95.0
	_add_fx("Buffet", lp_buf)
	_fx_spray = AudioEffectBandPassFilter.new()
	_fx_spray.cutoff_hz = 2600.0
	_add_fx("Spray", _fx_spray)
	_fx_wind_master_lp = AudioEffectLowPassFilter.new()
	_fx_wind_master_lp.cutoff_hz = 20000.0
	_add_fx("Wind", _fx_wind_master_lp)
	_fx_amb_lp = AudioEffectLowPassFilter.new()
	_fx_amb_lp.cutoff_hz = 20000.0
	_add_fx("Ambience", _fx_amb_lp)


func _add_fx(bus_name: String, fx: AudioEffect) -> void:
	AudioServer.add_bus_effect(AudioServer.get_bus_index(bus_name), fx)


## Thanh trượt âm lượng từ menu: master / engine / wind / amb (0..1)
func apply_volumes(master: float, engine: float, wind: float, amb: float) -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Engine"), linear_to_db(maxf(engine, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Wind"), linear_to_db(maxf(wind, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Ambience"), linear_to_db(maxf(amb, 0.0001)))


# ------------------------------------------------------------------ players

func _loop_stream(path: String) -> AudioStreamWAV:
	var st: AudioStreamWAV = (load(path) as AudioStreamWAV).duplicate()
	st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	st.loop_begin = 0
	st.loop_end = int(st.get_length() * float(st.mix_rate))
	return st


func _player(bus_name: String, stream: AudioStream) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = bus_name
	p.volume_db = -80.0
	add_child(p)
	_all.append(p)
	return p


func _build_players() -> void:
	var mid_stream: AudioStreamWAV = null
	for layer in ENGINE_LAYERS:
		var st := _loop_stream(layer["path"])
		if mid_stream == null or String(layer["path"]).ends_with("mid.wav"):
			mid_stream = st
		_eng.append(_player("Engine", st))
	_grit = _player("EngineGrit", _loop_stream("res://res/assets/audio/engine_mid.wav"))

	var noise: AudioStreamWAV = _make_noise(3.0, 22050)
	_wind_low = _player("WindLow", noise)
	_wind_hi = _player("WindHigh", noise)
	_buffet = _player("Buffet", noise)
	_spray = _player("Spray", noise)
	_whistle = _player("Whistle", _make_tone(1000.0, 20000))

	var sea: AudioStreamWAV = _loop_stream("res://res/assets/audio/sea_loop.wav")
	_sea = _player("Ambience", sea)
	_gull = _player("Ambience", load("res://res/assets/audio/seagull.wav"))


func _start_players() -> void:
	for p in [_wind_low, _wind_hi, _buffet, _spray, _whistle, _sea]:
		p.play(randf() * 2.0)


## Noise hồng 16-bit mono, loop liền mạch (crossfade đuôi vào đầu). Sinh 1 lần khi khởi động.
func _make_noise(seconds: float, rate: int) -> AudioStreamWAV:
	var n: int = int(seconds * float(rate))
	var xf: int = int(0.25 * float(rate))
	var total: int = n + xf
	var rng := RandomNumberGenerator.new()
	rng.seed = 90210
	var buf := PackedFloat32Array()
	buf.resize(total)
	var b0: float = 0.0
	var b1: float = 0.0
	var b2: float = 0.0
	var b3: float = 0.0
	var b4: float = 0.0
	var b5: float = 0.0
	var b6: float = 0.0
	for i in total:
		var w: float = rng.randf() * 2.0 - 1.0
		b0 = 0.99886 * b0 + w * 0.0555179
		b1 = 0.99332 * b1 + w * 0.0750759
		b2 = 0.96900 * b2 + w * 0.1538520
		b3 = 0.86650 * b3 + w * 0.3104856
		b4 = 0.55000 * b4 + w * 0.5329522
		b5 = -0.7616 * b5 - w * 0.0168980
		buf[i] = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362) * 0.11
		b6 = w * 0.115926
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v: float = buf[i]
		if i < xf:
			var t: float = float(i) / float(xf)
			v = buf[i] * sin(t * PI * 0.5) + buf[n + i] * cos(t * PI * 0.5)
		data.encode_s16(i * 2, int(clampf(v * 0.9, -1.0, 1.0) * 32767.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	st.loop_begin = 0
	st.loop_end = n
	return st


## Sin 1 kHz với số chu kỳ nguyên => loop không click
func _make_tone(freq: float, rate: int) -> AudioStreamWAV:
	var n: int = rate
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var ph: float = TAU * freq * float(i) / float(rate)
		var v: float = sin(ph) * 0.8 + sin(ph * 2.0) * 0.12
		data.encode_s16(i * 2, int(v * 32767.0 * 0.6))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	st.loop_begin = 0
	st.loop_end = n
	return st


# ------------------------------------------------------------------ cập nhật

func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED:
		for p in _all:
			p.stream_paused = true
	elif what == NOTIFICATION_UNPAUSED:
		for p in _all:
			p.stream_paused = false


func _on_water_impact(speed: float) -> void:
	_splash = clampf(speed / 40.0, 0.35, 1.0)


func _process(delta: float) -> void:
	_acc += delta
	if _acc < 1.0 / UPDATE_HZ:
		return
	var dt: float = _acc
	_acc = 0.0
	if _plane == null:
		return
	var t0: int = Time.get_ticks_usec()
	_t += dt
	_update_engine()
	_update_wind(dt)
	_update_ambience(dt)
	_cpu_ms = lerpf(_cpu_ms, float(Time.get_ticks_usec() - t0) / 1000.0, 0.05)


func get_cpu_ms() -> float:
	return _cpu_ms


func _xfade(rpm: float) -> Vector3:
	var u: float = clampf((rpm - 1100.0) / (2500.0 - 1100.0), 0.0, 1.0) * 2.0
	if u < 1.0:
		return Vector3(cos(u * PI * 0.5), sin(u * PI * 0.5), 0.0)
	var v: float = u - 1.0
	return Vector3(0.0, cos(v * PI * 0.5), sin(v * PI * 0.5))


func _set_layer(p: AudioStreamPlayer, weight: float, pitch: float, base_db: float) -> void:
	if weight < 0.01:
		if p.playing:
			p.stop()
		return
	if not p.playing:
		p.play(randf() * p.stream.get_length())
	p.pitch_scale = pitch
	p.volume_db = base_db + linear_to_db(weight)


func _update_engine() -> void:
	var rpm: float = _plane.engine_rpm
	var thr: float = _plane.throttle
	var load: float = _plane.engine_load
	var running: bool = _plane.engine_running
	rpm *= 1.0 + 0.010 * sin(_t * 6.9) + 0.006 * sin(_t * 17.3)    # dao động nhẹ cho "sống"
	var rpm_n: float = clampf((rpm - 700.0) / 2300.0, 0.0, 1.0)

	var gain_db: float = lerpf(-13.0, -3.5, pow(rpm_n, 0.6)) + load * 2.0
	if not running:
		gain_db -= 30.0 * clampf(_plane.wreck_time / 1.5, 0.0, 1.0)

	var w: Vector3 = _xfade(rpm)
	var wv: Array[float] = [w.x, w.y, w.z]
	for i in 3:
		var ref: float = float(ENGINE_LAYERS[i]["ref_rpm"])
		var pitch: float = clampf(pow(maxf(rpm, 60.0) / ref, PITCH_EXP), 0.3, 2.2)
		_set_layer(_eng[i], wv[i] if running or gain_db > -60.0 else 0.0, pitch, gain_db)

	# lớp "tải nặng": bão hoà + gằn khi leo dốc/ga lớn
	var grit_w: float = clampf(load * load * 1.2, 0.0, 1.0) if running else 0.0
	_set_layer(_grit, grit_w, clampf(pow(maxf(rpm, 60.0) / 1800.0, PITCH_EXP), 0.3, 2.2), gain_db - 4.0)

	# nhả ga (off-throttle): tối + nhỏ hơn
	var off: float = clampf(1.0 - thr * 5.0, 0.0, 1.0)
	var open: float = clampf(thr * 1.3 + load * 0.6, 0.0, 1.0)
	_fx_eng_lp.cutoff_hz = lerpf(2600.0, 16000.0, open)
	if off > 0.0:
		for p in _eng:
			p.volume_db -= 3.0 * off
	# EQ6: 32,100,320,1k,3.2k,10k
	_fx_eng_eq.set_band_gain_db(1, load * 5.0)
	_fx_eng_eq.set_band_gain_db(2, load * 3.0)
	_fx_eng_eq.set_band_gain_db(4, -2.0 * off)

	# vách núi / mặt đất ở gần => vang
	var c: float = _closeness
	_fx_eng_rev.wet = 0.04 + 0.30 * c * c
	_fx_eng_rev.room_size = 0.40 + 0.5 * c

	# chìm nước: bóp nghẹt
	if _plane.wrecked and _plane.wreck_reason == "water":
		_fx_eng_lp.cutoff_hz = 380.0


func _update_wind(dt: float) -> void:
	var spd: float = _plane.current_speed
	var alt: float = _plane.current_altitude
	var rho: float = exp(-maxf(alt, 0.0) / 8500.0)
	var qn: float = clampf(spd * spd * rho / 10000.0, 0.0, 1.6)      # áp suất động chuẩn hoá theo 100 m/s
	var vn: float = clampf(spd / 120.0, 0.0, 1.0)

	_wind_low.volume_db = lerpf(-60.0, -7.0, pow(clampf(qn, 0.0, 1.0), 0.8))
	_fx_wlow.cutoff_hz = lerpf(160.0, 1500.0, vn)
	_wind_low.pitch_scale = 0.8 + 0.3 * vn

	_wind_hi.volume_db = lerpf(-60.0, -13.0, pow(clampf(qn, 0.0, 1.0), 1.3))
	_fx_whi.cutoff_hz = lerpf(900.0, 4200.0, vn)

	# rung lắc trước/trong stall + G cao
	var aoa_ratio: float = absf(_plane.aoa_deg) / maxf(_plane.aoa_critical_deg, 1.0)
	var buf: float = smoothstep(0.72, 1.0, aoa_ratio) + (0.35 if _plane.is_stalling else 0.0)
	buf += clampf((_plane.g_force - 3.5) / 4.0, 0.0, 0.5)
	buf = clampf(buf * clampf(spd / 25.0, 0.0, 1.0), 0.0, 1.0)
	if not _plane.is_on_ground and buf > 0.02:
		_buffet.volume_db = lerpf(-60.0, -3.0, buf) + 3.0 * buf * sin(_t * TAU * 14.0)
		_buffet.pitch_scale = 1.0 + 0.1 * sin(_t * TAU * 9.0)
	else:
		_buffet.volume_db = -80.0

	# tiếng rít Strouhal: f = St * v / d  (St≈0.2, d≈2 cm => f ≈ 10·v)
	var f: float = 10.0 * spd
	_whistle.pitch_scale = clampf(f / 1000.0, 0.25, 3.5)
	var wq: float = clampf((spd - 35.0) / 70.0, 0.0, 1.0)
	_whistle.volume_db = lerpf(-80.0, -34.0, wq * wq) + 1.5 * sin(_t * 5.0)

	# bọt nước khi bay sát mặt biển, ~1/h²
	var spray_v: float = -80.0
	if _plane.over_water and _plane.agl < 14.0 and spd > 20.0 and not _plane.wrecked:
		var k: float = 1.0 - clampf(_plane.agl / 14.0, 0.0, 1.0)
		spray_v = lerpf(-60.0, -9.0, k * k) + 8.0 * (vn - 0.5)
	if _splash > 0.0:
		_splash = maxf(_splash - dt * 0.75, 0.0)
		spray_v = maxf(spray_v, lerpf(-60.0, 2.0, _splash))
		_spray.pitch_scale = 0.7
	else:
		_spray.pitch_scale = 1.0
	_spray.volume_db = spray_v
	_fx_spray.cutoff_hz = lerpf(1800.0, 3600.0, vn)

	# bóp nghẹt khi chìm
	var muffled: bool = _plane.wrecked and _plane.wreck_reason == "water"
	_fx_wind_master_lp.cutoff_hz = lerpf(_fx_wind_master_lp.cutoff_hz, 500.0 if muffled else 20000.0, 0.15)


func _update_ambience(dt: float) -> void:
	var agl: float = _plane.agl
	var near: float = 1.0 - clampf(agl / 450.0, 0.0, 1.0)
	_sea.volume_db = lerpf(-30.0, -7.0, near * near) + (4.0 if _plane.wrecked else 0.0)
	var muffled: bool = _plane.wrecked and _plane.wreck_reason == "water"
	var target_lp: float = lerpf(5500.0, 20000.0, near)
	_fx_amb_lp.cutoff_hz = lerpf(_fx_amb_lp.cutoff_hz, 700.0 if muffled else target_lp, 0.15)

	# hải âu: chỉ khi bay thấp
	_gull_timer -= dt
	if _gull_timer <= 0.0:
		_gull_timer = randf_range(6.0, 14.0)
		if agl < 220.0 and not _gull.playing and not _plane.wrecked:
			_gull.pitch_scale = randf_range(0.85, 1.15)
			_gull.volume_db = randf_range(-20.0, -11.0) - 8.0 * (1.0 - near)
			_gull.play()


func _physics_process(delta: float) -> void:
	# 4 tia (trái/phải/trên/dưới-trước) 8 lần/giây để ước lượng độ "kín" của không gian => reverb
	_ray_acc += delta
	if _ray_acc < 0.125 or _plane == null:
		return
	_ray_acc = 0.0
	var space: PhysicsDirectSpaceState3D = (_plane as Node3D).get_world_3d().direct_space_state
	var tf: Transform3D = (_plane as Node3D).global_transform
	var dirs: Array[Vector3] = [tf.basis.x, -tf.basis.x, tf.basis.y, -tf.basis.y]
	var min_d: float = 80.0
	for d in dirs:
		_ray_query.from = tf.origin
		_ray_query.to = tf.origin + d * 80.0
		var hit: Dictionary = space.intersect_ray(_ray_query)
		if not hit.is_empty():
			min_d = minf(min_d, tf.origin.distance_to(hit["position"]))
	var target: float = 1.0 - clampf(min_d / 70.0, 0.0, 1.0)
	_closeness = lerpf(_closeness, target, 0.35)
