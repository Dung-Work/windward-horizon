extends Control
## HudCanvas.gd - Bảng đồng hồ bay vẽ bằng code: la bàn, địa bình nhân tạo, đồng hồ tốc độ / độ cao,
## VSI, ga, G, AoA, trạng thái, minimap, cảnh báo.

const COL_MAIN := Color(0.92, 1.0, 0.96, 0.96)
const COL_DIM := Color(0.92, 1.0, 0.96, 0.42)
const COL_ACC := Color(0.35, 1.0, 0.80, 1.0)
const COL_WARN := Color(1.0, 0.36, 0.26, 1.0)
const COL_AMBER := Color(1.0, 0.78, 0.25, 1.0)
const COL_BG := Color(0.02, 0.06, 0.10, 0.46)
const MAP_RECT := Rect2(-1500.0, -1100.0, 3000.0, 3000.0)
const MAP_RES := 250

var plane: RigidBody3D
var terrain: Node
var show_minimap: bool = true
var units: int = 0          # 0 km/h, 1 knots, 2 mph
var elapsed: float = 0.0

var _font: Font
var _map_tex: ImageTexture
var _chip_style := StyleBoxFlat.new()
var _panel_style := StyleBoxFlat.new()
var _blink: float = 0.0
var _redraw_acc: float = 0.0
var show_debug: bool = false
var _audio: Node


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fit()
	get_viewport().size_changed.connect(_fit)
	_font = ThemeDB.fallback_font
	_chip_style.set_corner_radius_all(6)
	_chip_style.set_border_width_all(1)
	_panel_style.bg_color = COL_BG
	_panel_style.set_corner_radius_all(10)
	_panel_style.set_border_width_all(1)
	_panel_style.border_color = Color(1, 1, 1, 0.18)
	if terrain != null and terrain.has_method("_height"):
		_build_map()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3:
		show_debug = not show_debug
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), show_debug)


func _process(delta: float) -> void:
	elapsed += delta
	_blink += delta
	# vẽ lại HUD ở 30 Hz (giảm tải CPU: ~200 lệnh vẽ + Geometry2D mỗi lần)
	_redraw_acc += delta
	if _redraw_acc >= 1.0 / 30.0:
		_redraw_acc = 0.0
		queue_redraw()


func _fit() -> void:
	# Control đặt trực tiếp dưới CanvasLayer không có anchor => tự khớp theo viewport ảo (canvas_items)
	position = Vector2.ZERO
	size = get_viewport().get_visible_rect().size


# ------------------------------------------------------------------ helpers

func _txt(t: String, pos: Vector2, size: int, col: Color = COL_MAIN, align: int = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0) -> void:
	draw_string_outline(_font, pos, t, align, width, size, maxi(size / 7, 2), Color(0, 0, 0, 0.75))
	draw_string(_font, pos, t, align, width, size, col)


func _spd_val(ms: float) -> float:
	match units:
		1: return ms * 1.94384
		2: return ms * 2.23694
	return ms * 3.6


func _spd_unit() -> String:
	return ["km/h", "kt", "mph"][units]


func _chip(text: String, rect: Rect2, on: bool, col: Color = COL_ACC) -> void:
	_chip_style.bg_color = Color(col.r, col.g, col.b, 0.28) if on else Color(0, 0, 0, 0.35)
	_chip_style.border_color = col if on else Color(1, 1, 1, 0.18)
	draw_style_box(_chip_style, rect)
	_txt(text, Vector2(rect.position.x, rect.position.y + rect.size.y * 0.72), 15, COL_MAIN if on else COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x)


func _dial_angle(frac: float) -> float:
	# quét 270°, bắt đầu 135° (dưới-trái), chiều kim đồng hồ
	return deg_to_rad(135.0 + 270.0 * clampf(frac, 0.0, 1.0))


# ------------------------------------------------------------------ vẽ

