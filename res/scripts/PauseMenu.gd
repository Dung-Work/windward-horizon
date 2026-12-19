extends CanvasLayer
## PauseMenu.gd - Menu tạm dừng / Cài đặt phong cách Rockstar (nhấn ESC).
## Bố cục 2 cột + thanh Tab ngang + Footer key prompts + âm thanh phản hồi UI (procedural AudioStreamWAV).

const SAVE_PATH := "user://settings.cfg"

const COL_BG_DIM := Color(0.02, 0.03, 0.05, 0.76)
const COL_PANEL := Color(0.04, 0.05, 0.07, 0.88)
const COL_ROW := Color(0.05, 0.06, 0.09, 0.76)
const COL_ROW_HOVER := Color(0.96, 0.65, 0.14, 0.13)
const COL_BORDER := Color(1.0, 1.0, 1.0, 0.12)
const COL_ACCENT := Color(0.96, 0.65, 0.14, 1.0)    # #F5A623
const COL_TEXT := Color(0.96, 0.96, 0.96, 1.0)
const COL_MUTED := Color(0.70, 0.73, 0.78, 0.85)
const COL_DANGER := Color(0.92, 0.28, 0.24, 1.0)

@export var plane_path: NodePath = ^"../PlayerPlane"
@export var hud_path: NodePath = ^"../FlightHUD"
@export var ocean_path: NodePath = ^"../Ocean"
@export var sun_path: NodePath = ^"../Sun"
@export var env_path: NodePath = ^"../WorldEnvironment"

var s: Dictionary = {
	"mouse_sens": 1.0, "invert_mouse_y": false, "invert_pitch": false, "assist": true,
	"cam_dist": 13.0, "fov": 72.0,
	"show_hud": true, "hud_minimal": true, "show_minimap": true, "units": 0,
	# Mặc định Trung bình: không SSAO, không MSAA, FSR 2.2 0.78, nước 1 lưới tròn, bóng 2 splits 240 m.
	"preset": 1, "shadows": 1, "ssao": false, "glow": true, "fog": true, "waves": 0.7,
	"scale3d": 0.78, "upscale": 2, "msaa": 0, "ocean_q": 1, "grass": 2, "clouds": 1, "outline": false, "vsync_mode": 2, "fullscreen": false,
	"touch_mode": 0,
	"vol_master": 0.85, "vol_engine": 0.9, "vol_wind": 0.8, "vol_amb": 0.8,
}

# [Thấp, Trung bình, Cao, Cực cao]. Không preset nào bật MSAA: FSR 2.2 (temporal) đã khử răng cưa và tiết kiệm ~40% pixel GPU.
const PRESETS := [
	{"shadows": 0, "ssao": false, "glow": false, "fog": true, "waves": 0.6, "scale3d": 0.65, "upscale": 2, "msaa": 0, "ocean_q": 0, "grass": 1, "clouds": 0, "outline": false},
	{"shadows": 1, "ssao": false, "glow": true, "fog": true, "waves": 0.7, "scale3d": 0.78, "upscale": 2, "msaa": 0, "ocean_q": 1, "grass": 2, "clouds": 1, "outline": false},
	{"shadows": 1, "ssao": true, "glow": true, "fog": true, "waves": 0.75, "scale3d": 0.87, "upscale": 2, "msaa": 0, "ocean_q": 2, "grass": 3, "clouds": 2, "outline": true},
	{"shadows": 2, "ssao": true, "glow": true, "fog": true, "waves": 0.85, "scale3d": 1.0, "upscale": 0, "msaa": 0, "ocean_q": 3, "grass": 4, "clouds": 3, "outline": true},
]

var _plane: Node
var _hud: Node
var _ocean: Node
var _sun: DirectionalLight3D
var _env: Environment
var _root: Control
var _built: bool = false
var _audio: Node
var _applied_ocean_q: int = -1
var _mobile: Node = null

# UI structure
var _tab_idx: int = 0
var _tab_buttons: Array[Button] = []
var _tab_underlines: Array[ColorRect] = []
var _left_list: VBoxContainer
var _desc_title: Label
var _desc_body: Label
var _active_row: PanelContainer = null
var _tween: Tween

# UI Audio
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cursor: int = 0
var _sfx_hover: AudioStreamWAV
var _sfx_click: AudioStreamWAV
var _sfx_step: AudioStreamWAV
var _sfx_tab: AudioStreamWAV
var _last_step_ms: int = 0


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	_build_ui_audio()
	call_deferred("_late_init")


