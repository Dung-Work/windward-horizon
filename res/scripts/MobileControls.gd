extends CanvasLayer
## MobileControls.gd - Nút bấm cảm ứng đa chạm cho Android / iOS / Web mobile.
## Tự nhận diện thông minh giữa cảm ứng và bàn phím (touch_mode: 0=Tự động, 1=Bật, 2=Tắt).

const COL_BG := Color(0.04, 0.06, 0.10, 0.46)
const COL_BG_ACTIVE := Color(0.96, 0.65, 0.14, 0.48)
const COL_BORDER := Color(1.0, 1.0, 1.0, 0.24)
const COL_BORDER_ACTIVE := Color(0.96, 0.65, 0.14, 0.95)
const COL_TEXT := Color(0.96, 0.97, 0.99, 0.92)

var touch_mode: int = 0 # 0 = Tự động, 1 = Bật, 2 = Tắt
var pause_menu: Node = null

var _root: Control
var _menu_open: bool = false
var _auto_show: bool = false
var _buttons: Array[Dictionary] = [] # {rect: Control, action: String, tap: bool, bg: Panel, touches: Dictionary, mouse_down: bool}
var _active_touch_counts: Dictionary = {} # action -> int


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_auto_show = _detect_initial_touch()
	_build_ui()
	_refresh_visibility()


func _detect_initial_touch() -> bool:
	if OS.has_feature("android") or OS.has_feature("ios"):
		return true
	if OS.has_feature("web") and DisplayServer.is_touchscreen_available():
		return true
	return DisplayServer.is_touchscreen_available() and not OS.has_feature("pc")


func set_touch_mode(mode: int) -> void:
	touch_mode = clampi(mode, 0, 2)
	_refresh_visibility()


func set_menu_open(is_open: bool) -> void:
	_menu_open = is_open
	if is_open:
		_release_all()
	_refresh_visibility()


func is_touch_active() -> bool:
	if touch_mode == 1:
		return true
	if touch_mode == 2:
		return false
	return _auto_show


func _refresh_visibility() -> void:
	var should_show := is_touch_active() and not _menu_open
	if _root != null:
		_root.visible = should_show
	if not should_show:
		_release_all()


func _input(event: InputEvent) -> void:
	# Nhận diện thông minh khi đang ở chế độ Tự động (0)
	if touch_mode == 0:
		if event is InputEventScreenTouch or event is InputEventScreenDrag:
			if not _auto_show:
				_auto_show = true
				_refresh_visibility()
		elif event is InputEventKey and event.pressed and not event.echo:
			if event.keycode != KEY_BACK and event.keycode != KEY_VOLUMEUP and event.keycode != KEY_VOLUMEDOWN:
				if _auto_show:
					_auto_show = false
					_refresh_visibility()

	if _root == null or not _root.visible:
		return

	if event is InputEventScreenTouch:
		var idx: int = event.index
		var pos: Vector2 = event.position
		if event.pressed:
			for entry in _buttons:
				if _hit(entry["rect"], pos):
					_press_entry(entry, idx, false)
		else:
			for entry in _buttons:
				if entry["touches"].has(idx):
					_release_entry(entry, idx, false)
	elif event is InputEventScreenDrag:
		var idx: int = event.index
		var pos: Vector2 = event.position
		for entry in _buttons:
			var inside := _hit(entry["rect"], pos)
			var held: bool = entry["touches"].has(idx)
			if inside and not held and not entry["tap"]:
				_press_entry(entry, idx, false)
			elif not inside and held:
				_release_entry(entry, idx, false)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		# Cho phép test bằng chuột khi người dùng chọn "Bật" trên PC
		var pos: Vector2 = event.position
		if event.pressed:
			for entry in _buttons:
				if _hit(entry["rect"], pos):
					_press_entry(entry, -1, true)
					get_viewport().set_input_as_handled()
		else:
			for entry in _buttons:
				if entry["mouse_down"]:
					_release_entry(entry, -1, true)


func _hit(ctrl: Control, pos: Vector2) -> bool:
	return ctrl.get_global_rect().grow(6.0).has_point(pos)


func _press_entry(entry: Dictionary, touch_id: int, is_mouse: bool) -> void:
	if is_mouse:
		if entry["mouse_down"]:
			return
		entry["mouse_down"] = true
	else:
		if entry["touches"].has(touch_id):
			return
		entry["touches"][touch_id] = true

	_set_style(entry["bg"], true)
	var act: String = entry["action"]
	if act == "__pause__":
		if pause_menu != null and pause_menu.has_method("open_menu"):
			pause_menu.open_menu()
		return

	if entry["tap"]:
		Input.action_press(act)
		get_tree().create_timer(0.08).timeout.connect(func():
			Input.action_release(act))
		return

	var c: int = int(_active_touch_counts.get(act, 0)) + 1
	_active_touch_counts[act] = c
	if c == 1:
		Input.action_press(act)


