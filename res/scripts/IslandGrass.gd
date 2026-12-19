extends Node3D
## Cỏ OpenGrass v4 (Đỉnh tối ưu GTX 750 Ti, SCALE = 6.5):
## • Cụm 3 lá xoay 120° trong 1 mesh -> giảm 3× số instance, nhìn từ trên máy bay vẫn dày & bồng bềnh.
## • Vertex-lit unshaded (bỏ hoàn toàn PBR light loop / shadow / discard trên pixel cỏ).
## • 1 texture RGBAH duy nhất (R=height, G=mask, B=species_patch_noise) -> 1 lần fetch, chỉ còn 1 noise() gió.
## • Phối 4 loài (60% Meadow, 15% Feather Grass, 10% Wildflowers, 15% Steppe/Fescue Tussock) trong 1 DRAW CALL.
## • LOD mượt theo độ cao bay (35 m -> 85 m) không giật cục + culling thẳng ô biển/đường băng/ngoài đảo.

const TERRAIN_RECT := Rect2(-488.0, -406.0, 976.0, 812.0)
const MIN_H := -46.0
const MAX_H := 95.0
const MAP_SIZE := 256
const GRASS_MIN_H := 13.5
const GRASS_MAX_H := 88.0
const RUNWAY_RECT := Rect2(-325.0, 32.0, 650.0, 112.0)
const GRASS_FADE_START := 32.0
const GRASS_MAX_AGL := 85.0
const TILE_SIZE := 32.0
const WIND_DIR := Vector2(0.82, 0.57)

# [density_scale, radius (m), full_density_distance (m), lod_bias]
# density gốc = 3.6 cụm/m² (× 3 lá = 10.8 lá/m²!). Medium = ~0.9 cụm/m² (2.7 lá/m² bản rộng).
const LEVELS := [
	[0.0, 0.0, 0.0, 1],
	[0.16, 115.0, 18.0, 1],
	[0.26, 145.0, 24.0, 1],
	[0.40, 175.0, 30.0, 0],
	[0.58, 210.0, 36.0, 0],
]

var level := 2
var _grass: OpenGrass3D
var _island: Node
var _sun: DirectionalLight3D
var _data_tex: ImageTexture
var _tile_info := {}
var _active := true
var _active_check := 0.0
var _light_check := 0.0
var _wind_strength := -1.0


func _ready() -> void:
	_island = get_node_or_null("../Island")
	_sun = get_node_or_null("../Sun") as DirectionalLight3D
	if _island == null:
		return
	_build_maps()
	_build_grass_layer()
	set_level(level)
	set_wind(2.0)
	_sync_lighting(1.0)


func _hash2(ix: float, iz: float) -> float:
	var v: float = sin(ix * 127.1 + iz * 311.7) * 43758.5453123
	return v - floorf(v)


func _vnoise(x: float, z: float) -> float:
	var ix: float = floorf(x)
	var iz: float = floorf(z)
	var fx: float = x - ix
	var fz: float = z - iz
	fx = fx * fx * (3.0 - 2.0 * fx)
	fz = fz * fz * (3.0 - 2.0 * fz)
	var a := _hash2(ix, iz)
	var b := _hash2(ix + 1.0, iz)
	var c := _hash2(ix, iz + 1.0)
	var d := _hash2(ix + 1.0, iz + 1.0)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


func _build_maps() -> void:
	var n := MAP_SIZE
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBAH)
	var span := MAX_H - MIN_H
	var rw_x0: float = RUNWAY_RECT.position.x - 16.0
	var rw_x1: float = RUNWAY_RECT.end.x + 16.0
	var rw_z0: float = RUNWAY_RECT.position.y - 16.0
	var rw_z1: float = RUNWAY_RECT.end.y + 16.0
	_tile_info.clear()
	for j in n:
		var z: float = TERRAIN_RECT.position.y + (float(j) + 0.5) / float(n) * TERRAIN_RECT.size.y
		var tz := floori(z / TILE_SIZE)
		for i in n:
			var x: float = TERRAIN_RECT.position.x + (float(i) + 0.5) / float(n) * TERRAIN_RECT.size.x
			var h: float = _island._height(x, z)
			var h_norm := clampf((h - MIN_H) / span, 0.0, 1.0)
			var m := 0.0
			if h >= GRASS_MIN_H and h <= GRASS_MAX_H:
				m = smoothstep(GRASS_MIN_H, GRASS_MIN_H + 2.2, h) * (1.0 - smoothstep(GRASS_MAX_H - 5.0, GRASS_MAX_H, h))
				var dx: float = maxf(maxf(rw_x0 - x, x - rw_x1), 0.0)
				var dz: float = maxf(maxf(rw_z0 - z, z - rw_z1), 0.0)
				m *= smoothstep(0.0, 14.0, sqrt(dx * dx + dz * dz))
			var patch_n := _vnoise(x * 0.036, z * 0.036)
			img.set_pixel(i, j, Color(h_norm, m, patch_n, 1.0))
			if m > 0.04:
				var key := Vector2i(floori(x / TILE_SIZE), tz)
				if _tile_info.has(key):
					var cur: Vector3 = _tile_info[key]
					cur.y = minf(cur.y, h)
					cur.z = maxf(cur.z, h)
					_tile_info[key] = cur
				else:
					_tile_info[key] = Vector3(1.0, h, h)
	_data_tex = ImageTexture.create_from_image(img)


