extends CanvasLayer
## PauseMenu.gd - Menu tạm dừng / Cài đặt (nhấn ESC). Dựng hoàn toàn bằng code.
## Tab: Gameplay | Đồ họa | Điều khiển (hướng dẫn phím) | Âm thanh. Cài đặt lưu ở user://settings.cfg.

const SAVE_PATH := "user://settings.cfg"

@export var plane_path: NodePath = ^"../PlayerPlane"
@export var hud_path: NodePath = ^"../FlightHUD"
@export var ocean_path: NodePath = ^"../Ocean"
@export var sun_path: NodePath = ^"../Sun"
@export var env_path: NodePath = ^"../WorldEnvironment"

var s: Dictionary = {
	"mouse_sens": 1.0, "invert_mouse_y": false, "invert_pitch": false, "assist": true,
	"cam_dist": 13.0, "fov": 72.0,
	"show_hud": true, "show_minimap": true, "units": 0,
	"preset": 2, "shadows": 2, "ssao": true, "glow": true, "fog": true, "waves": 0.75,
	"scale3d": 1.0, "upscale": 0, "msaa": 1, "ocean_q": 2, "outline": true, "vsync": true, "fullscreen": false,
	"vol_master": 0.85, "vol_engine": 0.9, "vol_wind": 0.8, "vol_amb": 0.8,
}

# Preset chất lượng: Thấp / Trung bình / Cao / Cực cao (4 = Tùy chỉnh)
const PRESETS := [
	{"shadows": 1, "ssao": false, "glow": false, "fog": true, "waves": 0.6, "scale3d": 0.75, "upscale": 1, "msaa": 0, "ocean_q": 0, "outline": false},
	{"shadows": 1, "ssao": false, "glow": true, "fog": true, "waves": 0.7, "scale3d": 0.9, "upscale": 1, "msaa": 0, "ocean_q": 1, "outline": true},
	{"shadows": 2, "ssao": true, "glow": true, "fog": true, "waves": 0.75, "scale3d": 1.0, "upscale": 0, "msaa": 1, "ocean_q": 2, "outline": true},
	{"shadows": 2, "ssao": true, "glow": true, "fog": true, "waves": 0.85, "scale3d": 1.0, "upscale": 0, "msaa": 2, "ocean_q": 3, "outline": true},
]

var _plane: Node
var _hud: Node
var _ocean: Node
var _sun: DirectionalLight3D
var _env: Environment
var _root: Control
var _built: bool = false
var _audio: Node
var _gfx_box: VBoxContainer
var _preset_opt: OptionButton
var _applied_ocean_q: int = -1


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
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
	_build_ui()
	_root.visible = false
	_apply()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _root != null and _root.visible:
			close_menu()
		else:
			open_menu()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and _root != null and not _root.visible:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func open_menu() -> void:
	_root.visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close_menu() -> void:
	_root.visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ------------------------------------------------------------------ lưu / nạp

func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	for k in s.keys():
		if cfg.has_section_key("settings", k):
			s[k] = cfg.get_value("settings", k, s[k])


func _save() -> void:
	var cfg := ConfigFile.new()
	for k in s.keys():
		cfg.set_value("settings", k, s[k])
	cfg.save(SAVE_PATH)


# ------------------------------------------------------------------ áp dụng cài đặt

func _apply() -> void:
	if _plane != null:
		_plane.mouse_sensitivity = 0.003 * float(s["mouse_sens"])
		_plane.invert_mouse_y = bool(s["invert_mouse_y"])
		_plane.invert_pitch = bool(s["invert_pitch"])
		_plane.assist_enabled = bool(s["assist"])
		_plane.camera_distance = float(s["cam_dist"])
		_plane.camera_fov_normal = float(s["fov"])
		_plane.camera_fov_fast = float(s["fov"]) + 16.0
	if _hud != null:
		_hud.show_hud = bool(s["show_hud"])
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
				_sun.directional_shadow_max_distance = 500.0
			_:
				_sun.shadow_enabled = true
				_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
				_sun.directional_shadow_max_distance = 1600.0
	if _env != null:
		_env.ssao_enabled = bool(s["ssao"])
		_env.glow_enabled = bool(s["glow"])
		_env.fog_enabled = bool(s["fog"])
	var vp := get_viewport()
	vp.scaling_3d_scale = float(s["scale3d"])
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if (int(s["upscale"]) == 1 and float(s["scale3d"]) < 0.999) else Viewport.SCALING_3D_MODE_BILINEAR
	var msaa_modes := [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]
	vp.msaa_3d = msaa_modes[int(s["msaa"])]
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(s["vsync"]) else DisplayServer.VSYNC_DISABLED)
	var want_full: bool = bool(s["fullscreen"])
	var is_full: bool = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	if want_full != is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if want_full else DisplayServer.WINDOW_MODE_WINDOWED)
	if _audio != null and _audio.has_method("apply_volumes"):
		_audio.apply_volumes(float(s["vol_master"]), float(s["vol_engine"]), float(s["vol_wind"]), float(s["vol_amb"]))