func _late_init() -> void:
	_plane = get_node_or_null(plane_path)
	_hud = get_node_or_null(hud_path)
	_ocean = get_node_or_null(ocean_path)
	_audio = get_node_or_null("../AircraftAudio")
	_sun = get_node_or_null(sun_path) as DirectionalLight3D
	var we := get_node_or_null(env_path) as WorldEnvironment
	if we != null:
		_env = we.environment
	var mc_script := load("res://res/scripts/MobileControls.gd")
	if mc_script != null:
		_mobile = mc_script.new()
		_mobile.name = "MobileControls"
		_mobile.pause_menu = self
		get_parent().add_child(_mobile)
	_build_ui()
	_root.visible = false
	_apply()
	if _mobile == null or not _mobile.is_touch_active():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _root != null and _root.visible:
			close_menu()
		else:
			open_menu()
		get_viewport().set_input_as_handled()
		return

	if _root != null and _root.visible and event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.keycode
		if kc == KEY_R:
			_play_sfx(_sfx_click, -6.0)
			if _plane != null:
				_plane.request_reset()
			close_menu()
			get_viewport().set_input_as_handled()
		elif kc == KEY_Q:
			_play_sfx(_sfx_click, -6.0)
			get_tree().quit()
			get_viewport().set_input_as_handled()
		elif kc == KEY_TAB:
			var next_tab: int = (_tab_idx + (3 if event.shift_pressed else 1)) % 4
			_select_tab(next_tab)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and _root != null and not _root.visible:
		if _mobile == null or not _mobile.is_touch_active():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func open_menu() -> void:
	if _mobile != null:
		_mobile.set_menu_open(true)
	_root.visible = true
	_root.modulate.a = 0.0
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_play_sfx(_sfx_tab, -8.0)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_property(_root, "modulate:a", 1.0, 0.14).set_ease(Tween.EASE_OUT)


func close_menu() -> void:
	_play_sfx(_sfx_tab, -10.0)
	_root.visible = false
	get_tree().paused = false
	if _mobile != null:
		_mobile.set_menu_open(false)
	if _mobile == null or not _mobile.is_touch_active():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ------------------------------------------------------------------ Âm thanh UI (Procedural WAV)

func _build_ui_audio() -> void:
	for i in 4:
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_sfx_players.append(p)
	_sfx_hover = _make_tone(0.014, 1380.0, 860.0, 0.22, 18.0)
	_sfx_click = _make_tone(0.028, 520.0, 210.0, 0.40, 14.0)
	_sfx_step = _make_tone(0.011, 1080.0, 920.0, 0.25, 22.0)
	_sfx_tab = _make_tone(0.042, 340.0, 620.0, 0.30, 10.0)


func _make_tone(dur: float, f0: float, f1: float, amp: float, decay: float) -> AudioStreamWAV:
	var rate: int = 44100
	var count: int = maxi(int(dur * float(rate)), 1)
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase: float = 0.0
	for i in count:
		var t: float = float(i) / float(rate)
		var u: float = float(i) / float(count)
		var freq: float = lerpf(f0, f1, u)
		phase += TAU * freq / float(rate)
		var env: float = minf(u * 14.0, 1.0) * exp(-decay * u)
		var sample: float = sin(phase) * env * amp
		var s16: int = clampi(int(round(sample * 32767.0)), -32768, 32767)
		data[i * 2] = s16 & 0xFF
		data[i * 2 + 1] = (s16 >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav


func _play_sfx(stream: AudioStreamWAV, vol_db: float = -8.0) -> void:
	if stream == null or _sfx_players.is_empty():
		return
	var p: AudioStreamPlayer = _sfx_players[_sfx_cursor]
	_sfx_cursor = (_sfx_cursor + 1) % _sfx_players.size()
	p.stream = stream
	p.volume_db = vol_db
	p.play()


# ------------------------------------------------------------------ Lưu / Nạp

func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	for k in s.keys():
		if cfg.has_section_key("settings", k):
			s[k] = cfg.get_value("settings", k, s[k])
	# Tương thích file cũ: "vsync" bool -> "vsync_mode" (bật = Thích ứng).
	if cfg.has_section_key("settings", "vsync") and not cfg.has_section_key("settings", "vsync_mode"):
		s["vsync_mode"] = 2 if bool(cfg.get_value("settings", "vsync", true)) else 0


func _save() -> void:
	var cfg := ConfigFile.new()
	for k in s.keys():
		cfg.set_value("settings", k, s[k])
	cfg.save(SAVE_PATH)


# ------------------------------------------------------------------ Áp dụng cài đặt

func _apply() -> void:
	if _mobile != null:
		_mobile.set_touch_mode(int(s["touch_mode"]))
	if _plane != null:
		_plane.mouse_sensitivity = 0.003 * float(s["mouse_sens"])
		_plane.invert_mouse_y = bool(s["invert_mouse_y"])
		_plane.invert_pitch = bool(s["invert_pitch"])
		_plane.assist_enabled = bool(s["assist"])
		_plane.camera_distance = float(s["cam_dist"])
		_plane.camera_fov_normal = float(s["fov"])
		_plane.camera_fov_fast = float(s["fov"]) + 16.0
	var grass := get_node_or_null("../Grass")
	if grass and int(grass.level) != int(s["grass"]):
		grass.set_level(int(s["grass"]))
	var skyw := get_node_or_null("../SkyWeather")
	if skyw != null:
		skyw.apply_cloud_quality(int(s["clouds"]))
	if _hud != null:
		_hud.show_hud = bool(s["show_hud"])
		_hud.hud_minimal = bool(s["hud_minimal"])
		_hud.show_minimap = bool(s["show_minimap"])
		_hud.units = int(s["units"])
	if _ocean != null and _ocean.has_method("set_wave_scale"):
		_ocean.set_wave_scale(float(s["waves"]))
	if _ocean != null and _ocean.has_method("set_quality") and int(s["ocean_q"]) != _applied_ocean_q:
		_applied_ocean_q = int(s["ocean_q"])
		_ocean.set_quality(_applied_ocean_q)
	if _plane != null:
		var model := _plane.get_node_or_null("Model")
		if model != null:
			model.outline_enabled = bool(s["outline"])
	if _sun != null:
		match int(s["shadows"]):
			0:
				_sun.shadow_enabled = false
			1:
				_sun.shadow_enabled = true
				_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				_sun.directional_shadow_max_distance = 240.0
			_:
				_sun.shadow_enabled = true
				_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				_sun.directional_shadow_max_distance = 320.0
	if _env != null:
		_env.ssao_enabled = bool(s["ssao"])
		_env.glow_enabled = bool(s["glow"])
		_env.fog_enabled = bool(s["fog"])
	var vp := get_viewport()
	vp.scaling_3d_scale = float(s["scale3d"])
	var use_scale: bool = float(s["scale3d"]) < 0.999
	if not use_scale or int(s["upscale"]) == 0:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	elif int(s["upscale"]) == 1:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	var msaa_modes := [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]
	vp.msaa_3d = msaa_modes[int(s["msaa"])]
	_apply_vsync(int(s["vsync_mode"]))
	var want_full: bool = bool(s["fullscreen"])
	var is_full: bool = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	if want_full != is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if want_full else DisplayServer.WINDOW_MODE_WINDOWED)
	if _audio != null and _audio.has_method("apply_volumes"):
		_audio.apply_volumes(float(s["vol_master"]), float(s["vol_engine"]), float(s["vol_wind"]), float(s["vol_amb"]))


