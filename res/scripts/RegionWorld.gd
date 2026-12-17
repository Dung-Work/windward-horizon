extends Node3D
## 10 vùng xếp vòng quanh đảo chính. Tối ưu: gộp mỗi model thành 1 surface (màu đỉnh),
## MultiMesh theo ô 400 m, nạp/gỡ ô theo camera, giới hạn tầm nhìn, chỉ vật lớn có va chạm.

const DENSITY := 1.0          # giảm xuống 0.5 nếu máy yếu
const CELL := 400.0
const NEAR := 1500.0
const R := 2600.0
const ART := "res://res/assets/"
const AMP := [90.0, 60.0, 0.0, 120.0, 80.0, 25.0, 230.0, 5.0, 160.0, 420.0]
const AMB := ["forest_glow","high_wind","waves_shore","lava","sky_market","factory","forest_mist","swamp_day","desert","ice_crack"]
const FLORA := ["_cay_","_san_ho","_duong_xi","_xuong_rong","_nam_","_la_sung","day_leo","_re_uoc","_uoc_re","_thong","_tinh_the","_a_gay"]
const CREATURE := ["_an_thu","_sinh_vat","huou","_hac_","chim","_an_ca","hai_cau"]
const FLOAT := ["ao_a","tau_buom","sua_khi","san_cho","a_gay","to_sinh","vom_a_tren","boong_ap","re_va_day"]

var _noise := FastNoiseLite.new()
var _mat := StandardMaterial3D.new()
var _meshes := {}
var _trees: Array = []
var _ground: Array = []
var _cells := {}
var _jobs: Array = []
var _movers: Array = []
var _amb: AudioStreamPlayer
var _region := -1
var _t := 0.0

func _ready() -> void:
	_noise.seed = 21
	_noise.frequency = 0.0017
	_mat.vertex_color_use_as_albedo = true
	_mat.vertex_color_is_srgb = true
	_mat.roughness = 0.9
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_amb = AudioStreamPlayer.new()
	_amb.volume_db = -12.0
	_amb.finished.connect(_amb.play)
	add_child(_amb)
	var common := _list("common")
	for r in 10:
		_terrain(r)
		var trees: Array = []
		var ground: Array = []
		for path in _list("r%02d" % (r + 1)):
			var n: String = path.get_file()
			if _has(n, CREATURE):
				_jobs.append([_creature.bind(r, path)])
			elif _has(n, FLORA):
				var box: AABB = _mesh(path).get_aabb()
				(ground if box.get_longest_axis_size() <= 9.0 else trees).append(path)
			else:
				_jobs.append([_landmark.bind(r, path)])
		for path in common:
			var n: String = path.get_file()
			if n.begins_with("c08"):
				ground.append(path)
			elif n.begins_with("c01") or n.begins_with("c06") or n.begins_with("c07"):
				_jobs.append([_landmark.bind(r, path)])
			elif n.begins_with("c10"):
				_jobs.append([_creature.bind(r, path)])
		_trees.append(trees)
		_ground.append(ground)

func _has(n: String, keys: Array) -> bool:
	for k in keys:
		if n.contains(k):
			return true
	return false

func _list(folder: String) -> Array:
	var dir := ART + "models/world/" + folder + "/"
	var out: Array = []
	for f in ResourceLoader.list_directory(dir):
		if f.ends_with(".glb") and not f.contains("-colonly") and not f.begins_with(folder + "_"):
			out.append(dir + f)
	return out

func _center(r: int) -> Vector2:
	return Vector2.from_angle(r * TAU / 10.0) * 9500.0

func height(r: int, x: float, z: float) -> float:
	var d := Vector2(x, z).distance_to(_center(r)) / R
	if d >= 1.0:
		return -30.0
	var n := _noise.get_noise_2d(x, z)
	if r == 2:
		return -9.0 + maxf(n - 0.1, 0.0) * 90.0
	var inner := 1.0 - smoothstep(0.45, 0.85, d)
	var h: float = maxf(n + 0.3, 0.0) * AMP[r] * inner
	if r == 3:
		h += 450.0 * maxf(1.0 - d / 0.55, 0.0)
	if r == 8:
		h = lerpf(h, snappedf(h, 40.0), 0.7)
	return lerpf(5.0 if r != 7 else 1.0, -30.0, smoothstep(0.82, 1.0, d)) + h