# ------------------------------------------------------------------ dựng UI

func _build_ui() -> void:
	if _built:
		return
	_built = true
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.01, 0.04, 0.08, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(860.0, 600.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.11, 0.16, 0.97)
	sb.set_corner_radius_all(14)
	sb.set_border_width_all(2)
	sb.border_color = Color(0.35, 1.0, 0.8, 0.55)
	sb.set_content_margin_all(22.0)
	panel.add_theme_stylebox_override("panel", sb)
	center.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	panel.add_child(vb)

	var title := Label.new()
	title.text = "WINDWARD HORIZON  —  TẠM DỪNG"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Color(0.45, 1.0, 0.85))
	vb.add_child(title)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_font_size_override("font_size", 18)
	vb.add_child(tabs)

	_tab_gameplay(_new_tab(tabs, "Gameplay"))
	_tab_graphics(_new_tab(tabs, "Đồ họa"))
	_tab_controls(_new_tab(tabs, "Điều khiển"))
	_tab_audio(_new_tab(tabs, "Âm thanh"))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	vb.add_child(row)
	_button(row, "▶  Tiếp tục (ESC)", close_menu)
	_button(row, "↺  Về đường băng", func():
		if _plane != null:
			_plane.request_reset()
		close_menu())
	_button(row, "✕  Thoát game", func(): get_tree().quit())


func _new_tab(tabs: TabContainer, tab_name: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = tab_name
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(sc)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 14)
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_right", 14)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	m.add_child(v)
	return v