func _draw() -> void:
	if plane == null or not is_instance_valid(plane):
		return
	var sz: Vector2 = size
	var t: Transform3D = plane.global_transform
	var fwd: Vector3 = -t.basis.z
	var pitch: float = rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))
	var bank: float = plane.bank_angle_deg
	var heading: float = fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)
	var speed: float = plane.current_speed
	var vs: float = plane.linear_velocity.y

	_draw_heading_tape(Vector2(sz.x * 0.5, 34.0), heading)
	_draw_attitude(Vector2(sz.x * 0.5, sz.y - 128.0), 92.0, pitch, bank)
	_draw_speed_dial(Vector2(168.0, sz.y - 150.0), 108.0, speed)
	_draw_alt_dial(Vector2(sz.x - 168.0, sz.y - 150.0), 108.0, plane.current_altitude, plane.agl, vs)
	_draw_status(Vector2(sz.x * 0.5, sz.y - 258.0))
	_draw_side_gauges(sz)
	if show_minimap:
		_draw_minimap(Rect2(24.0, 24.0, 210.0, 210.0), heading)
	_draw_rpm(Vector2(sz.x * 0.5 - 232.0, sz.y - 96.0), 52.0)
	_draw_top_right(sz)
	_draw_warnings(sz, vs)
	_draw_toast(sz)
	if show_debug:
		_draw_debug()
	_draw_wreck(sz)


func _draw_heading_tape(c: Vector2, heading: float) -> void:
	var w: float = 430.0
	var ppd: float = 6.0
	draw_style_box(_panel_style, Rect2(c.x - w * 0.5 - 6.0, c.y - 20.0, w + 12.0, 44.0))
	var d0: int = int(floor((heading - w * 0.5 / ppd) / 5.0)) * 5
	var d1: int = int(ceil((heading + w * 0.5 / ppd) / 5.0)) * 5
	var cards := {0: "N", 90: "E", 180: "S", 270: "W"}
	var d: int = d0
	while d <= d1:
		var x: float = c.x + (float(d) - heading) * ppd
		if absf(x - c.x) < w * 0.5:
			var dd: int = ((d % 360) + 360) % 360
			var major: bool = dd % 10 == 0
			draw_line(Vector2(x, c.y + 4.0), Vector2(x, c.y + (14.0 if major else 9.0)), COL_MAIN if major else COL_DIM, 2.0 if major else 1.0)
			if dd % 30 == 0:
				var lbl: String = cards.get(dd, "%03d" % dd)
				_txt(lbl, Vector2(x - 20.0, c.y - 2.0), 17, COL_ACC if cards.has(dd) else COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 40.0)
		d += 5
	draw_colored_polygon(PackedVector2Array([Vector2(c.x - 7.0, c.y + 26.0), Vector2(c.x + 7.0, c.y + 26.0), Vector2(c.x, c.y + 15.0)]), COL_AMBER)
	_txt("%03d°" % int(round(heading)), Vector2(c.x - 30.0, c.y + 48.0), 18, COL_AMBER, HORIZONTAL_ALIGNMENT_CENTER, 60.0)


