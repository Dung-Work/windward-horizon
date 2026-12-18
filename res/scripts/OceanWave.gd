extends Node3D
## OceanWave.gd - Đại dương dạng "clipmap" bám theo camera.
##  • Nhiều vòng lưới đồng tâm: mịn ở gần, thưa dần (x2 mỗi vòng) -> số đỉnh cố định, không phụ thuộc tầm nhìn
##  • Mỗi vòng snap theo ô lưới riêng => sóng không rung khi máy bay di chuyển
##  • Các vòng chồng nhau 2 ô (vòng thô nằm thấp hơn) => không có khe hở ở chỗ nối LOD
##  • get_height(x, z) tính độ cao sóng trên CPU khớp với shader (dùng cho va chạm nước, âm thanh)
##  • 4 mức chất lượng (set_quality) - mức Thấp dùng biến thể shader "LITE" không đọc screen/depth texture

const SHADER_PATH := "res://res/assets/shaders/ocean_wave.gdshader"

# levels, grid_cells, base_cell, lite, detail_layers, waves
# "lite": toàn bộ vòng dùng biến thể OCEAN_LITE (không screen/depth, không copy framebuffer).
# Không lite: chỉ vòng gần nhất dùng FULL, các vòng ngoài dùng LITE + ít sóng hơn.
const QUALITY := [
	{"levels": 8, "grid": 48, "cell": 3.0, "lite": true, "detail": 1.0, "waves": 4},
	{"levels": 8, "grid": 64, "cell": 2.0, "lite": true, "detail": 1.0, "waves": 5},
	{"levels": 8, "grid": 96, "cell": 1.5, "lite": false, "detail": 2.0, "waves": 8},
	{"levels": 9, "grid": 96, "cell": 1.0, "lite": false, "detail": 2.0, "waves": 8},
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
var _ring_mats: Array[ShaderMaterial] = []
var _rings: Array[MeshInstance3D] = []
var _cells: Array[float] = []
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
var _shader_full: Shader
var _shader_lite: Shader
var _grid: int = 96


func _ready() -> void:
	add_to_group("ocean")
	_cam = get_node_or_null(camera_path) as Camera3D
	_sun = get_node_or_null(sun_path) as DirectionalLight3D
	_tex_a = _make_normal_tex(11, 0.018, 7.0)
	_tex_b = _make_normal_tex(37, 0.035, 5.0)
	_tex_foam = _make_foam_tex()
	# Chi tiết bọt biển từ boujie_water_shader (MIT, Chrisknyfe): foam_2.png.
	_tex_foam_detail = load("res://res/assets/shaders/foam_detail.png") as Texture2D
	var src: String = (load(SHADER_PATH) as Shader).code
	_shader_full = Shader.new()
	_shader_full.code = src
	_shader_lite = Shader.new()
	_shader_lite.code = "#define OCEAN_LITE\n" + src
	set_quality(quality)


func _make_material(full: bool, detail: float, waves: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader_full if full else _shader_lite
	m.set_shader_parameter("normal_a", _tex_a)
	m.set_shader_parameter("normal_b", _tex_b)
	m.set_shader_parameter("foam_tex", _tex_foam)
	if _tex_foam_detail != null:
		m.set_shader_parameter("foam_detail", _tex_foam_detail)
	m.set_shader_parameter("wave_scale", _wave_scale)
	m.set_shader_parameter("detail_layers", detail)
	m.set_shader_parameter("wave_count", waves)
	m.set_shader_parameter("ocean_time", _time)
	m.set_shader_parameter("sun_dir", _sun.global_transform.basis.z if _sun != null else Vector3(0.45, 0.5, 0.74))
	return m


func set_quality(q: int) -> void:
	quality = clampi(q, 0, QUALITY.size() - 1)
	var cfg: Dictionary = QUALITY[quality]
	var all_lite: bool = bool(cfg["lite"])
	_grid = int(cfg["grid"])
	for r in _rings:
		r.queue_free()
	_rings.clear()
	_ring_mats.clear()
	_cells.clear()
	for l in int(cfg["levels"]):
		var cell: float = float(cfg["cell"]) * pow(2.0, float(l))
		_cells.append(cell)
		# Vòng gần nhất (l == 0): FULL nếu preset không phải LITE. Các vòng ngoài luôn LITE.
		var full: bool = (not all_lite) and l == 0
		var waves: int = int(cfg["waves"]) if l == 0 else maxi(3, int(cfg["waves"]) - l * 2)
		var mat := _make_material(full, float(cfg["detail"]), mini(waves, 8))
		_ring_mats.append(mat)
		if l == 0:
			_material = mat
		var mi := MeshInstance3D.new()
		mi.name = "Ring%d" % l
		mi.mesh = _build_ring(cell, l > 0)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var half: float = cell * float(_grid) * 0.5
		mi.custom_aabb = AABB(Vector3(-half, -60.0, -half), Vector3(half * 2.0, 120.0, half * 2.0))
		add_child(mi)
		_rings.append(mi)
	_update_rings()


func set_wave_scale(v: float) -> void:
	_wave_scale = v
	for m in _ring_mats:
		m.set_shader_parameter("wave_scale", v)


func _process(delta: float) -> void:
	_time += delta
	var sun_dir: Vector3 = _sun.global_transform.basis.z if _sun != null else Vector3(0.45, 0.5, 0.74)
	for m in _ring_mats:
		m.set_shader_parameter("ocean_time", _time)
		m.set_shader_parameter("sun_dir", sun_dir)
	_update_rings()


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


func _update_rings() -> void:
	var c: Vector3 = Vector3.ZERO
	if _cam != null:
		c = _cam.global_position
	for l in _rings.size():
		var snap: float = _cells[l] * 2.0
		_rings[l].global_position = Vector3(floorf(c.x / snap) * snap, global_position.y - 0.04 * float(l), floorf(c.z / snap) * snap)


func _build_ring(cell: float, with_hole: bool) -> ArrayMesh:
	var n: int = _grid
	var verts := PackedVector3Array()
	verts.resize((n + 1) * (n + 1))
	var half: float = float(n) * 0.5
	for i in n + 1:
		for j in n + 1:
			verts[i * (n + 1) + j] = Vector3((float(i) - half) * cell, 0.0, (float(j) - half) * cell)

	var hole_lo: int = n / 2 - (n / 4 - 2)
	var hole_hi: int = n / 2 + (n / 4 - 2)
	# Đếm trước để cấp phát index một lần (tránh hàng nghìn mảng tạm khi dựng 8 vòng).
	var hole: int = hole_hi - hole_lo
	var tri_count: int = n * n - hole * hole if with_hole else n * n
	var idx := PackedInt32Array()
	idx.resize(tri_count * 6)
	var w: int = 0
	for i in n:
		for j in n:
			if with_hole and i >= hole_lo and i < hole_hi and j >= hole_lo and j < hole_hi:
				continue
			var a: int = i * (n + 1) + j
			var b: int = (i + 1) * (n + 1) + j
			var c: int = i * (n + 1) + j + 1
			var d: int = (i + 1) * (n + 1) + j + 1
			idx[w] = a; idx[w + 1] = b; idx[w + 2] = c
			idx[w + 3] = b; idx[w + 4] = d; idx[w + 5] = c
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
	n.fractal_octaves = 5
	n.fractal_gain = 0.55
	var img: Image = n.get_seamless_image(512, 512, false, false, 0.2)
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
	var img: Image = n.get_seamless_image(512, 512, false, false, 0.2)
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