func _button(parent: Node, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(cb)
	parent.add_child(b)


func _row(parent: Node, text: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 16)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(290, 0)
	l.add_theme_font_size_override("font_size", 17)
	r.add_child(l)
	parent.add_child(r)
	return r


func _slider(parent: Node, text: String, key: String, mn: float, mx: float, step: float, fmt: String = "%.2f", gfx: bool = false) -> void:
	var r := _row(parent, text)
	var sl := HSlider.new()
	sl.min_value = mn
	sl.max_value = mx
	sl.step = step
	sl.value = float(s[key])
	sl.custom_minimum_size = Vector2(300, 26)
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(sl)
	var val := Label.new()
	val.text = fmt % float(s[key])
	val.custom_minimum_size = Vector2(70, 0)
	r.add_child(val)
	sl.value_changed.connect(func(v: float):
		s[key] = v
		val.text = fmt % v
		if gfx:
			_mark_custom()
		_apply()
		_save())


func _check(parent: Node, text: String, key: String, gfx: bool = false) -> void:
	var r := _row(parent, text)
	var c := CheckButton.new()
	c.button_pressed = bool(s[key])
	c.toggled.connect(func(on: bool):
		s[key] = on
		if gfx:
			_mark_custom()
		_apply()
		_save())
	r.add_child(c)


func _option(parent: Node, text: String, key: String, items: Array, gfx: bool = false) -> void:
	var r := _row(parent, text)
	var o := OptionButton.new()
	for it in items:
		o.add_item(it)
	o.selected = int(s[key])
	o.custom_minimum_size = Vector2(220, 0)
	o.item_selected.connect(func(i: int):
		s[key] = i
		if gfx:
			_mark_custom()
		_apply()
		_save())
	r.add_child(o)


func _mark_custom() -> void:
	s["preset"] = 4
	if _preset_opt != null:
		_preset_opt.select(4)


func _heading(parent: Node, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 19)
	l.add_theme_color_override("font_color", Color(0.45, 1.0, 0.85))
	parent.add_child(l)


func _tab_gameplay(v: VBoxContainer) -> void:
	_heading(v, "Bay")
	_check(v, "Hỗ trợ lái (Assist) — phím T", "assist")
	_check(v, "Đảo chiều W/S (W = chúi mũi)", "invert_pitch")
	_heading(v, "Camera & chuột")
	_slider(v, "Độ nhạy chuột", "mouse_sens", 0.2, 3.0, 0.05)
	_check(v, "Đảo trục Y của chuột", "invert_mouse_y")
	_slider(v, "Khoảng cách camera (m)", "cam_dist", 6.0, 30.0, 0.5, "%.1f")
	_slider(v, "Góc nhìn FOV", "fov", 55.0, 100.0, 1.0, "%.0f")
	_heading(v, "Giao diện")
	_check(v, "Hiện bảng đồng hồ (phím H)", "show_hud")
	_check(v, "Hiện minimap", "show_minimap")
	_option(v, "Đơn vị tốc độ", "units", ["km/h", "knots", "mph"])


func _tab_graphics(v: VBoxContainer) -> void:
	_gfx_box = v
	_fill_graphics()


func _fill_graphics() -> void:
	var v: VBoxContainer = _gfx_box
	for c in v.get_children():
		c.queue_free()
	_heading(v, "Chất lượng tổng thể")
	var r := _row(v, "Preset")
	_preset_opt = OptionButton.new()
	for it in ["Thấp", "Trung bình", "Cao", "Cực cao", "Tùy chỉnh"]:
		_preset_opt.add_item(it)
	_preset_opt.selected = int(s["preset"])
	_preset_opt.custom_minimum_size = Vector2(220, 0)
	_preset_opt.item_selected.connect(func(i: int):
		s["preset"] = i
		if i < PRESETS.size():
			for k in PRESETS[i].keys():
				s[k] = PRESETS[i][k]
			_apply()
			_save()
			_fill_graphics.call_deferred()
		else:
			_save())
	r.add_child(_preset_opt)
	_heading(v, "Hiệu năng")
	_slider(v, "Độ phân giải 3D", "scale3d", 0.5, 1.0, 0.05, "%.2f", true)
	_option(v, "Upscaler (khi < 1.0)", "upscale", ["Bilinear", "AMD FSR 1.0"], true)
	_option(v, "Khử răng cưa (MSAA)", "msaa", ["Tắt", "2x", "4x", "8x"], true)
	_option(v, "Bóng đổ", "shadows", ["Tắt", "Thấp", "Cao"], true)
	_heading(v, "Hiệu ứng")
	_option(v, "Chất lượng nước", "ocean_q", ["Thấp (nhẹ nhất)", "Trung bình", "Cao", "Cực cao"], true)
	_slider(v, "Độ cao sóng biển", "waves", 0.2, 1.4, 0.05, "%.2f", true)
	_check(v, "Viền toon cho máy bay", "outline", true)
	_check(v, "SSAO (đổ bóng khe)", "ssao", true)
	_check(v, "Glow / bloom", "glow", true)
	_check(v, "Sương mù chiều sâu", "fog", true)
	_heading(v, "Cửa sổ")
	_check(v, "Toàn màn hình", "fullscreen")
	_check(v, "V-Sync", "vsync")
	var hint := Label.new()
	hint.text = "Mẹo: F3 trong game hiện FPS, thời gian CPU/GPU, draw call để kiểm tra hiệu năng."
	hint.modulate = Color(1, 1, 1, 0.6)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(hint)


func _tab_audio(v: VBoxContainer) -> void:
	_heading(v, "Âm lượng")
	_slider(v, "Tổng", "vol_master", 0.0, 1.0, 0.05)
	_slider(v, "Động cơ", "vol_engine", 0.0, 1.0, 0.05)
	_slider(v, "Gió & khí động học", "vol_wind", 0.0, 1.0, 0.05)
	_slider(v, "Môi trường (sóng, hải âu)", "vol_amb", 0.0, 1.0, 0.05)


func _tab_controls(v: VBoxContainer) -> void:
	_heading(v, "Phím điều khiển")
	var rows: Array = [
		["Shift / Ctrl", "Tăng / giảm ga"],
		["W / S  (hoặc ↑ ↓)", "Ngóc mũi / chúc mũi"],
		["A / D  (hoặc ← →)", "Nghiêng trái / phải"],
		["Q / E", "Đạp lái trái / phải (bẻ lái bánh mũi khi chạy đất)"],
		["F", "Flaps: OFF → ½ → FULL"],
		["Space", "Phanh"],
		["T", "Bật / tắt hỗ trợ lái (Assist)"],
		["Xoay chuột", "Nhìn quanh (tự về giữa sau ~2.5 giây)"],
		["Lăn chuột", "Zoom camera"],
		["C", "Đặt lại camera"],
		["H", "Ẩn / hiện bảng đồng hồ"],
		["F3", "Bảng thông số hiệu năng (FPS, CPU/GPU, draw call)"],
		["R", "Về đường băng (cũng dùng khi máy bay chìm nước / lật úp)"],
		["ESC", "Mở / đóng menu này"],
	]
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 40)
	g.add_theme_constant_override("v_separation", 8)
	v.add_child(g)
	for r in rows:
		var k := Label.new()
		k.text = r[0]
		k.add_theme_font_size_override("font_size", 17)
		k.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35))
		k.custom_minimum_size = Vector2(240, 0)
		g.add_child(k)
		var d := Label.new()
		d.text = r[1]
		d.add_theme_font_size_override("font_size", 17)
		g.add_child(d)
	_heading(v, "Cất cánh nhanh")
	var tip := Label.new()
	tip.text = "1) Giữ SHIFT tới 100% ga.   2) Chạy thẳng, giữ hướng bằng Q/E.\n3) Qua ~110 km/h máy bay tự nhấc mũi (hoặc nhấn W nhẹ).\nHạ cánh: giảm ga, flaps FULL (F), tiếp đất ~90 km/h rồi giữ Space để phanh. Chạm nước là máy bay chìm - nhấn R để quay lại."
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.custom_minimum_size = Vector2(740, 0)
	tip.add_theme_font_size_override("font_size", 16)
	v.add_child(tip)