func _draw_attitude(c: Vector2, r: float, pitch: float, bank: float) -> void:
	var ppd: float = 2.6
	var rot: float = -deg_to_rad(bank)
	var oy: float = pitch * ppd
	var circle := PackedVector2Array()
	for i in 72:
		var a: float = TAU * float(i) / 72.0
		circle.append(Vector2(cos(a), sin(a)) * r)
	var sky_rect := PackedVector2Array([Vector2(-3.0 * r, -4.0 * r), Vector2(3.0 * r, -4.0 * r), Vector2(3.0 * r, oy), Vector2(-3.0 * r, oy)])
	var gnd_rect := PackedVector2Array([Vector2(-3.0 * r, oy), Vector2(3.0 * r, oy), Vector2(3.0 * r, 4.0 * r), Vector2(-3.0 * r, 4.0 * r)])

	draw_set_transform(c, rot, Vector2.ONE)
	for poly in Geometry2D.intersect_polygons(circle, sky_rect):
		draw_colored_polygon(poly, Color(0.22, 0.48, 0.80, 0.70))
	for poly in Geometry2D.intersect_polygons(circle, gnd_rect):
		draw_colored_polygon(poly, Color(0.40, 0.30, 0.18, 0.72))
	draw_line(Vector2(-r, oy), Vector2(r, oy), COL_MAIN, 2.0)
	# thang pitch
	for p in range(-30, 31, 5):
		if p == 0:
			continue
		var y: float = oy - float(p) * ppd
		if absf(y) > r - 22.0:
			continue
		var half: float = 26.0 if p % 10 == 0 else 13.0
		draw_line(Vector2(-half, y), Vector2(half, y), COL_MAIN, 1.5)
		if p % 10 == 0:
			_txt(str(absi(p)), Vector2(half + 4.0, y + 5.0), 13, COL_DIM)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# vành + thang bank
	draw_arc(c, r, 0.0, TAU, 72, Color(1, 1, 1, 0.55), 3.0)
	for b in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var a2: float = deg_to_rad(float(b) - 90.0)
		var len2: float = 12.0 if b % 30 == 0 else 7.0
		draw_line(c + Vector2(cos(a2), sin(a2)) * (r + 2.0), c + Vector2(cos(a2), sin(a2)) * (r + 2.0 + len2), COL_MAIN, 2.0)
	var pa: float = rot - PI * 0.5
	var tip: Vector2 = c + Vector2(cos(pa), sin(pa)) * (r - 2.0)
	var dirv: Vector2 = Vector2(cos(pa), sin(pa))
	var perp: Vector2 = Vector2(-dirv.y, dirv.x)
	draw_colored_polygon(PackedVector2Array([tip, tip - dirv * 14.0 + perp * 7.0, tip - dirv * 14.0 - perp * 7.0]), COL_AMBER)
	# biểu tượng máy bay cố định
	draw_line(c + Vector2(-46.0, 0.0), c + Vector2(-16.0, 0.0), COL_AMBER, 4.0)
	draw_line(c + Vector2(16.0, 0.0), c + Vector2(46.0, 0.0), COL_AMBER, 4.0)
	draw_line(c + Vector2(-16.0, 0.0), c + Vector2(-16.0, 9.0), COL_AMBER, 4.0)
	draw_line(c + Vector2(16.0, 0.0), c + Vector2(16.0, 9.0), COL_AMBER, 4.0)
	draw_circle(c, 3.5, COL_AMBER)