func _release_entry(entry: Dictionary, touch_id: int, is_mouse: bool) -> void:
	if is_mouse:
		if not entry["mouse_down"]:
			return
		entry["mouse_down"] = false
	else:
		if not entry["touches"].has(touch_id):
			return
		entry["touches"].erase(touch_id)

	var still_held: bool = entry["mouse_down"] or not entry["touches"].is_empty()
	_set_style(entry["bg"], still_held)

	var act: String = entry["action"]
	if act == "__pause__" or entry["tap"]:
		return
	var c: int = maxi(int(_active_touch_counts.get(act, 0)) - 1, 0)
	_active_touch_counts[act] = c
	if c == 0:
		Input.action_release(act)


func _release_all() -> void:
	for entry in _buttons:
		entry["touches"].clear()
		entry["mouse_down"] = false
		_set_style(entry["bg"], false)
	for act in _active_touch_counts.keys():
		Input.action_release(act)
	_active_touch_counts.clear()


func _make_style(active: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = COL_BG_ACTIVE if active else COL_BG
	sb.border_color = COL_BORDER_ACTIVE if active else COL_BORDER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(16)
	return sb


func _set_style(panel: Panel, active: bool) -> void:
	panel.add_theme_stylebox_override("panel", _make_style(active))


func _add_btn(parent: Control, label_text: String, action: String, anchor_pos: Vector2, offset_pos: Vector2, btn_size: Vector2, font_sz: int = 22, tap: bool = false) -> void:
	var panel := Panel.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.anchor_left = anchor_pos.x
	panel.anchor_right = anchor_pos.x
	panel.anchor_top = anchor_pos.y
	panel.anchor_bottom = anchor_pos.y
	panel.offset_left = offset_pos.x
	panel.offset_top = offset_pos.y
	panel.offset_right = offset_pos.x + btn_size.x
	panel.offset_bottom = offset_pos.y + btn_size.y
	_set_style(panel, false)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", font_sz)
	lbl.add_theme_color_override("font_color", COL_TEXT)
	panel.add_child(lbl)
	parent.add_child(panel)

	_buttons.append({
		"rect": panel,
		"action": action,
		"tap": tap,
		"bg": panel,
		"touches": {},
		"mouse_down": false,
	})


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Cụm trái (D-Pad lái máy bay: pitch + roll)
	var bl := Vector2(0.0, 1.0)
	_add_btn(_root, "▲", "pitch_up", bl, Vector2(118, -280), Vector2(84, 84), 28)
	_add_btn(_root, "▼", "pitch_down", bl, Vector2(118, -104), Vector2(84, 84), 28)
	_add_btn(_root, "◀", "roll_left", bl, Vector2(28, -192), Vector2(84, 84), 28)
	_add_btn(_root, "▶", "roll_right", bl, Vector2(208, -192), Vector2(84, 84), 28)

	# Rudder nhẹ phía trên D-Pad
	_add_btn(_root, "Q", "yaw_left", bl, Vector2(36, -346), Vector2(72, 54), 20)
	_add_btn(_root, "E", "yaw_right", bl, Vector2(212, -346), Vector2(72, 54), 20)

	# Cụm phải (Ga + Phanh + Flaps)
	var br := Vector2(1.0, 1.0)
	_add_btn(_root, "GA +", "throttle_up", br, Vector2(-128, -286), Vector2(98, 92), 20)
	_add_btn(_root, "GA −", "throttle_down", br, Vector2(-128, -118), Vector2(98, 86), 20)
	_add_btn(_root, "PHANH", "air_brake", br, Vector2(-246, -118), Vector2(104, 86), 17)
	_add_btn(_root, "FLAPS", "flaps_toggle", br, Vector2(-246, -214), Vector2(104, 72), 17, true)

	# Góc trên phải (Tua lại + Menu Cài đặt)
	var tr := Vector2(1.0, 0.0)
	_add_btn(_root, "II", "__pause__", tr, Vector2(-84, 24), Vector2(60, 56), 22, true)
	_add_btn(_root, "↺", "reset_plane", tr, Vector2(-156, 24), Vector2(60, 56), 24, true)
