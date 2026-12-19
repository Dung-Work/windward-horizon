extends Node3D
## OceanWave.gd - Đại dương dạng lưới TRÒN liên tục bám theo camera (tối ưu cho GPU yếu).
##  • MỘT lưới duy nhất: mịn ngay dưới camera, bán kính các vòng tăng dần theo cấp số nhân tới ~9 km.
##    Không có vòng lồng nhau, không có lỗ vuông, không có mép chồng => hết lỗi "ô vuông" khi nhìn xuống biển.
##  • Mọi vòng dùng CÙNG một vật liệu => không có ranh giới LOD nhìn thấy được.
##  • Không đọc screen texture / depth texture của màn hình (không copy framebuffer, không depth prepass):
##    độ sâu nước lấy từ heightmap bờ (IslandGrass đẩy sang qua set_shore_map()).
##  • get_height(x, z) tính độ cao sóng trên CPU khớp với shader (dùng cho va chạm nước, âm thanh, camera).
##  • 4 mức chất lượng (set_quality): đổi số cạnh, độ mịn vòng gần, số lớp normal, bọt.
##  • LOD theo độ cao camera (ALT_TIERS): ở GẦN mặt nước giữ nguyên lưới tròn dày nhất;
##    lên cao (hiếm khi nhìn vuông góc) thì bỏ các vòng tròn nhỏ ngay dưới camera (lúc đó chỉ vài pixel),
##    giảm số cạnh mỗi vòng và giảm chi tiết shader (normal/bọt xa) => không phí vertex/fill.

const SHADER_PATH := "res://res/assets/shaders/ocean_wave.gdshader"
const INNER_RADIUS := 0.45
const FAR_START := 1400.0      # từ bán kính này, vòng thưa nhanh hơn để với tới chân trời
const FAR_EXTRA := 1.18
const MAX_RADIUS := 9000.0

# segs: số cạnh mỗi vòng (giảm 1 nửa là bớt ~1 nửa đỉnh), growth: tỉ lệ bán kính vòng kế,
# detail: 1 = một lớp normal map, foam: hệ số bọt (0 = tắt hẳn việc đọc 4 texture bọt).
const QUALITY := [
	{"segs": 96, "growth": 1.125, "detail": 1.0, "foam": 0.6, "normal": 0.40},
	{"segs": 112, "growth": 1.107, "detail": 2.0, "foam": 0.85, "normal": 0.50},
	{"segs": 128, "growth": 1.093, "detail": 2.0, "foam": 1.0, "normal": 0.55},
	{"segs": 160, "growth": 1.078, "detail": 2.0, "foam": 1.0, "normal": 0.60},
]

# LOD theo độ cao camera so với mặt biển. inner: bán kính vòng tròn nhỏ nhất (m),
# segs: tỉ lệ số cạnh mỗi vòng, growth_add: vòng xa thưa thêm, alt: mức giảm chi tiết shader (0..1).
# Mức 0 (gần mặt nước) giữ lưới tròn dày y như cũ; các mức sau chỉ bỏ phần thừa khi nhìn từ trên cao.
const ALT_TIERS := [
	{"max_h": 24.0, "inner": 0.45, "segs": 1.0, "growth_add": 0.0, "alt": 0.0},
	{"max_h": 80.0, "inner": 3.0, "segs": 0.66, "growth_add": 0.004, "alt": 0.35},
	{"max_h": 180.0, "inner": 16.0, "segs": 0.5, "growth_add": 0.010, "alt": 0.7},
	{"max_h": 100000.0, "inner": 48.0, "segs": 0.4, "growth_add": 0.018, "alt": 1.0},
]

# Bản sao của bảng sóng trong shader: bước sóng, độ dốc, lệch hướng (độ), hệ số tốc độ
const WAVES := [
	[260.0, 0.075, 0.0, 1.0], [170.0, 0.075, 23.0, 1.0], [110.0, 0.080, -31.0, 1.0], [70.0, 0.085, 47.0, 1.03],
	[44.0, 0.095, -57.0, 1.05], [27.0, 0.105, 15.0, 1.08], [16.0, 0.115, -78.0, 1.1], [9.5, 0.125, 71.0, 1.12],
]

@export var camera_path: NodePath = ^"../ChaseCamera"
@export var sun_path: NodePath = ^"../Sun"
@export var quality: int = 2