func _draw_speed_dial(c: Vector2, r: float, speed: float) -> void:
	var max_v: float = [400.0, 215.0, 250.0][units]
	var v: float = _spd_val(speed)
	draw_circle(c, r + 10.0, COL_BG)
	draw_arc(c, r, _dial_angle(0.0), _dial_angle(1.0), 80, COL_DIM, 4.0)
	# vùng an toàn: stall -> overspeed
	var stall_v: float = _spd_val(15.0 * 1.15)
	var over_v: float = _spd_val(112.0)
	draw_arc(c, r - 8.0, _dial_angle(0.0), _dial_angle(stall_v / max_v), 20, COL_WARN, 4.0)
	draw_arc(c, r - 8.0, _dial_angle(stall_v / max_v), _dial_angle(over_v / max_v), 60, Color(0.3, 0.9, 0.5, 0.8), 4.0)
	draw_arc(c, r - 8.0, _dial_angle(over_v / max_v), _dial_angle(1.0), 20, COL_AMBER, 4.0)
	var step: float = [20.0, 10.0, 10.0][units]
	var n: int = int(max_v / step)
	for i in n + 1:
		var f: float = float(i) * step / max_v
		var a: float = _dial_angle(f)
		var dirv := Vector2(cos(a), sin(a))
		var major: bool = i % 5 == 0
		draw_line(c + dirv * (r - (22.0 if major else 15.0)), c + dirv * (r - 2.0), COL_MAIN if major else COL_DIM, 2.0 if major else 1.0)
		if major:
			_txt(str(int(float(i) * step)), c + dirv * (r - 36.0) + Vector2(-20.0, 5.0), 14, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 40.0)
	var na: float = _dial_angle(v / max_v)
	var nd := Vector2(cos(na), sin(na))
	draw_line(c - nd * 12.0, c + nd * (r - 20.0), COL_AMBER, 4.0)
	draw_circle(c, 7.0, COL_AMBER)
	_txt("%d" % int(round(v)), c + Vector2(-50.0, 56.0), 30, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 100.0)
	_txt(_spd_unit(), c + Vector2(-40.0, 76.0), 14, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 80.0)
	_txt("TỐC ĐỘ", c + Vector2(-40.0, -r * 0.45), 13, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 80.0)

	# thanh ga
	var bx: float = c.x + r + 28.0
	var by: float = c.y - 70.0
	draw_style_box(_panel_style, Rect2(bx - 8.0, by - 8.0, 30.0, 156.0))
	draw_rect(Rect2(bx, by, 14.0, 140.0), Color(0, 0, 0, 0.45))
	var th: float = plane.throttle
	draw_rect(Rect2(bx, by + 140.0 * (1.0 - th), 14.0, 140.0 * th), COL_ACC if th < 0.92 else COL_AMBER)
	_txt("GA", Vector2(bx - 14.0, by + 162.0), 14, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 42.0)
	_txt("%d%%" % int(round(th * 100.0)), Vector2(bx - 18.0, by - 14.0), 14, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 50.0)


func _draw_alt_dial(c: Vector2, r: float, alt: float, agl: float, vs: float) -> void:
	draw_circle(c, r + 10.0, COL_BG)
	draw_arc(c, r, _dial_angle(0.0), _dial_angle(1.0), 80, COL_DIM, 4.0)
	for i in 41:
		var a: float = _dial_angle(float(i) / 40.0)
		var dirv := Vector2(cos(a), sin(a))
		var major: bool = i % 4 == 0
		draw_line(c + dirv * (r - (22.0 if major else 13.0)), c + dirv * (r - 2.0), COL_MAIN if major else COL_DIM, 2.0 if major else 1.0)
		if major and i < 40:
			_txt(str(i / 4), c + dirv * (r - 36.0) + Vector2(-10.0, 5.0), 15, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 20.0)
	var a_h: float = _dial_angle(fposmod(alt, 1000.0) / 1000.0)
	var a_t: float = _dial_angle(fposmod(alt, 10000.0) / 10000.0)
	draw_line(c, c + Vector2(cos(a_h), sin(a_h)) * (r - 22.0), COL_AMBER, 4.0)
	draw_line(c, c + Vector2(cos(a_t), sin(a_t)) * (r - 56.0), COL_MAIN, 6.0)
	draw_circle(c, 7.0, COL_AMBER)
	_txt("%d" % int(round(alt)), c + Vector2(-50.0, 56.0), 30, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 100.0)
	_txt("m", c + Vector2(-40.0, 76.0), 14, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 80.0)
	_txt("ĐỘ CAO", c + Vector2(-40.0, -r * 0.45), 13, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 80.0)
	var agl_col: Color = COL_WARN if (agl < 40.0 and not plane.is_on_ground) else COL_ACC
	_txt("RA %d m" % int(round(agl)), c + Vector2(-50.0, -r * 0.45 + 24.0), 14, agl_col, HORIZONTAL_ALIGNMENT_CENTER, 100.0)

	# VSI
	var bx: float = c.x - r - 46.0
	var by: float = c.y - 70.0
	draw_style_box(_panel_style, Rect2(bx - 12.0, by - 8.0, 34.0, 156.0))
	draw_line(Vector2(bx + 5.0, by), Vector2(bx + 5.0, by + 140.0), COL_DIM, 2.0)
	for k in range(-10, 11, 5):
		var yy: float = by + 70.0 - float(k) * 7.0
		draw_line(Vector2(bx - 2.0, yy), Vector2(bx + 12.0, yy), COL_MAIN if k == 0 else COL_DIM, 2.0 if k == 0 else 1.0)
	var vy: float = by + 70.0 - clampf(vs, -10.0, 10.0) * 7.0
	draw_colored_polygon(PackedVector2Array([Vector2(bx + 20.0, vy), Vector2(bx + 8.0, vy - 7.0), Vector2(bx + 8.0, vy + 7.0)]), COL_AMBER)
	_txt("%+.1f" % vs, Vector2(bx - 20.0, by + 162.0), 14, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 52.0)
	_txt("VS m/s", Vector2(bx - 24.0, by - 14.0), 12, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 60.0)