func _terrain(r: int) -> void:
	var mat := StandardMaterial3D.new()
	var dir := ART + "textures/world/r%02d/" % (r + 1)
	for f in ResourceLoader.list_directory(dir):
		if f.contains("albedo"):
			mat.albedo_texture = load(dir + f)
		elif f.contains("normal"):
			mat.normal_enabled = true
			mat.normal_texture = load(dir + f)
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.04
	mat.roughness = 0.95
	var n := 110
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in n + 1:
		for i in n + 1:
			var p := _center(r) + Vector2(i - n / 2.0, j - n / 2.0) * (2.0 * R / n)
			st.add_vertex(Vector3(p.x, height(r, p.x, p.y), p.y))
	for j in n:
		for i in n:
			var a := j * (n + 1) + i
			var c := a + n + 1
			for v in [a, a + 1, c, a + 1, c + 1, c]:
				st.add_index(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = mi.mesh.create_trimesh_shape()
	body.add_child(cs)
	add_child(body)

## Gộp mọi mesh/material trong glb thành một surface màu đỉnh (1 draw call mỗi MultiMesh)
func _mesh(path: String) -> ArrayMesh:
	if _meshes.has(path):
		return _meshes[path]
	var root: Node = (load(path) as PackedScene).instantiate()
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var xf: Transform3D = node.transform
		var p: Node = node.get_parent()
		while p != root and p is Node3D:
			xf = p.transform * xf
			p = p.get_parent()
		for s in node.mesh.get_surface_count():
			var a: Array = node.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var nn = a[Mesh.ARRAY_NORMAL]
			var idx = a[Mesh.ARRAY_INDEX]
			var vc = a[Mesh.ARRAY_COLOR]
			var m: Material = node.get_active_material(s)
			var col: Color = m.albedo_color if m is BaseMaterial3D else Color.GRAY
			var count: int = idx.size() if idx != null and idx.size() > 0 else v.size()
			for k in count:
				var i: int = idx[k] if idx != null and idx.size() > 0 else k
				verts.append(xf * v[i])
				norms.append((xf.basis * nn[i]).normalized() if nn != null else Vector3.UP)
				cols.append(col * vc[i].linear_to_srgb() if vc != null and vc.size() > i else col)
	root.free()
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var out := ArrayMesh.new()
	if verts.size() > 0:
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_meshes[path] = out
	return out

func _multi(parent: Node, path: String, xfs: Array, view: float, shadow: bool) -> void:
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _mesh(path)
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = _mat
	mi.visibility_range_end = view
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)

func _landmark(r: int, path: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(path) + r
	var size := _mesh(path).get_aabb().get_longest_axis_size()
	var count := 3 if size > 150.0 else (7 if size > 60.0 else (14 if size > 25.0 else 30))
	var floating := (r == 1 or r == 4) and _has(path.get_file(), FLOAT)
	var xfs: Array = []
	for i in count:
		var p := _center(r) + Vector2.from_angle(rng.randf() * TAU) * sqrt(rng.randf()) * R * 0.75
		var y := maxf(height(r, p.x, p.y) - 0.5, 0.0)
		if floating:
			y += rng.randf_range(160.0, 550.0)
		xfs.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(p.x, y, p.y)))
	_multi(self, path, xfs, 2500.0 + size * 60.0, size > 20.0)
	var col_path := path.replace(".glb", "-colonly.glb")
	if size < 8.0 or not ResourceLoader.exists(col_path):
		return
	var root: Node = (load(col_path) as PackedScene).instantiate()
	var shapes: Array = []
	for cs in root.find_children("*", "CollisionShape3D", true, false):
		shapes.append(cs.shape)
	root.free()
	if shapes.is_empty():
		var m := _mesh(col_path)
		if m.get_surface_count() > 0:
			shapes.append(m.create_trimesh_shape())
	var body := StaticBody3D.new()
	add_child(body)
	for xf in xfs:
		for s in shapes:
			var c := CollisionShape3D.new()
			c.shape = s
			c.transform = xf
			body.add_child(c)

