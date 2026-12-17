extends Node3D
## Cỏ chỉ tồn tại quanh camera: các ô 24 m được tái sử dụng, không đổ bóng, tắt khi bay cao.

const CELL := 24.0
# [cụm/m², bán kính m]: Tắt, Thấp, Vừa, Cao, Cực cao
const LEVELS := [[0.0, 0.0], [0.3, 70.0], [0.6, 100.0], [1.1, 130.0], [1.8, 160.0]]
# màu theo vùng 1..10; null = vùng không mọc cỏ (biển, tro, băng)
const TINTS := [Color(.6,1,.85), Color(.8,1,.7), null, null, Color(1,1,.6), Color(1,.95,.55), Color(.75,.8,.6), Color(.7,.85,.5), Color(1,.7,.45), null]
const ISLAND_SCRIPT := preload("res://res/scripts/IslandTerrain.gd")

var level := 2
var _mat := ShaderMaterial.new()
var _mesh: ArrayMesh
var _cells := {}
var _pool: Array = []

func _ready() -> void:
	_mat.shader = preload("res://res/assets/shaders/grass_field.gdshader")
	_mat.set_shader_parameter("tex", preload("res://res/assets/grass/grassbushcc008.png"))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var side := Vector3.RIGHT.rotated(Vector3.UP, k * PI / 3.0) * 0.65
		for v in [[-1, 0], [-1, 1], [1, 1], [-1, 0], [1, 1], [1, 0]]:
			st.set_uv(Vector2(v[0] * 0.5 + 0.5, 1 - v[1]))
			st.set_normal(Vector3.UP)
			st.add_vertex(side * v[0] + Vector3.UP * v[1])
	_mesh = st.commit()
	set_level(level)

func set_level(v: int) -> void:
	level = clampi(v, 0, LEVELS.size() - 1)
	_mat.set_shader_parameter("radius", maxf(LEVELS[level][1], 1.0))
	for c in _cells.values():
		c.queue_free()
	for c in _pool:
		c.queue_free()
	_cells.clear()
	_pool.clear()

func set_wind(speed: float) -> void:
	_mat.set_shader_parameter("wind", Vector2(0.82, 0.57) * speed)

## trả về [độ cao đúng theo lưới địa hình, màu] hoặc [] nếu không trồng cỏ
func _ground(x: float, z: float) -> Array:
	var rw := get_node("../Regions")
	for r in 10:
		var c: Vector2 = rw._center(r)
		if Vector2(x, z).distance_to(c) >= rw.R:
			continue
		if TINTS[r] == null:
			return []
		var step: float = 2.0 * rw.R / 110.0
		var gx := (x - c.x) / step + 55.0
		var gz := (z - c.y) / step + 55.0
		var x0 := c.x + (floorf(gx) - 55.0) * step
		var z0 := c.y + (floorf(gz) - 55.0) * step
		var fx := gx - floorf(gx)
		var fz := gz - floorf(gz)
		var h10: float = rw.height(r, x0 + step, z0)
		var h01: float = rw.height(r, x0, z0 + step)
		var h: float
		if fx + fz <= 1.0:
			var h00: float = rw.height(r, x0, z0)
			h = h00 + (h10 - h00) * fx + (h01 - h00) * fz
		else:
			var h11: float = rw.height(r, x0 + step, z0 + step)
			h = h11 + (h01 - h11) * (1.0 - fx) + (h10 - h11) * (1.0 - fz)
		return [h, TINTS[r]] if h > 1.0 else []
	if absf(x) < 26.0 and z > ISLAND_SCRIPT.RUNWAY_Z_MIN - 12.0 and z < ISLAND_SCRIPT.RUNWAY_Z_MAX + 12.0:
		return []
	var ih: float = get_node("../Island")._height(x, z)
	return [ih, Color(.9, 1, .75)] if ih > 3.7 and ih < 34.0 else []

func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var plane := get_node_or_null("../PlayerPlane") as Node3D
	if cam == null or level == 0:
		return
	if plane:
		_mat.set_shader_parameter("plane_pos", plane.global_position)
	var p := Vector2(cam.global_position.x, cam.global_position.z)
	var under := _ground(p.x, p.y)
	visible = cam.global_position.y - (under[0] if not under.is_empty() else 0.0) < 130.0
	if not visible:
		return
	var radius: float = LEVELS[level][1]
	for key in _cells.keys():
		if ((Vector2(key) + Vector2(.5, .5)) * CELL).distance_to(p) > radius + CELL * 2.0:
			_cells[key].visible = false
			_pool.append(_cells[key])
			_cells.erase(key)
	var here := Vector2i((p / CELL).floor())
	var span := ceili(radius / CELL)
	var missing: Array = []
	for i in range(-span, span + 1):
		for j in range(-span, span + 1):
			var key := here + Vector2i(i, j)
			var d := ((Vector2(key) + Vector2(.5, .5)) * CELL).distance_to(p)
			if d < radius + CELL * 0.5 and not _cells.has(key):
				missing.append([d, key])
	missing.sort_custom(func(a, b): return a[0] < b[0])
	for m in missing.slice(0, 4):   # tối đa 4 ô mỗi khung hình
		_fill(m[1])

func _fill(key: Vector2i) -> void:
	var mi: MultiMeshInstance3D
	if _pool.is_empty():
		mi = MultiMeshInstance3D.new()
		mi.multimesh = MultiMesh.new()
		mi.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		mi.multimesh.mesh = _mesh
		mi.multimesh.instance_count = int(CELL * CELL * LEVELS[level][0])
		mi.material_override = _mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	else:
		mi = _pool.pop_back()
	_cells[key] = mi
	# lấy độ cao ở 4 góc rồi nội suy, tránh tính hàm độ cao cho từng cụm cỏ
	var corners: Array = []
	for o in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
		var q: Vector2 = (Vector2(key) + o) * CELL
		corners.append(_ground(q.x, q.y))
	var mm := mi.multimesh
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var buf := PackedFloat32Array()
	buf.resize(mm.instance_count * 12)
	var n := 0
	var tint := Color.WHITE
	var whole: bool = corners.all(func(c): return not c.is_empty())
	if whole or corners.any(func(c): return not c.is_empty()):
		for i in mm.instance_count:
			var u := rng.randf()
			var v := rng.randf()
			var x := (key.x + u) * CELL
			var z := (key.y + v) * CELL
			var h: float
			if whole:
				h = lerpf(lerpf(corners[0][0], corners[1][0], u), lerpf(corners[2][0], corners[3][0], u), v)
				tint = corners[0][1]
				if absf(x) < 26.0 and z > ISLAND_SCRIPT.RUNWAY_Z_MIN - 12.0 and z < ISLAND_SCRIPT.RUNWAY_Z_MAX + 12.0:
					continue
			else:
				var g := _ground(x, z)
				if g.is_empty():
					continue
				h = g[0]
				tint = g[1]
			var a := rng.randf() * TAU
			var s := rng.randf_range(0.6, 1.3)
			var co := cos(a) * s
			var si := sin(a) * s
			var k := n * 12
			buf[k] = co; buf[k + 2] = si; buf[k + 3] = x
			buf[k + 5] = s; buf[k + 7] = h - 0.08
			buf[k + 8] = -si; buf[k + 10] = co; buf[k + 11] = z
			n += 1
	mm.buffer = buf
	mm.visible_instance_count = n
	mi.custom_aabb = AABB(Vector3(key.x * CELL, -10, key.y * CELL), Vector3(CELL, 700, CELL))
	mi.set_instance_shader_parameter("tint", tint)
	mi.visible = n > 0
