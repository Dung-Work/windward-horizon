extends Node
## Tự động ghi log hiệu năng (performance monitor) ra thư mục <game_dir>/logs/
## mỗi lần chạy game để chẩn đoán điểm nghẽn CPU / GPU / Physics / VRAM / Spike.

## Bật / tắt toàn bộ logger.
@export var enabled: bool = true
## Chu kỳ ghi 1 dòng snapshot định kỳ (giây).
@export var sample_interval: float = 1.0
## Ngưỡng coi là 1 frame giật / spike (ms).
@export var spike_threshold_ms: float = 50.0
## Thời gian khởi động đầu game (giây) để gắn nhãn [WARMUP] cho các spike compile shader.
@export var warmup_seconds: float = 2.5
## Số giây giữa mỗi lần flush file xuống ổ đĩa (giữ log ngay cả khi crash).
@export var flush_interval: float = 2.0
## Giữ tối đa bao nhiêu file log cũ trong thư mục logs/ (0 = giữ tất cả).
@export var max_log_files: int = 30
## Có ghi thêm thông tin vào Output console của Godot không.
@export var echo_path_to_console: bool = true

var _file: FileAccess = null
var _log_path: String = ""
var _start_usec: int = 0
var _sample_timer: float = 0.0
var _flush_timer: float = 0.0
var _closed: bool = false

# Tích lũy trong từng cửa sổ sample_interval
var _win_frames: int = 0
var _win_dt_sum_ms: float = 0.0
var _win_dt_max_ms: float = 0.0

# Thống kê cả phiên (session summary)
var _total_frames: int = 0
var _frame_times_ms: PackedFloat32Array = PackedFloat32Array()
var _sample_count: int = 0
var _spikes_33: int = 0
var _spikes_50: int = 0
var _spikes_100: int = 0
var _warmup_spikes: int = 0

var _sum_proc_ms: float = 0.0
var _sum_phys_ms: float = 0.0
var _sum_rcpu_ms: float = 0.0
var _sum_rgpu_ms: float = 0.0
var _sum_audio_ms: float = 0.0

var _max_proc_ms: float = 0.0
var _max_phys_ms: float = 0.0
var _max_rcpu_ms: float = 0.0
var _max_rgpu_ms: float = 0.0
var _max_audio_ms: float = 0.0
var _max_draw_calls: int = 0
var _max_objects: int = 0
var _max_primitives: int = 0
var _max_vram_mb: float = 0.0
var _max_static_mb: float = 0.0
var _max_orphans: int = 0

var _bottleneck_counts: Dictionary = {
	"GPU": 0,
	"CPU_RENDER": 0,
	"CPU_SCRIPT": 0,
	"PHYSICS": 0,
	"VRAM": 0,
	"CAP/VSYNC": 0,
	"BALANCED": 0,
}

var _audio_node: Node = null
var _audio_searched: bool = false
var _last_vp_rid: RID = RID()


func _ready() -> void:
	# Chạy kể cả khi đang Pause (ESC) để vẫn thấy thông số & đóng file sạch
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not enabled:
		return

	_start_usec = Time.get_ticks_usec()
	_enable_render_timing()
	_open_log_file()
	if _file != null:
		_write_header()
		_file.flush()