# ------------------------------------------------------------------ Dựng UI chuẩn Rockstar

## 0 Tắt, 1 FIFO, 2 Thích ứng (nhả V-Sync khi rớt nhẹ), 3 Mailbox + tự giới hạn theo tần số quét.
func _apply_vsync(mode: int) -> void:
	Engine.max_fps = 0
	match mode:
		0:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		1:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
		2:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ADAPTIVE)
		_:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_MAILBOX)
			var hz: float = DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
			if hz <= 1.0:
				hz = 60.0
			Engine.max_fps = int(round(hz))


## Tên renderer đang chạy (d3d12 / vulkan) để hiển thị trong menu.
func _renderer_name() -> String:
	var method: String = str(ProjectSettings.get_setting("rendering/rendering_device/driver.windows", "d3d12"))
	var idx: int = OS.get_cmdline_args().find("--rendering-driver")
	if idx >= 0 and idx + 1 < OS.get_cmdline_args().size():
		method = OS.get_cmdline_args()[idx + 1]
	return "Direct3D 12" if method.to_lower() == "d3d12" else "Vulkan"


func _build_ui() -> void:
	if _built:
		return
	_built = true
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = COL_BG_DIM
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 72)
	margin.add_theme_constant_override("margin_right", 72)
	margin.add_theme_constant_override("margin_top", 46)
	margin.add_theme_constant_override("margin_bottom", 38)
	_root.add_child(margin)

	var root_vb := VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 18)
	margin.add_child(root_vb)

	# --- Header ---
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	root_vb.add_child(header)

	var title := Label.new()
	title.text = "WINDWARD HORIZON"
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", COL_TEXT)
	header.add_child(title)

	var sep_v := ColorRect.new()
	sep_v.custom_minimum_size = Vector2(2, 26)
	sep_v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep_v.color = Color(1, 1, 1, 0.25)
	header.add_child(sep_v)

	var sub := Label.new()
	sub.text = "TẠM DỪNG"
	sub.add_theme_font_size_override("font_size", 24)
	sub.add_theme_color_override("font_color", COL_MUTED)
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(sub)

	# --- Thanh Tab ngang ---
	var tab_wrap := VBoxContainer.new()
	tab_wrap.add_theme_constant_override("separation", 0)
	root_vb.add_child(tab_wrap)

	var tab_bar := HBoxContainer.new()
	tab_bar.add_theme_constant_override("separation", 34)
	tab_wrap.add_child(tab_bar)

	var tab_names := ["GAMEPLAY", "ĐỒ HỌA", "ĐIỀU KHIỂN", "ÂM THANH"]
	for i in tab_names.size():
		var tvb := VBoxContainer.new()
		tvb.add_theme_constant_override("separation", 6)
		tab_bar.add_child(tvb)

		var btn := Button.new()
		btn.text = tab_names[i]
		btn.flat = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.add_theme_font_size_override("font_size", 17)
		var empty_sb := StyleBoxEmpty.new()
		btn.add_theme_stylebox_override("normal", empty_sb)
		btn.add_theme_stylebox_override("hover", empty_sb)
		btn.add_theme_stylebox_override("pressed", empty_sb)
		btn.add_theme_stylebox_override("focus", empty_sb)
		var idx: int = i
		btn.pressed.connect(func(): _select_tab(idx))
		btn.mouse_entered.connect(func():
			if _tab_idx != idx:
				_play_sfx(_sfx_hover, -14.0))
		tvb.add_child(btn)
		_tab_buttons.append(btn)

		var ul := ColorRect.new()
		ul.custom_minimum_size = Vector2(0, 3)
		ul.color = COL_ACCENT
		tvb.add_child(ul)
		_tab_underlines.append(ul)

	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(0, 1)
	div.color = Color(1, 1, 1, 0.16)
	tab_wrap.add_child(div)

	# --- Thân 2 cột ---
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 28)
	root_vb.add_child(body)

	# Cột trái: Danh sách cài đặt
	var sc := ScrollContainer.new()
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_stretch_ratio = 1.55
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(sc)

	_left_list = VBoxContainer.new()
	_left_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_left_list.add_theme_constant_override("separation", 8)
	sc.add_child(_left_list)

	# Cột phải: Khung mô tả + wireframe máy bay
	var desc_panel := PanelContainer.new()
	desc_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	desc_panel.size_flags_stretch_ratio = 1.0
	var d_sb := StyleBoxFlat.new()
	d_sb.bg_color = COL_PANEL
	d_sb.set_corner_radius_all(2)
	d_sb.set_border_width_all(1)
	d_sb.border_color = COL_BORDER
	d_sb.set_content_margin_all(24.0)
	desc_panel.add_theme_stylebox_override("panel", d_sb)
	body.add_child(desc_panel)

	var dvb := VBoxContainer.new()
	dvb.add_theme_constant_override("separation", 12)
	desc_panel.add_child(dvb)

	_desc_title = Label.new()
	_desc_title.add_theme_font_size_override("font_size", 19)
	_desc_title.add_theme_color_override("font_color", COL_TEXT)
	dvb.add_child(_desc_title)

	var d_accent := ColorRect.new()
	d_accent.custom_minimum_size = Vector2(46, 2)
	d_accent.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	d_accent.color = COL_ACCENT
	dvb.add_child(d_accent)

	_desc_body = Label.new()
	_desc_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc_body.add_theme_font_size_override("font_size", 15)
	_desc_body.add_theme_color_override("font_color", COL_MUTED)
	dvb.add_child(_desc_body)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dvb.add_child(spacer)

	var blueprint := _PlaneBlueprint.new()
	blueprint.custom_minimum_size = Vector2(0, 170)
	dvb.add_child(blueprint)

	# --- Thanh chân trang (Footer Prompts) ---
	var foot_div := ColorRect.new()
	foot_div.custom_minimum_size = Vector2(0, 1)
	foot_div.color = Color(1, 1, 1, 0.14)
	root_vb.add_child(foot_div)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 28)
	root_vb.add_child(footer)

	_footer_prompt(footer, "ESC", "Tiếp tục", close_menu)
	_footer_prompt(footer, "R", "Về đường băng", func():
		if _plane != null:
			_plane.request_reset()
		close_menu())
	_footer_prompt(footer, "Q", "Thoát game", func(): get_tree().quit(), true)

	_select_tab(0, false)