var _material: ShaderMaterial
var _surface: MeshInstance3D
var _shader: Shader
var _cam: Camera3D
var _sun: DirectionalLight3D
var _time: float = 0.0
var _wave_scale: float = 0.75
var _wave_speed: float = 1.0
var _wind := Vector2(0.82, 0.57).normalized()
var _tex_a: ImageTexture
var _tex_b: ImageTexture
var _tex_foam: ImageTexture
var _tex_foam_detail: Texture2D
var _sun_dir_sent := Vector3.ZERO
var _sun_tick := 0.0
var _radius := MAX_RADIUS
var _alt_tier := -1
var _alt_tick := 0.0


func _ready() -> void:
	add_to_group("ocean")
	_cam = get_node_or_null(camera_path) as Camera3D
	_sun = get_node_or_null(sun_path) as DirectionalLight3D
	_tex_a = _make_normal_tex(11, 0.018, 7.0)
	_tex_b = _make_normal_tex(37, 0.035, 5.0)
	_tex_foam = _make_foam_tex()
	_tex_foam_detail = load("res://res/assets/shaders/foam_detail.png") as Texture2D
	_shader = load(SHADER_PATH) as Shader
	_material = ShaderMaterial.new()
	_material.shader = _shader
	_material.set_shader_parameter("normal_a", _tex_a)
	_material.set_shader_parameter("normal_b", _tex_b)
	_material.set_shader_parameter("foam_tex", _tex_foam)
	if _tex_foam_detail != null:
		_material.set_shader_parameter("foam_detail", _tex_foam_detail)
	_material.set_shader_parameter("wave_scale", _wave_scale)
	_material.set_shader_parameter("ocean_time", _time)
	_surface = MeshInstance3D.new()
	_surface.name = "OceanSurface"
	_surface.material_override = _material
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_surface.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_surface)
	set_quality(quality)


## Heightmap bờ biển (kênh R: 0..1) để tô màu nước nông / bọt ven bờ mà không cần depth texture.
func set_shore_map(tex: Texture2D, rect: Rect2, min_h: float, span: float) -> void:
	if tex == null or _material == null:
		return
	_material.set_shader_parameter("shore_map", tex)
	_material.set_shader_parameter("shore_rect", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))
	_material.set_shader_parameter("shore_min", min_h)
	_material.set_shader_parameter("shore_span", span)
	_material.set_shader_parameter("use_shore", true)


func set_quality(q: int) -> void:
	quality = clampi(q, 0, QUALITY.size() - 1)
	_apply_quality()


## Dựng lại lưới + tham số shader theo mức chất lượng người chơi chọn VÀ mức LOD theo độ cao camera.
func _apply_quality() -> void:
	if _material == null or _surface == null:
		return
	var cfg: Dictionary = QUALITY[quality]
	var tier: Dictionary = ALT_TIERS[maxi(_alt_tier, 0)]
	_material.set_shader_parameter("detail_layers", float(cfg["detail"]))
	_material.set_shader_parameter("foam_amount", float(cfg["foam"]))
	_material.set_shader_parameter("normal_strength", float(cfg["normal"]))
	_material.set_shader_parameter("alt_lod", float(tier["alt"]))
	var segs: int = maxi(32, int(round(float(cfg["segs"]) * float(tier["segs"]))))
	var growth: float = float(cfg["growth"]) + float(tier["growth_add"])
	var radii := _ring_radii(growth, float(tier["inner"]))
	_radius = radii[radii.size() - 1]
	_surface.mesh = _build_mesh(segs, radii)
	_surface.custom_aabb = AABB(Vector3(-_radius, -8.0, -_radius), Vector3(_radius * 2.0, 16.0, _radius * 2.0))
	_update_surface()


## Chọn mức LOD theo độ cao camera so với mặt nước (chỉ dựng lại lưới khi đổi mức).
func _update_altitude_tier() -> void:
	var cam_h: float = (_cam.global_position.y - global_position.y) if _cam != null else 0.0
	var tier: int = 0
	while tier < ALT_TIERS.size() - 1 and cam_h > float(ALT_TIERS[tier]["max_h"]):
		tier += 1
	if tier != _alt_tier:
		_alt_tier = tier
		_apply_quality()


func set_wave_scale(v: float) -> void:
	_wave_scale = v
	if _material != null:
		_material.set_shader_parameter("wave_scale", v)