func _process(delta: float) -> void:
	if not enabled or _file == null or _closed:
		return

	_enable_render_timing()

	var dt_ms: float = delta * 1000.0
	var elapsed_s: float = float(Time.get_ticks_usec() - _start_usec) / 1000000.0

	_total_frames += 1
	_win_frames += 1
	_win_dt_sum_ms += dt_ms
	if dt_ms > _win_dt_max_ms:
		_win_dt_max_ms = dt_ms

	# Lưu tối đa ~18000 frame (~5 phút ở 60fps) để tính p95/p99/1% low mà không tốn RAM
	if _frame_times_ms.size() < 18000:
		_frame_times_ms.append(dt_ms)

	# Đếm frame trễ / spike
	var in_warmup: bool = elapsed_s < warmup_seconds
	if dt_ms >= 33.3:
		_spikes_33 += 1
	if dt_ms >= 50.0:
		_spikes_50 += 1
	if dt_ms >= 100.0:
		_spikes_100 += 1

	if dt_ms >= spike_threshold_ms:
		if in_warmup:
			_warmup_spikes += 1
		_log_spike(elapsed_s, dt_ms, in_warmup)

	_sample_timer += delta
	if _sample_timer >= sample_interval:
		_log_sample(elapsed_s)
		_sample_timer = 0.0
		_win_frames = 0
		_win_dt_sum_ms = 0.0
		_win_dt_max_ms = 0.0

	_flush_timer += delta
	if _flush_timer >= flush_interval:
		_flush_timer = 0.0
		_file.flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		_finalize_log()


func _exit_tree() -> void:
	_finalize_log()


func get_log_path() -> String:
	return _log_path


func _enable_render_timing() -> void:
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var rid: RID = vp.get_viewport_rid()
	if rid != _last_vp_rid:
		_last_vp_rid = rid
	RenderingServer.viewport_set_measure_render_time(rid, true)


func _get_logs_dir() -> String:
	var base_dir: String = ""
	if OS.has_feature("editor"):
		base_dir = ProjectSettings.globalize_path("res://")
	else:
		base_dir = OS.get_executable_path().get_base_dir()
	return base_dir.path_join("logs")


func _open_log_file() -> void:
	var logs_dir: String = _get_logs_dir()
	var err: Error = DirAccess.make_dir_recursive_absolute(logs_dir)
	if err != OK and err != ERR_ALREADY_EXISTS:
		push_warning("[PerfMonitor] Không tạo được thư mục log: %s (err=%d)" % [logs_dir, err])
		return

	_cleanup_old_logs(logs_dir)

	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var stamp: String = "%04d-%02d-%02d_%02d-%02d-%02d" % [
		int(dt["year"]), int(dt["month"]), int(dt["day"]),
		int(dt["hour"]), int(dt["minute"]), int(dt["second"]),
	]
	_log_path = logs_dir.path_join("perf_%s.log" % stamp)
	_file = FileAccess.open(_log_path, FileAccess.WRITE)
	if _file == null:
		push_warning("[PerfMonitor] Không mở được file log: %s (err=%d)" % [_log_path, FileAccess.get_open_error()])
		return

	if echo_path_to_console:
		print("[PerfMonitor] Đang ghi log hiệu năng -> %s" % _log_path)


func _cleanup_old_logs(logs_dir: String) -> void:
	if max_log_files <= 0:
		return
	var dir: DirAccess = DirAccess.open(logs_dir)
	if dir == null:
		return
	var files: Array[String] = []
	dir.list_dir_begin()
	var f: String = dir.get_next()
	while f != "":
		if not dir.current_is_dir() and f.begins_with("perf_") and f.ends_with(".log"):
			files.append(f)
		f = dir.get_next()
	dir.list_dir_end()
	files.sort() # Tên có timestamp YYYY-MM-DD_HH-MM-SS nên sort theo thứ tự thời gian
	while files.size() >= max_log_files:
		var oldest: String = files.pop_front()
		DirAccess.remove_absolute(logs_dir.path_join(oldest))