func _footer_prompt(parent: Node, key_lbl: String, text_lbl: String, cb: Callable, danger: bool = false) -> void:
	var btn := Button.new()
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var empty := StyleBoxEmpty.new()
	btn.add_theme_stylebox_override("normal", empty)
	btn.add_theme_stylebox_override("hover", empty)
	btn.add_theme_stylebox_override("pressed", empty)
	btn.custom_minimum_size = Vector2(0, 32)
	parent.add_child(btn)

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 10)
	btn.add_child(hb)

	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b_sb := StyleBoxFlat.new()
	b_sb.bg_color = Color(COL_ACCENT.r, COL_ACCENT.g, COL_ACCENT.b, 0.16)
	b_sb.border_color = COL_DANGER if danger else COL_ACCENT
	b_sb.set_border_width_all(1)
	b_sb.set_corner_radius_all(2)
	b_sb.set_content_margin_all(4)
	b_sb.content_margin_left = 8
	b_sb.content_margin_right = 8
	badge.add_theme_stylebox_override("panel", b_sb)
	hb.add_child(badge)

	var kl := Label.new()
	kl.text = key_lbl
	kl.add_theme_font_size_override("font_size", 13)
	kl.add_theme_color_override("font_color", COL_DANGER if danger else COL_ACCENT)
	badge.add_child(kl)

	var tl := Label.new()
	tl.text = text_lbl
	tl.add_theme_font_size_override("font_size", 16)
	tl.add_theme_color_override("font_color", COL_TEXT)
	tl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(tl)

	btn.custom_minimum_size = Vector2(hb.get_combined_minimum_size().x + 12.0, 32)
	btn.mouse_entered.connect(func():
		_play_sfx(_sfx_hover, -13.0)
		tl.add_theme_color_override("font_color", COL_DANGER if danger else COL_ACCENT))
	btn.mouse_exited.connect(func():
		tl.add_theme_color_override("font_color", COL_TEXT))
	btn.pressed.connect(func():
		_play_sfx(_sfx_click, -6.0)
		cb.call())


func _select_tab(idx: int, play_sound: bool = true) -> void:
	_tab_idx = idx
	if play_sound:
		_play_sfx(_sfx_tab, -8.0)
	for i in _tab_buttons.size():
		var active: bool = (i == idx)
		_tab_buttons[i].add_theme_color_override("font_color", COL_TEXT if active else COL_MUTED)
		_tab_underlines[i].visible = active
	_rebuild_tab_content()