func _draw_status(c: Vector2) -> void:
	var w: float = 96.0
	var h: float = 28.0
	var gap: float = 8.0
	var items: Array = [
		["FLAPS " + ["OFF", "½", "FULL"][plane.flap_level], plane.flap_level > 0, COL_ACC],
		["PHANH", plane.is_air_braking, COL_AMBER],
		["ASSIST", plane.assist_enabled, COL_ACC],
	]
	var total: float = float(items.size()) * w + float(items.size() - 1) * gap
	var x: float = c.x - total * 0.5
	for it in items:
		_chip(it[0], Rect2(x, c.y, w, h), it[1], it[2])
		x += w + gap


func _draw_side_gauges(sz: Vector2) -> void:
	# G-meter (phải) + AoA (phải)
	var x: float = sz.x - 76.0
	var y: float = sz.y * 0.5 - 150.0
	draw_style_box(_panel_style, Rect2(x - 30.0, y - 24.0, 92.0, 300.0))
	var g: float = plane.g_force
	var gcol: Color = COL_MAIN
	if g > 5.0 or g < -1.5:
		gcol = COL_WARN
	elif g > 3.5:
		gcol = COL_AMBER
	_txt("G", Vector2(x - 6.0, y - 4.0), 14, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 36.0)
	_txt("%.1f" % g, Vector2(x - 20.0, y + 28.0), 26, gcol, HORIZONTAL_ALIGNMENT_CENTER, 64.0)
	# AoA
	var top: float = y + 60.0
	var hh: float = 190.0
	var aoa: float = plane.aoa_deg
	draw_rect(Rect2(x + 6.0, top, 10.0, hh), Color(0, 0, 0, 0.45))
	var crit: float = plane.aoa_critical_deg
	var amin: float = -8.0
	var amax: float = 24.0
	var f_of := func(v: float) -> float: return clampf((v - amin) / (amax - amin), 0.0, 1.0)
	var y_of := func(v: float) -> float: return top + hh * (1.0 - float(f_of.call(v)))
	draw_rect(Rect2(x + 6.0, y_of.call(amax), 10.0, y_of.call(crit) - y_of.call(amax)), Color(1.0, 0.3, 0.2, 0.8))
	draw_rect(Rect2(x + 6.0, y_of.call(crit), 10.0, y_of.call(crit * 0.75) - y_of.call(crit)), Color(1.0, 0.78, 0.25, 0.8))
	draw_rect(Rect2(x + 6.0, y_of.call(crit * 0.75), 10.0, y_of.call(amin) - y_of.call(crit * 0.75)), Color(0.3, 0.9, 0.5, 0.55))
	var my: float = y_of.call(aoa)
	draw_colored_polygon(PackedVector2Array([Vector2(x + 2.0, my), Vector2(x - 12.0, my - 7.0), Vector2(x - 12.0, my + 7.0)]), COL_AMBER)
	_txt("AoA", Vector2(x - 12.0, top - 6.0), 13, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 40.0)
	_txt("%.0f°" % aoa, Vector2(x - 20.0, top + hh + 20.0), 15, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 60.0)