func _creature(r: int, path: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(path)
	var flies := path.contains("chim") or path.contains("bay") or path.contains("hac")
	for i in 5:
		var n: Node3D = (load(path) as PackedScene).instantiate()
		var p := _center(r) + Vector2.from_angle(rng.randf() * TAU) * rng.randf() * R * 0.6
		var y := maxf(height(r, p.x, p.y), 0.0) + (rng.randf_range(40.0, 200.0) if flies else 0.0)
		add_child(n)
		n.position = Vector3(p.x, y, p.y)
		for g in n.find_children("*", "GeometryInstance3D", true, false):
			g.visibility_range_end = 900.0
		for ap in n.find_children("*", "AnimationPlayer", true, false):
			for anim in ap.get_animation_list():
				if anim.ends_with("move"):
					ap.get_animation(anim).loop_mode = Animation.LOOP_LINEAR
					ap.play(anim)
		if flies:
			_movers.append([n, n.position, rng.randf() * TAU])

func _build_cell(key: Vector2i, r: int) -> void:
	var node := Node3D.new()
	add_child(node)
	_cells[key] = node
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	for layer in [[_trees[r], 170, 1800.0, true], [_ground[r], 600, 450.0, false]]:
		var pool: Array = layer[0]
		if pool.is_empty():
			continue
		var bins := {}
		for i in int(layer[1] * DENSITY):
			var x := (key.x + rng.randf()) * CELL
			var z := (key.y + rng.randf()) * CELL
			var path: String = pool[rng.randi() % pool.size()]
			var h := height(r, x, z)
			var water := path.contains("san_ho") or path.contains("la_sung")
			if path.contains("la_sung"):
				h = 0.0
			elif h < 1.5 and not water:
				continue
			var size := _mesh(path).get_aabb().get_longest_axis_size()
			var s := rng.randf_range(0.7, 1.4) * minf(1.0, 45.0 / maxf(size, 1.0))
			if not bins.has(path):
				bins[path] = []
			bins[path].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * s), Vector3(x, h - 0.6, z)))
		for path in bins:
			_multi(node, path, bins[path], layer[2], layer[3])

func _process(delta: float) -> void:
	_t += delta
	for m in _movers:
		var a: float = _t * 0.15 + m[2]
		m[0].position = m[1] + Vector3(cos(a), 0, sin(a)) * 120.0
		m[0].rotation.y = PI - a
	if not _jobs.is_empty():
		(_jobs.pop_back()[0] as Callable).call()
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := Vector2(cam.global_position.x, cam.global_position.z)
	var region := -1
	for r in 10:
		if p.distance_to(_center(r)) < R:
			region = r
	if region != _region:
		_region = region
		_amb.stop()
		if region >= 0:
			_amb.stream = load(ART + "audio/" + AMB[region] + ".ogg")
			_amb.play()
	for key in _cells.keys():
		if ((Vector2(key) + Vector2(0.5, 0.5)) * CELL).distance_to(p) > NEAR + 600.0:
			_cells[key].queue_free()
			_cells.erase(key)
	if region < 0:
		return
	# mỗi khung hình chỉ dựng 1 ô gần nhất còn thiếu để không khựng
	var best := Vector2i.ZERO
	var best_d := NEAR
	var here := Vector2i((p / CELL).floor())
	for i in range(-4, 5):
		for j in range(-4, 5):
			var key := here + Vector2i(i, j)
			var mid := (Vector2(key) + Vector2(0.5, 0.5)) * CELL
			var d := mid.distance_to(p)
			if d < best_d and not _cells.has(key) and mid.distance_to(_center(region)) < R * 0.9:
				best = key
				best_d = d
	if best_d < NEAR:
		_build_cell(best, region)