func _write_header() -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var now_str: String = "%04d-%02d-%02d %02d:%02d:%02d" % [
		int(dt["year"]), int(dt["month"]), int(dt["day"]),
		int(dt["hour"]), int(dt["minute"]), int(dt["second"]),
	]
	var eng: Dictionary = Engine.get_version_info()
	var vp_size: Vector2 = get_viewport().get_visible_rect().size if get_viewport() != null else Vector2.ZERO
	var win_size: Vector2i = DisplayServer.window_get_size()
	var vsync_mode: int = DisplayServer.window_get_vsync_mode()
	var vsync_str: String = _vsync_name(vsync_mode)
	var mem_info: Dictionary = OS.get_memory_info()
	var ram_total_gb: float = float(mem_info.get("physical", 0)) / 1073741824.0
	var ram_free_gb: float = float(mem_info.get("available", mem_info.get("free", 0))) / 1073741824.0

	_w("=================================================================")
	_w("WINDWARD HORIZON - PERFORMANCE LOG MONITOR")
	_w("=================================================================")
	_w("Start time   : %s" % now_str)
	_w("Log file     : %s" % _log_path)
	_w("Project      : %s" % ProjectSettings.get_setting("application/config/name", "Unknown"))
	_w("Mode         : %s" % ("Editor / Debug" if OS.has_feature("editor") else "Exported Build"))
	_w("Godot        : %s" % str(eng.get("string", "unknown")))
	_w("OS           : %s %s" % [OS.get_name(), OS.get_version()])
	_w("CPU          : %s (%d threads)" % [OS.get_processor_name(), OS.get_processor_count()])
	_w("RAM          : %.1f GB total (%.1f GB available)" % [ram_total_gb, ram_free_gb])
	_w("GPU          : %s (%s)" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_vendor()])
	_w("Renderer     : %s / %s" % [RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name()])
	_w("Window       : %dx%d (viewport %.0fx%.0f) | Refresh: %.1f Hz" % [
		win_size.x, win_size.y, vp_size.x, vp_size.y, DisplayServer.screen_get_refresh_rate(),
	])
	_w("V-Sync       : %s | Engine.max_fps: %d" % [vsync_str, Engine.max_fps])
	_w("Physics      : %s | ticks/s: %d" % [
		ProjectSettings.get_setting("physics/3d/physics_engine", "default"),
		Engine.physics_ticks_per_second,
	])
	_w("Sample every : %.1f s | Spike alert >= %.1f ms | Warmup: %.1f s" % [
		sample_interval, spike_threshold_ms, warmup_seconds,
	])
	_w("=================================================================")
	_w("COLUMNS:")
	_w("  [TIME] fps | dt_avg/max ms | proc ms | phys ms | rCPU ms | rGPU ms | audio ms | dc/obj/trisK | vram/tex/ram MB | nodes/orph | physObj/pairs | BOTTLENECK")
	_w("-----------------------------------------------------------------")


func _vsync_name(mode: int) -> String:
	match mode:
		DisplayServer.VSYNC_DISABLED:
			return "Disabled"
		DisplayServer.VSYNC_ENABLED:
			return "Enabled (FIFO)"
		DisplayServer.VSYNC_ADAPTIVE:
			return "Adaptive"
		DisplayServer.VSYNC_MAILBOX:
			return "Mailbox"
		_:
			return "Mode(%d)" % mode


func _get_audio_cpu_ms() -> float:
	if not _audio_searched:
		var root: Node = get_tree().current_scene
		if root != null:
			_audio_node = root.get_node_or_null("AircraftAudio")
			_audio_searched = true
	if _audio_node != null and _audio_node.has_method("get_cpu_ms"):
		return float(_audio_node.get_cpu_ms())
	return 0.0


func _get_render_times_ms() -> Vector2:
	if not _last_vp_rid.is_valid():
		return Vector2.ZERO
	var rcpu: float = RenderingServer.viewport_get_measured_render_time_cpu(_last_vp_rid)
	var rgpu: float = RenderingServer.viewport_get_measured_render_time_gpu(_last_vp_rid)
	return Vector2(rcpu, rgpu)