func _draw_top_right(sz: Vector2) -> void:
	var fps: int = int(Engine.get_frames_per_second())
	var mins: int = int(elapsed) / 60
	var secs: int = int(elapsed) % 60
	draw_style_box(_panel_style, Rect2(sz.x - 214.0, 16.0, 198.0, 86.0))
	_txt("FPS %d" % fps, Vector2(sz.x - 202.0, 40.0), 17, COL_ACC if fps >= 50 else COL_AMBER)
	_txt("%02d:%02d" % [mins, secs], Vector2(sz.x - 110.0, 40.0), 17, COL_MAIN)
	var p: Vector3 = plane.global_position
	_txt("X %d  Z %d" % [int(p.x), int(p.z)], Vector2(sz.x - 202.0, 66.0), 15, COL_DIM)
	_txt("ESC Menu  ·  F3 Debug", Vector2(sz.x - 202.0, 92.0), 14, COL_DIM)


func _draw_warnings(sz: Vector2, vs: float) -> void:
	var msg: String = ""
	var col: Color = COL_WARN
	if plane.is_spinning:
		msg = "SPIN! THẢ PHÍM - ĐẠP LÁI NGƯỢC HƯỚNG XOAY"
	elif plane.is_stalling:
		msg = "STALL - CHÚC MŨI & TĂNG GA"
	elif not plane.is_on_ground and plane.agl < 60.0 and vs < -6.0:
		msg = "PULL UP"
	elif plane.g_force > 6.0:
		msg = "G QUÁ CAO"
		col = COL_AMBER
	elif plane.current_speed > 112.0:
		msg = "QUÁ TỐC ĐỘ"
		col = COL_AMBER
	if plane.wrecked:
		msg = ""
	if msg != "" and fmod(_blink, 0.7) < 0.45:
		_txt(msg, Vector2(0.0, 150.0), 30, col, HORIZONTAL_ALIGNMENT_CENTER, sz.x)


func _draw_toast(sz: Vector2) -> void:
	if plane.wrecked or elapsed > 16.0 or (plane.throttle > 0.6 and not plane.is_on_ground):
		return
	var a: float = clampf((16.0 - elapsed) / 3.0, 0.0, 1.0)
	var lines: Array = [
		"Giữ SHIFT để tăng ga  •  quá ~110 km/h máy bay tự cất cánh (hoặc nhấn W)",
		"Xoay chuột để nhìn quanh  •  ESC: Menu, hướng dẫn phím & cài đặt",
	]
	var y: float = sz.y - 292.0
	for l in lines:
		_txt(l, Vector2(0.0, y), 18, Color(1, 1, 1, a), HORIZONTAL_ALIGNMENT_CENTER, sz.x)
		y += 24.0


# ------------------------------------------------------------------ minimap

func _build_map() -> void:
	var img := Image.create(MAP_RES, MAP_RES, false, Image.FORMAT_RGBA8)
	var step := Vector2(MAP_RECT.size.x / float(MAP_RES), MAP_RECT.size.y / float(MAP_RES))
	for j in MAP_RES:
		for i in MAP_RES:
			var x: float = MAP_RECT.position.x + (float(i) + 0.5) * step.x
			var z: float = MAP_RECT.position.y + (float(j) + 0.5) * step.y
			var h: float = terrain._height(x, z)
			img.set_pixel(i, j, _map_color(h))
	_map_tex = ImageTexture.create_from_image(img)


