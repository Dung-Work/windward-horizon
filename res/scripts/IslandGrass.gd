extends Node3D
## Cỏ đa mẫu cho ĐẢO CHÍNH dựa trên OpenGrass (MIT, javimosch): https://github.com/javimosch/opengrass
## • 2 lớp: cỏ cao thảo nguyên (2.1 m, có bông) + hoa dại (1.0 m) — mỗi lớp là 1 OpenGrass3D.
## • OpenGrass tự chia ô 8–10 m bám camera, tự thưa/LOD theo khoảng cách và tự che ô sau đồi (horizon culling).
## • Heightmap + mask sinh một lần lúc tải từ IslandTerrain._height: cỏ chỉ mọc trên đất liền, không mọc trên đường băng.
## • Ngủ hoàn toàn khi camera ra ngoài đảo hoặc bay cao để không tốn GPU/CPU.
## • set_level(): Tắt / Thấp / Vừa / Cao / Cực cao; set_wind(): nhận gió thật từ SkyWeather.

const TERRAIN_RECT := Rect2(-900.0, -1350.0, 1800.0, 2500.0)
const MIN_H := -60.0
const MAX_H := 160.0
const MAP_SIZE := 256
const GRASS_MIN_H := 3.9
const GRASS_MAX_H := 34.0
const RUNWAY_Z_MIN := -470.0
const RUNWAY_Z_MAX := 310.0
const WIND_DIR := Vector2(0.82, 0.57)

# [density_scale, radius (m), full_density_distance (m), lod_bias]
const LEVELS := [
	[0.0, 0.0, 0.0, 0],
	[0.30, 45.0, 7.0, 1],
	[0.50, 70.0, 9.0, 1],
	[0.80, 90.0, 11.0, 0],
	[1.10, 110.0, 13.0, 0],
]

# Mỗi lớp lấy một phần density_scale để tổng mật độ tương đương 1 lớp OpenGrass.
const LAYERS := [
	{
		"name": "TallGrass", "preset": "steppe", "share": 0.70, "radius_scale": 1.0, "tile": 12.0,
		"overrides": {
			"density": 100.0, "blade_height": 1.2, "blade_width": 0.055, "clumping": 0.42, "dryness": 0.35,
			"root_color": Color(0.19, 0.28, 0.07), "tip_color": Color(0.50, 0.57, 0.21), "dry_color": Color(0.76, 0.64, 0.33),
			"seed_heads": 0.10, "head_shape": 0, "head_color": Color(0.90, 0.82, 0.56), "head_color_2": Color(0.80, 0.66, 0.38),
			"backlight": 1.0, "arch": 0.55, "flexibility": 1.0,
		},
	},
	{
		"name": "WildFlowers", "preset": "wildflowers", "share": 0.30, "radius_scale": 0.5, "tile": 8.0,
		"overrides": {
			"density": 70.0, "blade_height": 0.7, "blade_width": 0.045, "clumping": 0.5, "dryness": 0.10,
			"root_color": Color(0.06, 0.13, 0.04), "tip_color": Color(0.36, 0.55, 0.19), "dry_color": Color(0.58, 0.62, 0.28),
			"seed_heads": 0.12, "head_shape": 3, "head_color": Color(0.96, 0.94, 0.86), "head_color_2": Color(0.66, 0.42, 0.92),
			"backlight": 0.85, "arch": 0.35, "flexibility": 0.85,
		},
	},
]

var level := 2
var _layers: Array[OpenGrass3D] = []
var _island: Node
var _height_tex: ImageTexture
var _mask_tex: ImageTexture
var _active := true
var _active_check := 0.0
var _wind_strength := -1.0


func _ready() -> void:
	_island = get_node_or_null("../Island")
	if _island == null:
		return
	_build_maps()
	for cfg in LAYERS:
		_make_layer(cfg)
	set_level(level)
	set_wind(2.0)