func _process(delta: float) -> void:
	_time += delta
	if _material != null:
		_material.set_shader_parameter("ocean_time", _time)
	# Hướng mặt trời chỉ đổi chậm theo giờ trong ngày: cập nhật 4 lần/giây là đủ.
	_sun_tick -= delta
	if _sun_tick <= 0.0:
		_sun_tick = 0.25
		var sd: Vector3 = _sun.global_transform.basis.z if _sun != null else Vector3(0.45, 0.5, 0.74)
		if sd.distance_squared_to(_sun_dir_sent) > 0.0004:
			_sun_dir_sent = sd
			_material.set_shader_parameter("sun_dir", sd)
	_alt_tick -= delta
	if _alt_tick <= 0.0:
		_alt_tick = 0.5
		_update_altitude_tier()
	_update_surface()


## Độ cao mặt nước (toạ độ thế giới) tại (x, z) - khớp shader (bỏ qua dịch ngang của sóng Gerstner).
func get_height(x: float, z: float) -> float:
	var y: float = 0.0
	for w in WAVES:
		var wl: float = w[0]
		var k: float = TAU / wl
		var a: float = deg_to_rad(w[2])
		var d := Vector2(_wind.x * cos(a) - _wind.y * sin(a), _wind.x * sin(a) + _wind.y * cos(a))
		var omega: float = sqrt(9.81 * k) * float(w[3]) * _wave_speed
		var amp: float = float(w[1]) * _wave_scale / k
		y += amp * sin(k * (d.x * x + d.y * z) - omega * _time)
	y = 2.4 * tanh(y / 2.4)
	return global_position.y + y


func _update_surface() -> void:
	if _surface == null:
		return
	var c: Vector3 = _cam.global_position if _cam != null else Vector3.ZERO
	# Snap 1 m để lưới không trượt từng đỉnh khi camera di chuyển.
	_surface.global_position = Vector3(floorf(c.x), global_position.y, floorf(c.z))


func _ring_radii(growth: float, inner: float = INNER_RADIUS) -> PackedFloat32Array:
	var radii := PackedFloat32Array()
	var r: float = inner
	while r < MAX_RADIUS:
		radii.append(r)
		r *= growth
		if r > FAR_START:
			r *= FAR_EXTRA
	radii.append(MAX_RADIUS)
	return radii


## Lưới tròn: 1 tâm + các vòng đồng tâm. Đỉnh mịn gần camera, thưa dần ra xa, LIỀN MẠCH (không lỗ, không chồng).
func _build_mesh(segs: int, radii: PackedFloat32Array) -> ArrayMesh:
	var rings: int = radii.size()
	var row: int = segs + 1
	var verts := PackedVector3Array()
	verts.resize(1 + rings * row)
	verts[0] = Vector3.ZERO
	for ri in rings:
		var r: float = radii[ri]
		var base: int = 1 + ri * row
		for j in row:
			var a: float = TAU * float(j) / float(segs)
			verts[base + j] = Vector3(cos(a) * r, 0.0, sin(a) * r)

	var tri_count: int = segs + (rings - 1) * segs * 2
	var idx := PackedInt32Array()
	idx.resize(tri_count * 3)
	var w: int = 0
	# Quạt tâm -> vòng trong cùng
	var first: int = 1
	for j in segs:
		idx[w] = 0
		idx[w + 1] = first + j
		idx[w + 2] = first + j + 1
		w += 3
	# Dải giữa các vòng
	for ri in rings - 1:
		var a0: int = 1 + ri * row
		var b0: int = a0 + row
		for j in segs:
			idx[w] = a0 + j
			idx[w + 1] = b0 + j
			idx[w + 2] = a0 + j + 1
			idx[w + 3] = b0 + j
			idx[w + 4] = b0 + j + 1
			idx[w + 5] = a0 + j + 1
			w += 6

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _make_normal_tex(seed_v: int, freq: float, strength: float) -> ImageTexture:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_v
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	n.fractal_gain = 0.55
	var img: Image = n.get_seamless_image(256, 256, false, false, 0.2)
	img.convert(Image.FORMAT_RGBA8)
	img.bump_map_to_normal_map(strength)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _make_foam_tex() -> ImageTexture:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.seed = 5
	n.frequency = 0.045
	n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 3
	var img: Image = n.get_seamless_image(256, 256, false, false, 0.2)
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