func _rebuild_tab_content() -> void:
	_active_row = null
	for c in _left_list.get_children():
		c.queue_free()
	match _tab_idx:
		0: _build_gameplay()
		1: _build_graphics()
		2: _build_controls()
		3: _build_audio()


# ------------------------------------------------------------------ Các dòng cài đặt chuẩn Rockstar

func _make_row(title: String, desc: String) -> HBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0, 46)
	panel.mouse_filter = Control.MOUSE_FILTER_PASS

	var normal_sb := StyleBoxFlat.new()
	normal_sb.bg_color = COL_ROW
	normal_sb.set_corner_radius_all(2)
	normal_sb.set_border_width_all(1)
	normal_sb.border_color = COL_BORDER
	normal_sb.content_margin_left = 18
	normal_sb.content_margin_right = 18
	normal_sb.content_margin_top = 8
	normal_sb.content_margin_bottom = 8

	var hover_sb := StyleBoxFlat.new()
	hover_sb.bg_color = COL_ROW_HOVER
	hover_sb.set_corner_radius_all(2)
	hover_sb.set_border_width_all(1)
	hover_sb.border_color = COL_ACCENT
	hover_sb.content_margin_left = 18
	hover_sb.content_margin_right = 18
	hover_sb.content_margin_top = 8
	hover_sb.content_margin_bottom = 8

	panel.add_theme_stylebox_override("panel", normal_sb)
	_left_list.add_child(panel)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	panel.add_child(hb)

	var lbl := Label.new()
	lbl.text = title
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.add_theme_font_size_override("font_size", 16)
	lbl.add_theme_color_override("font_color", COL_TEXT)
	hb.add_child(lbl)

	var on_focus := func():
		if _active_row != panel:
			if _active_row != null and is_instance_valid(_active_row):
				_active_row.add_theme_stylebox_override("panel", normal_sb)
			_active_row = panel
			panel.add_theme_stylebox_override("panel", hover_sb)
			_desc_title.text = title.to_upper()
			_desc_body.text = desc
			_play_sfx(_sfx_hover, -14.0)

	panel.mouse_entered.connect(on_focus)
	if _active_row == null:
		on_focus.call()

	return hb


func _row_toggle(title: String, key: String, desc: String, gfx: bool = false) -> void:
	var hb := _make_row(title, desc)
	var btn := Button.new()
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.custom_minimum_size = Vector2(110, 28)
	var empty := StyleBoxEmpty.new()
	btn.add_theme_stylebox_override("normal", empty)
	btn.add_theme_stylebox_override("hover", empty)
	btn.add_theme_stylebox_override("pressed", empty)
	hb.add_child(btn)

	var inner := HBoxContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.alignment = BoxContainer.ALIGNMENT_END
	inner.add_theme_constant_override("separation", 10)
	inner.set_anchors_preset(Control.PRESET_FULL_RECT)
	btn.add_child(inner)

	var state_lbl := Label.new()
	state_lbl.add_theme_font_size_override("font_size", 15)
	state_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(state_lbl)

	var pill := Panel.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.custom_minimum_size = Vector2(38, 20)
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(pill)

	var knob := ColorRect.new()
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	knob.custom_minimum_size = Vector2(14, 14)
	knob.size = Vector2(14, 14)
	pill.add_child(knob)

	var refresh := func():
		var on: bool = bool(s[key])
		state_lbl.text = "BẬT" if on else "TẮT"
		state_lbl.add_theme_color_override("font_color", COL_TEXT if on else COL_MUTED)
		var p_sb := StyleBoxFlat.new()
		p_sb.bg_color = COL_ACCENT if on else Color(0.15, 0.17, 0.22, 1.0)
		p_sb.border_color = COL_ACCENT if on else Color(1, 1, 1, 0.25)
		p_sb.set_border_width_all(1)
		p_sb.set_corner_radius_all(10)
		pill.add_theme_stylebox_override("panel", p_sb)
		knob.color = Color(0.05, 0.05, 0.07) if on else Color(0.85, 0.87, 0.90)
		knob.position = Vector2(21, 3) if on else Vector2(3, 3)

	refresh.call()
	btn.pressed.connect(func():
		s[key] = not bool(s[key])
		_play_sfx(_sfx_click, -6.0)
		refresh.call()
		if gfx:
			s["preset"] = 4
		_apply()
		_save())