func _classify_bottleneck(dt_avg_ms: float, proc_ms: float, phys_ms: float, rcpu_ms: float, rgpu_ms: float, vram_mb: float) -> String:
	# Nếu không rõ GPU timer (một số driver không hỗ trợ), so sánh CPU / physics / process
	var total_known: float = maxf(dt_avg_ms, 0.001)
	if vram_mb > 3500.0:
		return "VRAM"

	var target_ms: float = 1000.0 / maxf(float(DisplayServer.screen_get_refresh_rate()), 60.0)
	if Engine.max_fps > 0:
		target_ms = maxf(target_ms, 1000.0 / float(Engine.max_fps))

	var busiest: float = maxf(maxf(rgpu_ms, rcpu_ms), maxf(proc_ms, phys_ms))

	# Nếu frame time sát tần số quét/cap và không thành phần nào sát trần
	if dt_avg_ms <= target_ms * 1.08 and busiest < target_ms * 0.72:
		return "CAP/VSYNC"

	# Khi GPU quá tải, main thread có thể bị chờ (proc bị đội lên gần bằng dt). Vì vậy nhận diện GPU
	# bằng chính thời gian GPU đo được so với frame time và render CPU, không so trực tiếp với proc.
	if rgpu_ms > 0.05 and rgpu_ms >= dt_avg_ms * 0.45 and rgpu_ms >= rcpu_ms * 2.0 and rgpu_ms >= phys_ms * 1.5:
		return "GPU"
	if rgpu_ms > 0.05 and rgpu_ms >= rcpu_ms * 1.15 and rgpu_ms >= proc_ms * 1.15 and rgpu_ms >= phys_ms * 1.15:
		return "GPU"
	if rcpu_ms >= proc_ms * 1.15 and rcpu_ms >= phys_ms * 1.15 and rcpu_ms >= total_known * 0.35:
		return "CPU_RENDER"
	if phys_ms >= proc_ms and phys_ms >= total_known * 0.30:
		return "PHYSICS"
	if proc_ms >= total_known * 0.35:
		return "CPU_SCRIPT"
	return "BALANCED"


func _log_sample(elapsed_s: float) -> void:
	var fps: float = float(Engine.get_frames_per_second())
	var dt_avg: float = _win_dt_sum_ms / float(maxi(_win_frames, 1))
	var dt_max: float = _win_dt_max_ms

	var proc_ms: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var phys_ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var rtimes: Vector2 = _get_render_times_ms()
	var rcpu_ms: float = rtimes.x
	var rgpu_ms: float = rtimes.y
	var audio_ms: float = _get_audio_cpu_ms()

	var draw_calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var objects: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var primitives: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var vram_mb: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var tex_mb: float = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var static_mb: float = Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var phys_obj: int = int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	var phys_pairs: int = int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS))

	var bneck: String = _classify_bottleneck(dt_avg, proc_ms, phys_ms, rcpu_ms, rgpu_ms, vram_mb)

	# Tích lũy thống kê session
	_sample_count += 1
	_sum_proc_ms += proc_ms
	_sum_phys_ms += phys_ms
	_sum_rcpu_ms += rcpu_ms
	_sum_rgpu_ms += rgpu_ms
	_sum_audio_ms += audio_ms
	_max_proc_ms = maxf(_max_proc_ms, proc_ms)
	_max_phys_ms = maxf(_max_phys_ms, phys_ms)
	_max_rcpu_ms = maxf(_max_rcpu_ms, rcpu_ms)
	_max_rgpu_ms = maxf(_max_rgpu_ms, rgpu_ms)
	_max_audio_ms = maxf(_max_audio_ms, audio_ms)
	_max_draw_calls = maxi(_max_draw_calls, draw_calls)
	_max_objects = maxi(_max_objects, objects)
	_max_primitives = maxi(_max_primitives, primitives)
	_max_vram_mb = maxf(_max_vram_mb, vram_mb)
	_max_static_mb = maxf(_max_static_mb, static_mb)
	_max_orphans = maxi(_max_orphans, orphans)
	_bottleneck_counts[bneck] = int(_bottleneck_counts.get(bneck, 0)) + 1

	var line: String = "[%6.1fs] fps=%3d | dt=%.1f/%.1fms | proc=%.2f | phys=%.2f | rCPU=%.2f | rGPU=%.2f | aud=%.3f | dc=%d obj=%d tri=%dk | vram=%.0f tex=%.0f ram=%.0fMB | node=%d orph=%d | pObj=%d pPair=%d | %s" % [
		elapsed_s,
		int(round(fps)),
		dt_avg,
		dt_max,
		proc_ms,
		phys_ms,
		rcpu_ms,
		rgpu_ms,
		audio_ms,
		draw_calls,
		objects,
		int(primitives / 1000.0),
		vram_mb,
		tex_mb,
		static_mb,
		nodes,
		orphans,
		phys_obj,
		phys_pairs,
		bneck,
	]
	_w(line)