func _map_color(h: float) -> Color:
	if h < -22.0:
		return Color(0.03, 0.10, 0.22)
	if h < -1.0:
		return Color(0.03, 0.10, 0.22).lerp(Color(0.16, 0.58, 0.68), smoothstep(-22.0, -1.0, h))
	if h < 2.2:
		return Color(0.88, 0.80, 0.58)
	if h < 28.0:
		return Color(0.20, 0.46, 0.16).lerp(Color(0.42, 0.55, 0.22), smoothstep(4.0, 28.0, h))
	if h < 60.0:
		return Color(0.42, 0.55, 0.22).lerp(Color(0.48, 0.42, 0.34), smoothstep(28.0, 60.0, h))
	return Color(0.48, 0.42, 0.34).lerp(Color(0.95, 0.96, 1.0), smoothstep(60.0, 95.0, h))


func _draw_minimap(rect: Rect2, heading: float) -> void:
	draw_rect(rect.grow(4.0), Color(0, 0, 0, 0.55))
	var range_m: float = 1100.0     # nửa cạnh cửa sổ (m)
	var p: Vector3 = plane.global_position
	var win := Rect2(p.x - range_m, p.z - range_m, range_m * 2.0, range_m * 2.0)
	draw_rect(rect, Color(0.03, 0.10, 0.22))
	if _map_tex != null:
		var vis: Rect2 = win.intersection(MAP_RECT)
		if vis.size.x > 1.0 and vis.size.y > 1.0:
			var k: float = rect.size.x / win.size.x
			var dst := Rect2(rect.position + (vis.position - win.position) * k, vis.size * k)
			var s: float = float(MAP_RES) / MAP_RECT.size.x
			var src := Rect2((vis.position - MAP_RECT.position) * s, vis.size * s)
			draw_texture_rect_region(_map_tex, dst, src)
	# đường băng
	var k2: float = rect.size.x / win.size.x
	var rw0: Vector2 = rect.position + (Vector2(0.0, -470.0) - Vector2(win.position.x, win.position.y)) * k2
	var rw1: Vector2 = rect.position + (Vector2(0.0, 310.0) - Vector2(win.position.x, win.position.y)) * k2
	var inside := func(v: Vector2) -> bool: return rect.has_point(v)
	if inside.call(rw0) and inside.call(rw1):
		draw_line(rw0, rw1, Color(0.1, 0.1, 0.12), 4.0)
		draw_line(rw0, rw1, Color(0.95, 0.95, 0.95), 1.5)
	draw_rect(rect, Color(1, 1, 1, 0.5), false, 2.0)
	# máy bay (mũi theo hướng bay)
	var cpos: Vector2 = rect.get_center()
	var hr: float = deg_to_rad(heading) - PI * 0.5
	var d := Vector2(cos(hr), sin(hr))
	var pr := Vector2(-d.y, d.x)
	draw_colored_polygon(PackedVector2Array([cpos + d * 11.0, cpos - d * 8.0 + pr * 7.0, cpos - d * 4.0, cpos - d * 8.0 - pr * 7.0]), COL_AMBER)
	_txt("N", Vector2(rect.position.x + rect.size.x * 0.5 - 8.0, rect.position.y + 18.0), 15, COL_ACC, HORIZONTAL_ALIGNMENT_CENTER, 16.0)


func _draw_rpm(c: Vector2, r: float) -> void:
	draw_circle(c, r + 8.0, COL_BG)
	draw_arc(c, r, _dial_angle(0.0), _dial_angle(1.0), 48, COL_DIM, 3.0)
	var rpm: float = plane.engine_rpm
	var max_v: float = 3200.0
	draw_arc(c, r - 6.0, _dial_angle(2700.0 / max_v), _dial_angle(1.0), 12, COL_WARN, 4.0)
	for i in 9:
		var a: float = _dial_angle(float(i) * 400.0 / max_v)
		var dirv := Vector2(cos(a), sin(a))
		draw_line(c + dirv * (r - 12.0), c + dirv * (r - 2.0), COL_MAIN, 2.0)
	var na: float = _dial_angle(rpm / max_v)
	draw_line(c, c + Vector2(cos(na), sin(na)) * (r - 10.0), COL_AMBER if rpm < 2700.0 else COL_WARN, 3.0)
	draw_circle(c, 5.0, COL_AMBER)
	_txt("%d" % int(round(rpm / 10.0) * 10.0), c + Vector2(-35.0, 34.0), 17, COL_MAIN, HORIZONTAL_ALIGNMENT_CENTER, 70.0)
	_txt("RPM", c + Vector2(-20.0, 52.0), 12, COL_DIM, HORIZONTAL_ALIGNMENT_CENTER, 40.0)