func _row_slider(title: String, key: String, mn: float, mx: float, step: float, desc: String, fmt: String = "%.2f", gfx: bool = false) -> void:
	var hb := _make_row(title, desc)

	var sl := HSlider.new()
	sl.min_value = mn
	sl.max_value = mx
	sl.step = step
	sl.value = float(s[key])
	sl.custom_minimum_size = Vector2(210, 24)
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	var track_sb := StyleBoxFlat.new()
	track_sb.bg_color = Color(1, 1, 1, 0.16)
	track_sb.set_corner_radius_all(2)
	track_sb.content_margin_top = 3
	track_sb.content_margin_bottom = 3
	var fill_sb := StyleBoxFlat.new()
	fill_sb.bg_color = COL_ACCENT
	fill_sb.set_corner_radius_all(2)
	fill_sb.content_margin_top = 3
	fill_sb.content_margin_bottom = 3
	sl.add_theme_stylebox_override("slider", track_sb)
	sl.add_theme_stylebox_override("grabber_area", fill_sb)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill_sb)
	hb.add_child(sl)

	var val := Label.new()
	val.text = fmt % float(s[key])
	val.custom_minimum_size = Vector2(56, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	val.add_theme_font_size_override("font_size", 15)
	val.add_theme_color_override("font_color", COL_TEXT)
	hb.add_child(val)

	sl.value_changed.connect(func(v: float):
		s[key] = v
		val.text = fmt % v
		var now: int = Time.get_ticks_msec()
		if now - _last_step_ms > 28:
			_last_step_ms = now
			_play_sfx(_sfx_step, -13.0)
		if gfx:
			s["preset"] = 4
		_apply()
		_save())


func _row_stepper(title: String, key: String, items: Array, desc: String, gfx: bool = false, on_change: Callable = Callable()) -> void:
	var hb := _make_row(title, desc)

	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(box)

	var prev_b := _stepper_arrow("◀")
	var val_lbl := Label.new()
	val_lbl.custom_minimum_size = Vector2(130, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val_lbl.add_theme_font_size_override("font_size", 15)
	val_lbl.add_theme_color_override("font_color", COL_TEXT)
	var next_b := _stepper_arrow("▶")

	box.add_child(prev_b)
	box.add_child(val_lbl)
	box.add_child(next_b)

	var refresh := func():
		var idx: int = clampi(int(s[key]), 0, items.size() - 1)
		val_lbl.text = str(items[idx])

	refresh.call()
	var step_fn := func(delta_idx: int):
		var cur: int = int(s[key])
		var nxt: int = posmod(cur + delta_idx, items.size())
		s[key] = nxt
		_play_sfx(_sfx_click, -6.0)
		refresh.call()
		if on_change.is_valid():
			on_change.call(nxt)
		else:
			if gfx:
				s["preset"] = 4
			_apply()
			_save()

	prev_b.pressed.connect(func(): step_fn.call(-1))
	next_b.pressed.connect(func(): step_fn.call(1))


func _stepper_arrow(sym: String) -> Button:
	var b := Button.new()
	b.text = sym
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(28, 28)
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_color_override("font_color", COL_MUTED)
	b.add_theme_color_override("font_hover_color", COL_ACCENT)
	var empty := StyleBoxEmpty.new()
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", empty)
	b.add_theme_stylebox_override("pressed", empty)
	return b


# ------------------------------------------------------------------ Nội dung từng Tab

func _build_gameplay() -> void:
	_row_toggle("Hỗ trợ lái (Assist) — phím T", "assist",
		"Tự động cân bằng cánh và ổn định hướng bay khi thả tay điều khiển. Tắt Assist để thực hiện các pha nhào lộn tự do và cảm giác lái thuần cơ học.")
	_row_toggle("Đảo chiều W/S (W = chúi mũi)", "invert_pitch",
		"Đổi chiều điều khiển độ ngóc mũi theo chuẩn cần lái máy bay thật: nhấn W để chúi mũi xuống, nhấn S để kéo mũi lên.")
	_row_slider("Độ nhạy chuột", "mouse_sens", 0.2, 3.0, 0.05,
		"Điều chỉnh tốc độ xoay camera tự do xung quanh máy bay khi di chuyển chuột.")
	_row_toggle("Đảo trục Y của chuột", "invert_mouse_y",
		"Đảo ngược hướng nhìn lên/xuống khi rê chuột theo chiều dọc.")
	_row_slider("Khoảng cách camera (m)", "cam_dist", 6.0, 30.0, 0.5,
		"Khoảng cách từ góc nhìn người chơi tới thân máy bay ở góc nhìn thứ ba.", "%.1f")
	_row_slider("Góc nhìn FOV", "fov", 55.0, 100.0, 1.0,
		"Độ rộng trường nhìn (Field of View). FOV lớn cho cảm giác tốc độ cao hơn.", "%.0f")
	_row_toggle("Giao diện HUD tối giản", "hud_minimal",
		"Bật để dùng giao diện tối giản sạch sẽ (thanh độ cao dọc, minimap gọn, ẩn đồng hồ dư). Tắt để hiển thị đầy đủ toàn bộ đồng hồ buồng lái.")
	_row_toggle("Hiện HUD (phím H)", "show_hud",
		"Bật hoặc tắt toàn bộ thông số hiển thị trên màn hình khi bay (có thể bật/tắt nhanh bằng phím H).")
	_row_toggle("Hiện Minimap", "show_minimap",
		"Hiển thị bản đồ thu nhỏ hòn đảo và vị trí đường băng ở góc dưới bên trái.")
	_row_stepper("Đơn vị tốc độ", "units", ["km/h", "knots", "mph"],
		"Chuyển đổi đơn vị đo vận tốc trên HUD giữa Kilômét/giờ, Hải lý/giờ (Knots) hoặc Dặm/giờ.")


func _build_graphics() -> void:
	_row_stepper("Chất lượng tổng thể", "preset", ["Thấp", "Trung bình", "Cao", "Cực cao", "Tùy chỉnh"],
		"Áp dụng nhanh cấu hình đồ họa phù hợp với phần cứng. Thay đổi từng mục bên dưới sẽ tự chuyển về Tùy chỉnh.",
		false, func(i: int):
			if i < PRESETS.size():
				for k in PRESETS[i].keys():
					s[k] = PRESETS[i][k]
				_apply()
				_save()
				_rebuild_tab_content.call_deferred()
			else:
				_save())
	_row_slider("Độ phân giải 3D", "scale3d", 0.5, 1.0, 0.05,
		"Tỷ lệ render thế giới 3D. Giảm xuống 0.75–0.85 để tăng FPS đáng kể mà vẫn giữ giao diện 2D sắc nét.", "%.2f", true)
	_row_stepper("Upscaler (khi < 1.0)", "upscale", ["Bilinear", "AMD FSR 1.0", "AMD FSR 2.2"],
		"Thuật toán phóng đại khi Độ phân giải 3D nhỏ hơn 1.0. AMD FSR 2.2 (temporal) nét gần như native ở 0.78 và khử răng cưa luôn — rẻ nhất cho GPU yếu.", true)
	_row_stepper("Khử răng cưa (MSAA)", "msaa", ["Tắt", "2x", "4x", "8x"],
		"Làm mịn các cạnh răng cưa trên cánh máy bay và đường băng. Mức 2x–4x cân bằng tốt giữa đẹp và FPS.", true)
	_row_stepper("Bóng đổ", "shadows", ["Tắt", "Thấp", "Cao"],
		"Bóng đổ PSSM 2 tầng, tầm xa 240–320 m, chỉ cây gần đổ bóng — giảm mạnh tải GPU trên GTX 750 Ti.", true)
	_row_stepper("Chất lượng nước", "ocean_q", ["Thấp", "Trung bình", "Cao", "Cực cao"],
		"Độ chi tiết phản chiếu, bọt sóng và đổ bóng trên mặt đại dương.", true)
	_row_stepper("Cỏ OpenGrass", "grass", ["Tắt", "Thấp", "Vừa", "Cao", "Cực cao"],
		"Cỏ cao thảo nguyên (2.1 m) và hoa dại trên đảo chính. Mức Vừa cân bằng cho GTX 750 Ti; mức Cao/Cực cao dày hơn nhưng nặng GPU hơn.", true)
	_row_stepper("Mây trời (Sky3D)", "clouds", ["Phẳng (nhẹ)", "3 bước", "5 bước", "8 bước"],
		"Mây cumulus kiểu Sky3D (2 lát noise 2D). 3 bước là mức Vừa; 5–8 bước đẹp hơn nhưng nặng GPU. Radiance 32/32/64/128 và chỉ vẽ lại 2 giây/lần.", true)
	_row_slider("Độ cao sóng biển", "waves", 0.2, 1.4, 0.05,
		"Điều chỉnh biên độ nhấp nhô của sóng biển xung quanh đảo.", "%.2f", true)
	_row_toggle("Viền toon cho máy bay", "outline",
		"Bật nét viền đen phong cách hoạt hình (cel-shading outline) bao quanh thân máy bay.", true)
	_row_toggle("SSAO (đổ bóng khe)", "ssao",
		"Tạo bóng tối mềm tại các khe tiếp xúc để tăng chiều sâu không gian.", true)
	_row_toggle("Glow / Bloom", "glow",
		"Hiệu ứng quầng sáng nhẹ tại các vùng nắng gắt và đèn đường băng.", true)
	_row_toggle("Sương mù chiều sâu", "fog",
		"Tạo lớp sương chân trời giúp khung cảnh rộng lớn và có chiều sâu hơn.", true)
	_row_toggle("Toàn màn hình", "fullscreen",
		"Chuyển đổi giữa chế độ toàn màn hình (Fullscreen) và cửa sổ.")
	_row_stepper("Đồng bộ khung hình (V-Sync)", "vsync_mode",
		["Tắt", "Bật (FIFO)", "Thích ứng", "Mailbox + giới hạn FPS"],
		"FIFO cứng dễ tụt 60 → 30 Hz khi một frame trễ. 'Thích ứng' tự nhả V-Sync khi rớt nhẹ; 'Mailbox' không xếp hàng frame và tự đặt Engine.max_fps bằng tần số quét màn hình.")
	var info := _make_row("Kết xuất & Vulkan",
		"Đang chạy: %s. Mặc định Windows là Direct3D 12. Đổi bằng tham số khởi động --rendering-driver d3d12 / vulkan, hoặc thử --rendering-method mobile / gl_compatibility. Nếu Vulkan bị khựng, kiểm tra lớp overlay đang hook vào game: OBS, Steam Overlay, NVIDIA App/GeForce Experience, Medal. Tắt overlay của chúng hoặc thử Direct3D 12. Xem tools/test_renderers.bat." % _renderer_name())
	var badge := Label.new()
	badge.text = _renderer_name()
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge.add_theme_font_size_override("font_size", 15)
	badge.add_theme_color_override("font_color", COL_ACCENT)
	info.add_child(badge)


func _build_controls() -> void:
	_row_stepper("Nút cảm ứng (Mobile)", "touch_mode", ["Tự động", "Bật", "Tắt"],
		"Tự động: hiện nút khi chạy trên điện thoại hoặc khi chạm màn hình, tự ẩn khi bấm bàn phím vật lý. Chọn Bật để hiện cả trên PC khi test.")
	var rows: Array = [
		["Shift / Ctrl", "Tăng / giảm ga", "Giữ Shift để đẩy công suất động cơ lên 100% khi cất cánh; giữ Ctrl để giảm ga khi tiếp đất."],
		["W / S (hoặc ↑ ↓)", "Ngóc mũi / chúc mũi", "Điều khiển độ cao mũi máy bay (có thể đảo chiều trong tab Gameplay)."],
		["A / D (hoặc ← →)", "Nghiêng trái / phải", "Nghiêng cánh để vào cua. Kết hợp nhẹ Q/E để rẽ mượt hơn."],
		["Q / E", "Đạp lái (Rudder)", "Bẻ lái bánh mũi khi chạy trên đường băng và điều chỉnh hướng ngang trên không."],
		["F", "Flaps: OFF → ½ → FULL", "Mở cánh tà giúp tăng lực nâng khi cất cánh và giảm tốc độ an toàn khi hạ cánh."],
		["Space", "Phanh / Hãm tốc", "Bật phanh khí trên không và phanh bánh khi tiếp đất trên đường băng."],
		["T", "Bật / tắt Assist", "Chuyển nhanh giữa chế độ hỗ trợ cân bằng và chế độ lái tự do."],
		["Chuột / Cuộn / C", "Nhìn quanh & Zoom", "Rê chuột để quan sát 360°, cuộn để zoom, nhấn C để đưa camera về sau đuôi."],
		["H / F3", "Ẩn HUD / Debug", "Nhấn H để ẩn toàn bộ giao diện chụp ảnh đẹp; nhấn F3 để xem thông số hiệu năng."],
		["R / ESC", "Tua lại / Menu", "Nhấn R để tua lại vài giây, nhấn nhiều lần để lùi xa hơn."],
	]
	for item in rows:
		var hb := _make_row(item[0], item[2])
		var lbl := Label.new()
		lbl.text = item[1]
		lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lbl.add_theme_font_size_override("font_size", 15)
		lbl.add_theme_color_override("font_color", COL_ACCENT)
		hb.add_child(lbl)


func _build_audio() -> void:
	_row_slider("Âm lượng tổng", "vol_master", 0.0, 1.0, 0.05,
		"Điều chỉnh mức âm lượng tổng thể của toàn bộ trò chơi bao gồm cả âm thanh giao diện.")
	_row_slider("Động cơ", "vol_engine", 0.0, 1.0, 0.05,
		"Âm thanh tiếng nổ động cơ cánh quạt và độ gầm theo vòng tua RPM.")
	_row_slider("Gió & khí động học", "vol_wind", 0.0, 1.0, 0.05,
		"Tiếng gió rít theo vận tốc bay và tiếng rung cánh khi gần ngưỡng Stall.")
	_row_slider("Môi trường (sóng, hải âu)", "vol_amb", 0.0, 1.0, 0.05,
		"Âm thanh sóng biển vỗ bờ và tiếng chim hải âu khi bay gần mặt nước.")


# ------------------------------------------------------------------ Vẽ wireframe máy bay góc dưới cột mô tả

class _PlaneBlueprint extends Control:
	func _draw() -> void:
		var c := size * 0.5 + Vector2(0.0, 10.0)
		var col := Color(1.0, 1.0, 1.0, 0.24)
		var acc := Color(0.96, 0.65, 0.14, 0.50)
		# Cánh chính
		draw_line(c + Vector2(-115, -18), c + Vector2(115, -18), col, 1.5)
		draw_line(c + Vector2(-115, -18), c + Vector2(-108, 4), col, 1.5)
		draw_line(c + Vector2(115, -18), c + Vector2(108, 4), col, 1.5)
		draw_line(c + Vector2(-108, 4), c + Vector2(108, 4), col, 1.5)
		# Thân
		draw_line(c + Vector2(-12, -46), c + Vector2(12, -46), col, 1.5)
		draw_line(c + Vector2(-12, -46), c + Vector2(-8, 52), col, 1.5)
		draw_line(c + Vector2(12, -46), c + Vector2(8, 52), col, 1.5)
		# Cánh đuôi
		draw_line(c + Vector2(-42, 42), c + Vector2(42, 42), col, 1.5)
		draw_line(c + Vector2(-42, 42), c + Vector2(-36, 54), col, 1.5)
		draw_line(c + Vector2(42, 42), c + Vector2(36, 54), col, 1.5)
		draw_line(c + Vector2(-36, 54), c + Vector2(36, 54), col, 1.5)
		# Đuôi đứng & chong chóng
		draw_line(c + Vector2(0, 26), c + Vector2(0, 56), acc, 2.0)
		draw_line(c + Vector2(-24, -52), c + Vector2(24, -52), acc, 2.0)
		draw_circle(c + Vector2(0, -52), 3.0, acc)