func _log_spike(elapsed_s: float, dt_ms: float, in_warmup: bool) -> void:
	var proc_ms: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var phys_ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var rtimes: Vector2 = _get_render_times_ms()
	var dc: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var tag: String = "SPIKE/WARMUP" if in_warmup else "SPIKE"
	_w("! [%6.1fs] %s frame=%.1fms (%.1f FPS) | proc=%.2f phys=%.2f rCPU=%.2f rGPU=%.2f dc=%d" % [
		elapsed_s, tag, dt_ms, 1000.0 / maxf(dt_ms, 0.001),
		proc_ms, phys_ms, rtimes.x, rtimes.y, dc,
	])


func _finalize_log() -> void:
	if _closed or _file == null:
		return
	_closed = true

	var elapsed_s: float = float(Time.get_ticks_usec() - _start_usec) / 1000000.0
	var n: float = float(maxi(_sample_count, 1))

	var avg_dt: float = 0.0
	var p95_dt: float = 0.0
	var p99_dt: float = 0.0
	var max_dt: float = 0.0
	var min_dt: float = 0.0
	var avg_fps: float = 0.0
	var low1_fps: float = 0.0

	if _frame_times_ms.size() > 0:
		var sorted: Array[float] = []
		sorted.resize(_frame_times_ms.size())
		var s: float = 0.0
		for i in _frame_times_ms.size():
			var v: float = _frame_times_ms[i]
			sorted[i] = v
			s += v
		sorted.sort()
		avg_dt = s / float(sorted.size())
		min_dt = sorted[0]
		max_dt = sorted[sorted.size() - 1]
		p95_dt = sorted[mini(int(float(sorted.size()) * 0.95), sorted.size() - 1)]
		p99_dt = sorted[mini(int(float(sorted.size()) * 0.99), sorted.size() - 1)]
		avg_fps = 1000.0 / maxf(avg_dt, 0.001)
		low1_fps = 1000.0 / maxf(p99_dt, 0.001)

	var top_bneck: String = "BALANCED"
	var top_count: int = -1
	for k in _bottleneck_counts.keys():
		var c: int = int(_bottleneck_counts[k])
		if c > top_count:
			top_count = c
			top_bneck = str(k)

	var avg_proc: float = _sum_proc_ms / n
	var avg_phys: float = _sum_phys_ms / n
	var avg_rcpu: float = _sum_rcpu_ms / n
	var avg_rgpu: float = _sum_rgpu_ms / n
	var avg_audio: float = _sum_audio_ms / n

	_w("-----------------------------------------------------------------")
	_w("SESSION SUMMARY")
	_w("=================================================================")
	_w("Runtime      : %.1f s | Total frames: %d | Samples: %d" % [elapsed_s, _total_frames, _sample_count])
	_w("FPS          : avg=%.1f | 1%% low=%.1f | min=%.1f | max=%.1f" % [
		avg_fps, low1_fps,
		1000.0 / maxf(max_dt, 0.001) if max_dt > 0.0 else 0.0,
		1000.0 / maxf(min_dt, 0.001) if min_dt > 0.0 else 0.0,
	])
	_w("Frame time   : avg=%.2f ms | p95=%.2f ms | p99=%.2f ms | max=%.2f ms" % [avg_dt, p95_dt, p99_dt, max_dt])
	_w("Spikes       : >=33.3ms: %d | >=50ms: %d | >=100ms: %d (trong warmup: %d)" % [_spikes_33, _spikes_50, _spikes_100, _warmup_spikes])
	_w("Process ms   : avg=%.2f | max=%.2f" % [avg_proc, _max_proc_ms])
	_w("Physics ms   : avg=%.2f | max=%.2f" % [avg_phys, _max_phys_ms])
	_w("Render CPU   : avg=%.2f | max=%.2f ms" % [avg_rcpu, _max_rcpu_ms])
	_w("Render GPU   : avg=%.2f | max=%.2f ms" % [avg_rgpu, _max_rgpu_ms])
	_w("Audio script : avg=%.3f | max=%.3f ms" % [avg_audio, _max_audio_ms])
	_w("Peaks        : dc=%d | obj=%d | tri=%dk | vram=%.0f MB | staticRAM=%.0f MB | orphans=%d" % [
		_max_draw_calls, _max_objects, int(_max_primitives / 1000.0), _max_vram_mb, _max_static_mb, _max_orphans,
	])
	_w("Bottleneck   : dominant=%s (%d/%d samples)" % [top_bneck, maxi(top_count, 0), _sample_count])
	_w("Distribution : GPU=%d CPU_RENDER=%d CPU_SCRIPT=%d PHYSICS=%d VRAM=%d CAP/VSYNC=%d BALANCED=%d" % [
		int(_bottleneck_counts["GPU"]),
		int(_bottleneck_counts["CPU_RENDER"]),
		int(_bottleneck_counts["CPU_SCRIPT"]),
		int(_bottleneck_counts["PHYSICS"]),
		int(_bottleneck_counts["VRAM"]),
		int(_bottleneck_counts["CAP/VSYNC"]),
		int(_bottleneck_counts["BALANCED"]),
	])
	_w("Diagnosis    : %s" % _diagnose_text(top_bneck, avg_rcpu, avg_rgpu, avg_proc, avg_phys, _max_draw_calls, _spikes_50 - _warmup_spikes))
	_w("=================================================================")
	_file.flush()
	_file.close()
	_file = null