func _build_maps() -> void:
	var n := MAP_SIZE
	var himg := Image.create_empty(n, n, false, Image.FORMAT_RF)
	var mimg := Image.create_empty(n, n, false, Image.FORMAT_R8)
	var span := MAX_H - MIN_H
	for j in n:
		var z: float = TERRAIN_RECT.position.y + (float(j) + 0.5) / float(n) * TERRAIN_RECT.size.y
		for i in n:
			var x: float = TERRAIN_RECT.position.x + (float(i) + 0.5) / float(n) * TERRAIN_RECT.size.x
			var h: float = _island._height(x, z)
			himg.set_pixel(i, j, Color(clampf((h - MIN_H) / span, 0.0, 1.0), 0.0, 0.0, 1.0))
			var m := 0.0
			if h >= GRASS_MIN_H and h <= GRASS_MAX_H:
				m = smoothstep(GRASS_MIN_H, GRASS_MIN_H + 0.7, h) * (1.0 - smoothstep(GRASS_MAX_H - 3.0, GRASS_MAX_H, h))
				# Đường băng và dải cỏ sát mép nhựa: để trống.
				if z > RUNWAY_Z_MIN - 14.0 and z < RUNWAY_Z_MAX + 14.0:
					m *= smoothstep(24.0, 34.0, absf(x))
			mimg.set_pixel(i, j, Color(m, 0.0, 0.0, 1.0))
	_height_tex = ImageTexture.create_from_image(himg)
	_mask_tex = ImageTexture.create_from_image(mimg)


func _make_layer(cfg: Dictionary) -> void:
	var g := OpenGrass3D.new()
	g.name = cfg["name"]
	add_child(g)
	g.position = Vector3(0.0, MIN_H, 0.0)
	g.apply_preset(cfg["preset"])
	var over: Dictionary = cfg["overrides"]
	for k in over:
		g.set(k, over[k])
	g.tile_size = float(cfg["tile"])
	g.heightmap = _height_tex
	g.terrain_rect = TERRAIN_RECT
	g.height_scale = MAX_H - MIN_H
	g.mask = _mask_tex
	g.mask_rect = TERRAIN_RECT
	g.trails = false
	g.horizon_culling = true
	g.blade_horizon_culling = false
	_layers.append(g)


func set_level(v: int) -> void:
	level = clampi(v, 0, LEVELS.size() - 1)
	var q: Array = LEVELS[level]
	for i in _layers.size():
		var g := _layers[i]
		var cfg: Dictionary = LAYERS[i]
		if level == 0:
			g.visible = false
			g.set_process(false)
			continue
		g.density_scale = maxf(float(q[0]) * float(cfg["share"]), 0.05)
		g.radius = float(q[1]) * float(cfg["radius_scale"])
		g.full_density_distance = float(q[2])
		g.lod_bias = int(q[3])
	_apply_active()


## Gió thật từ SkyWeather (m/s): 2 m/s là gió nhẹ, 18 m/s là bão.
func set_wind(speed: float) -> void:
	var strength: float = clampf(0.22 + speed * 0.036, 0.22, 0.95)
	if absf(strength - _wind_strength) < 0.015:
		return
	_wind_strength = strength
	for g in _layers:
		g.wind_direction = WIND_DIR
		g.wind_strength = strength


func _apply_active() -> void:
	var on: bool = _active and level > 0
	visible = on
	for g in _layers:
		g.visible = on
		g.set_process(on)


func _process(delta: float) -> void:
	if _island == null:
		return
	# Chỉ kiểm tra vị trí camera 4 lần/giây để không gọi _height mỗi frame.
	_active_check -= delta
	if _active_check > 0.0:
		return
	_active_check = 0.25
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p: Vector3 = cam.global_position
	var near_land: bool = p.y < 115.0 and _island._height(p.x, p.z) > -2.0
	if near_land != _active:
		_active = near_land
		_apply_active()