func _cull_tile(tx: int, tz: int) -> Vector3:
	var key := Vector2i(tx, tz)
	if _tile_info.has(key):
		return _tile_info[key]
	return Vector3.ZERO


func _build_grass_layer() -> void:
	_grass = OpenGrass3D.new()
	_grass.name = "IslandOpenGrass"
	add_child(_grass)
	_grass.position = Vector3(0.0, MIN_H, 0.0)
	_grass.apply_preset("meadow")
	_grass.density = 1.2
	_grass.blade_height = 3.4
	_grass.blade_width = 0.64
	_grass.clumping = 0.45
	_grass.dryness = 0.20
	_grass.root_color = Color(0.07, 0.16, 0.04)
	_grass.tip_color = Color(0.36, 0.56, 0.18)
	_grass.dry_color = Color(0.76, 0.62, 0.30)
	_grass.seed_heads = 0.10
	_grass.backlight = 0.85
	_grass.arch = 0.50
	_grass.flexibility = 0.92
	_grass.tile_size = TILE_SIZE
	_grass.terrain_rect = TERRAIN_RECT
	_grass.height_scale = MAX_H - MIN_H
	_grass.mask_rect = TERRAIN_RECT
	_grass.data_tex = _data_tex
	_grass.trails = false
	_grass.horizon_culling = false
	_grass.blade_horizon_culling = false
	_grass.use_species_mix = true
	_grass.tile_culler = Callable(self, "_cull_tile")


func _sync_lighting(alt_fade: float) -> void:
	if _grass == null:
		return
	var s_dir := Vector3(0.45, 0.72, 0.52).normalized()
	var s_col := Color(1.0, 0.96, 0.88)
	var a_col := Color(0.32, 0.40, 0.46)
	if _sun != null:
		s_dir = (_sun.global_basis.z).normalized()
		var elev := clampf(s_dir.y, 0.0, 1.0)
		var energy := clampf(_sun.light_energy, 0.0, 1.6)
		s_col = _sun.light_color * (0.45 + 0.55 * energy) * smoothstep(-0.08, 0.18, s_dir.y)
		a_col = Color(0.08, 0.11, 0.18).lerp(Color(0.34, 0.42, 0.48), elev)
	_grass.set_runtime_lighting(alt_fade, s_dir, s_col, a_col)


func set_level(v: int) -> void:
	level = clampi(v, 0, LEVELS.size() - 1)
	if _grass == null:
		return
	var q: Array = LEVELS[level]
	if level == 0:
		_grass.visible = false
		_grass.set_process(false)
		return
	_grass.density_scale = float(q[0])
	_grass.radius = float(q[1])
	_grass.full_density_distance = float(q[2])
	_grass.lod_bias = int(q[3])
	_apply_active()


func set_wind(speed: float) -> void:
	var strength: float = clampf(0.22 + speed * 0.036, 0.22, 0.95)
	if absf(strength - _wind_strength) < 0.02 or _grass == null:
		return
	_wind_strength = strength
	_grass.wind_direction = WIND_DIR
	_grass.wind_strength = strength


func _apply_active() -> void:
	var on: bool = _active and level > 0
	visible = on
	if _grass != null:
		_grass.visible = on
		_grass.set_process(on)


func _process(delta: float) -> void:
	if _island == null or _grass == null:
		return
	_active_check -= delta
	if _active_check > 0.0:
		return
	_active_check = 0.15
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p: Vector3 = cam.global_position
	var ground: float = _island._height(p.x, p.z)
	var agl := p.y - ground
	var near_land: bool = ground > 4.0 and agl < GRASS_MAX_AGL
	if near_land != _active:
		_active = near_land
		_apply_active()
	if near_land and level > 0:
		var alt_fade := 1.0 - smoothstep(GRASS_FADE_START, GRASS_MAX_AGL, agl)
		_light_check -= 0.15
		if _light_check <= 0.0:
			_light_check = 0.45
			_sync_lighting(alt_fade)
		else:
			_grass.set_runtime_lighting(alt_fade, _grass.sun_dir, _grass.sun_color, _grass.ambient_color)