func _reset_key_text() -> String:
	for ev in InputMap.action_get_events("reset_plane"):
		if ev is InputEventKey:
			var k: InputEventKey = ev
			var code: int = k.physical_keycode if k.physical_keycode != 0 else k.keycode
			return OS.get_keycode_string(code)
	return "R"


func _draw_wreck(sz: Vector2) -> void:
	if not plane.wrecked:
		return
	# vài giây đầu để người chơi nhìn máy bay chìm; sau đó mới hiện hướng dẫn
	var a: float = clampf((plane.wreck_time - 2.0) / 0.7, 0.0, 1.0)
	if a <= 0.0:
		return
	var w: float = 640.0
	var h: float = 150.0
	var rect := Rect2(sz.x * 0.5 - w * 0.5, sz.y * 0.36 - h * 0.5, w, h)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.07, 0.12, 0.82 * a)
	sb.set_corner_radius_all(14)
	sb.set_border_width_all(2)
	sb.border_color = Color(COL_WARN.r, COL_WARN.g, COL_WARN.b, a)
	draw_style_box(sb, rect)
	var title: String = "MÁY BAY ĐÃ CHÌM XUỐNG NƯỚC" if plane.wreck_reason == "water" else "MÁY BAY BỊ LẬT ÚP"
	_txt(title, Vector2(rect.position.x, rect.position.y + 50.0), 30, Color(COL_WARN.r, COL_WARN.g, COL_WARN.b, a), HORIZONTAL_ALIGNMENT_CENTER, w)
	_txt("Nhấn  [ %s ]  để quay lại đường băng" % _reset_key_text(), Vector2(rect.position.x, rect.position.y + 100.0), 24, Color(1, 1, 1, a), HORIZONTAL_ALIGNMENT_CENTER, w)
	_txt("ESC: Menu / Cài đặt", Vector2(rect.position.x, rect.position.y + 130.0), 15, Color(1, 1, 1, 0.55 * a), HORIZONTAL_ALIGNMENT_CENTER, w)


func _draw_debug() -> void:
	if _audio == null and plane != null:
		_audio = plane.get_parent().get_node_or_null("AircraftAudio")
	var vp: RID = get_viewport().get_viewport_rid()
	var gpu_ms: float = RenderingServer.viewport_get_measured_render_time_gpu(vp)
	var cpu_ms: float = RenderingServer.viewport_get_measured_render_time_cpu(vp)
	var lines: Array[String] = [
		"FPS %d   frame %.1f ms" % [Engine.get_frames_per_second(), Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0],
		"render CPU %.2f ms   GPU %.2f ms" % [cpu_ms, gpu_ms],
		"physics %.2f ms" % (Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0),
		"draw calls %d   objects %d" % [Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)],
		"triangles %dk   VRAM %d MB" % [int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0), int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)],
		"audio script %.3f ms" % (_audio.get_cpu_ms() if _audio != null else 0.0),
	]
	var y: float = 52.0
	draw_style_box(_panel_style, Rect2(244.0, 28.0, 330.0, 28.0 + 24.0 * float(lines.size())))
	_txt("DEBUG (F3)", Vector2(256.0, 50.0), 15, COL_AMBER)
	for l in lines:
		y += 24.0
		_txt(l, Vector2(256.0, y), 15, COL_MAIN)