func _diagnose_text(top_bneck: String, avg_rcpu: float, avg_rgpu: float, avg_proc: float, avg_phys: float, max_dc: int, real_spikes: int) -> String:
	var tips: PackedStringArray = PackedStringArray()
	match top_bneck:
		"GPU":
			tips.append("Nghẽn GPU (rGPU %.2f ms > rCPU %.2f ms). Thử giảm render scale, bóng đổ (directional shadow), MSAA, hoặc tối ưu shader ocean/sky/grass." % [avg_rgpu, avg_rcpu])
		"CPU_RENDER":
			tips.append("Nghẽn Render CPU (rCPU %.2f ms, peak %d draw calls). Thử gộp mesh/MultiMesh, giảm số object/shadow casters hoặc bật occlusion." % [avg_rcpu, max_dc])
		"CPU_SCRIPT":
			tips.append("Nghẽn Script/Process (proc %.2f ms). Kiểm tra các hàm _process() nặng như HUD, Grass, SkyWeather hoặc cập nhật mỗi frame." % avg_proc)
		"PHYSICS":
			tips.append("Nghẽn Physics (phys %.2f ms). Kiểm tra va chạm/raycast trong _physics_process/_integrate_forces hoặc số physics ticks." % avg_phys)
		"VRAM":
			tips.append("Dùng VRAM cao (>3.5 GB). Kiểm tra kích thước texture nén và render target.")
		"CAP/VSYNC":
			tips.append("Đang chạm trần V-Sync/Max FPS — không bị nghẽn rõ rệt trong phần lớn thời gian.")
		_:
			tips.append("Tải phân bố khá cân bằng giữa CPU/GPU/Physics.")

	if real_spikes > 5:
		tips.append("Có %d frame giật (>=50ms sau warmup) — xem các dòng '! ... SPIKE' phía trên." % real_spikes)
	if _max_orphans > 0:
		tips.append("Phát hiện %d orphan node (có thể rò rỉ node chưa free)." % _max_orphans)
	return " ".join(tips)


func _w(line: String) -> void:
	if _file != null:
		_file.store_line(line)
