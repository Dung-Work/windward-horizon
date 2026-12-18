extends StaticBody3D
## IslandTerrain.gd - Sinh địa hình đảo từ một hàm độ cao (bờ biển tự nhiên, bãi cát, đồi, núi),
## thêm 3 đảo nhỏ, rừng cây (MultiMesh), đèn đường băng và chi tiết nhà chờ/tháp.
## Đường băng nằm trên vùng phẳng cao 4 m (khớp với CSG Runway trong MainWorld.tscn).

const TERRAIN_SHADER := preload("res://res/assets/shaders/terrain.gdshader")

const RUNWAY_Z_MIN := -470.0
const RUNWAY_Z_MAX := 310.0
const FLAT_HEIGHT := 4.0

# Đảo chính + đảo nhỏ: tâm, bán kính (ellipse), độ nhiễu bờ, đỉnh núi (chỉ đảo nhỏ)
var _islands: Array = [
	{"c": Vector2(0.0, -100.0), "r": Vector2(430.0, 620.0), "wob": 0.07, "main": true, "peak": 0.0},
	{"c": Vector2(1150.0, -520.0), "r": Vector2(150.0, 115.0), "wob": 0.10, "main": false, "peak": 38.0},
	{"c": Vector2(-1050.0, 420.0), "r": Vector2(200.0, 165.0), "wob": 0.10, "main": false, "peak": 58.0},
	{"c": Vector2(350.0, 1300.0), "r": Vector2(115.0, 100.0), "wob": 0.10, "main": false, "peak": 26.0},
]
# Núi trên đảo chính: x, z, cao, bán kính
const PEAKS := [
	Vector3(235.0, -190.0, 88.0), Vector3(-245.0, 70.0, 56.0), Vector3(-120.0, -470.0, 44.0),
]
const PEAK_SIGMA := [95.0, 85.0, 75.0]
# LOD cây: gom cây theo ô 220 m để frustum/occlusion culling và visibility_range hoạt động theo cụm.
const TREE_CELL := 220.0
const TREE_LOD_NEAR_END := 270.0   # trong 270 m: cây đầy đủ + bóng
const TREE_LOD_FAR_BEGIN := 260.0   # chồng 10 m để không hở khi đổi LOD
const TREE_LOD_FAR_END := 1200.0    # 260–1200 m: cây rút gọn, không bóng

var _n_coast := FastNoiseLite.new()
var _n_hill := FastNoiseLite.new()
var _n_ridge := FastNoiseLite.new()
var _n_forest := FastNoiseLite.new()
var _mat: ShaderMaterial


func _ready() -> void:
	_cfg(_n_coast, 101, 0.0065, 3)
	_cfg(_n_hill, 202, 0.0042, 4)
	_cfg(_n_ridge, 303, 0.0075, 3)
	_cfg(_n_forest, 404, 0.011, 3)

	_mat = ShaderMaterial.new()
	_mat.shader = TERRAIN_SHADER
	_mat.set_shader_parameter("noise_a", _noise_tex(7, 0.012))
	_mat.set_shader_parameter("noise_b", _noise_tex(19, 0.03))

	_build_chunk(Rect2(-720.0, -1120.0, 1440.0, 2040.0), 6.0, "TerrainMain")
	for i in range(1, _islands.size()):
		var isl: Dictionary = _islands[i]
		var c: Vector2 = isl["c"]
		var r: Vector2 = isl["r"]
		var ext := Vector2(r.x * 1.75, r.y * 1.75)
		_build_chunk(Rect2(c - ext, ext * 2.0), 5.0, "TerrainIslet%d" % i)

	_build_occluders()
	_plant_trees()
	_build_runway_details()
	_build_buildings_details()


## Hộp che (occluder) nằm gọn bên trong các đỉnh núi lớn: mọi vật thể phía sau bị GPU bỏ qua.
func _build_occluders() -> void:
	for k in PEAKS.size():
		var pk: Vector3 = PEAKS[k]
		var s: float = PEAK_SIGMA[k]
		var occ := OccluderInstance3D.new()
		occ.name = "MountainOccluder%d" % k
		var box := BoxOccluder3D.new()
		var h: float = clampf(pk.z * 0.55, 22.0, 48.0)
		box.size = Vector3(s * 0.85, h, s * 0.85)
		occ.occluder = box
		occ.position = Vector3(pk.x, FLAT_HEIGHT + h * 0.5 + 2.0, pk.y)
		add_child(occ)
	# Đảo đá nhỏ có đỉnh cao: một hộp che dưới sườn núi.
	for i in range(1, _islands.size()):
		var isl: Dictionary = _islands[i]
		var c: Vector2 = isl["c"]
		var r: Vector2 = isl["r"]
		var peak: float = float(isl["peak"])
		if peak < 40.0:
			continue
		var occ2 := OccluderInstance3D.new()
		var box2 := BoxOccluder3D.new()
		box2.size = Vector3(r.x * 0.35, peak * 0.32, r.y * 0.35)
		occ2.occluder = box2
		occ2.position = Vector3(c.x, peak * 0.18, c.y)
		add_child(occ2)


# ---------------------------------------------------------------- Hàm độ cao

func _cfg(n: FastNoiseLite, seed_v: int, freq: float, octaves: int) -> void:
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_v
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = 0.5


func _profile(d: float) -> float:
	var h: float = FLAT_HEIGHT
	h = lerpf(h, -1.2, smoothstep(0.80, 0.93, d))
	h = lerpf(h, -22.0, smoothstep(0.93, 1.20, d))
	h = lerpf(h, -60.0, smoothstep(1.20, 1.65, d))
	return h


func _corridor_mask(x: float, z: float) -> float:
	var dz: float = maxf(maxf(z - RUNWAY_Z_MAX, RUNWAY_Z_MIN - z), 0.0)
	return smoothstep(95.0, 280.0, sqrt(x * x + dz * dz))


func _height(x: float, z: float) -> float:
	var best: float = -60.0
	for isl in _islands:
		var c: Vector2 = isl["c"]
		var r: Vector2 = isl["r"]
		var px: float = (x - c.x) / r.x
		var pz: float = (z - c.y) / r.y
		var d0: float = sqrt(px * px + pz * pz)
		if d0 > 1.75:
			continue
		var d: float = d0 + _n_coast.get_noise_2d(x, z) * float(isl["wob"])
		var h: float = _profile(d)
		if bool(isl["main"]):
			var land: float = 1.0 - smoothstep(0.40, 0.84, d)
			if land > 0.0:
				var cm: float = _corridor_mask(x, z)
				if cm > 0.0:
					var f: float = _n_hill.get_noise_2d(x, z) * 0.5 + 0.5
					var add: float = pow(f, 1.6) * 30.0
					var ridge: float = pow(1.0 - absf(_n_ridge.get_noise_2d(x, z)), 3.0)
					for k in PEAKS.size():
						var pk: Vector3 = PEAKS[k]
						var s: float = PEAK_SIGMA[k]
						var g: float = exp(-((x - pk.x) * (x - pk.x) + (z - pk.y) * (z - pk.y)) / (2.0 * s * s))
						add += pk.z * g * (0.78 + 0.45 * ridge)
					h += add * land * cm
		else:
			var peak: float = float(isl["peak"])
			var bump: float = pow(1.0 - smoothstep(0.0, 0.8, d), 1.5) * peak
			bump *= 0.75 + 0.5 * (_n_hill.get_noise_2d(x * 1.7, z * 1.7) * 0.5 + 0.5)
			h += bump * (1.0 - smoothstep(0.55, 0.85, d))
		best = maxf(best, h)
	return best


# ---------------------------------------------------------------- Dựng lưới địa hình

func _build_chunk(rect: Rect2, cell: float, node_name: String) -> void:
	var nx: int = int(rect.size.x / cell)
	var nz: int = int(rect.size.y / cell)
	var vx: int = nx + 1
	var vz: int = nz + 1
	var heights := PackedFloat32Array()
	heights.resize(vx * vz)
	for i in vx:
		var x: float = rect.position.x + float(i) * cell
		for j in vz:
			heights[i * vz + j] = _height(x, rect.position.y + float(j) * cell)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	verts.resize(vx * vz)
	norms.resize(vx * vz)
	for i in vx:
		for j in vz:
			var k: int = i * vz + j
			verts[k] = Vector3(rect.position.x + float(i) * cell, heights[k], rect.position.y + float(j) * cell)
			var hl: float = heights[maxi(i - 1, 0) * vz + j]
			var hr: float = heights[mini(i + 1, vx - 1) * vz + j]
			var hd: float = heights[i * vz + maxi(j - 1, 0)]
			var hu: float = heights[i * vz + mini(j + 1, vz - 1)]
			norms[k] = Vector3(hl - hr, 2.0 * cell, hd - hu).normalized()

	var idx := PackedInt32Array()
	var faces := PackedVector3Array()
	for i in nx:
		for j in nz:
			var a: int = i * vz + j
			var b: int = (i + 1) * vz + j
			var c: int = i * vz + j + 1
			var d: int = (i + 1) * vz + j + 1
			var hmax: float = maxf(maxf(heights[a], heights[b]), maxf(heights[c], heights[d]))
			if hmax < -45.0:
				continue   # đáy biển sâu: bị nước che hoàn toàn
			idx.append_array([a, b, c, b, d, c])
			if hmax > -3.0:
				faces.append_array([verts[a], verts[b], verts[c], verts[b], verts[d], verts[c]])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = _mat
	add_child(mi)

	if faces.size() > 0:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		shape.backface_collision = true
		var cs := CollisionShape3D.new()
		cs.name = node_name + "Collision"
		cs.shape = shape
		add_child(cs)


func _noise_tex(seed_v: int, freq: float) -> ImageTexture:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_v
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	var img: Image = n.get_seamless_image(256, 256, false, false, 0.2)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- Cây cối

func _plant_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var pine_t: Array[Transform3D] = []
	var pine_c := PackedColorArray()
	var broad_t: Array[Transform3D] = []
	var broad_c := PackedColorArray()
	var palm_t: Array[Transform3D] = []
	var palm_c := PackedColorArray()

	for k in _islands.size():
		var isl: Dictionary = _islands[k]
		var c: Vector2 = isl["c"]
		var r: Vector2 = isl["r"]
		var attempts: int = 9000 if bool(isl["main"]) else 900
		for a in attempts:
			var x: float = c.x + rng.randf_range(-1.0, 1.0) * r.x
			var z: float = c.y + rng.randf_range(-1.0, 1.0) * r.y
			var h: float = _height(x, z)
			if h < 1.4 or h > 52.0:
				continue
			if bool(isl["main"]) and _corridor_mask(x, z) < 0.12:
				continue
			var hx: float = _height(x + 3.0, z) - _height(x - 3.0, z)
			var hz: float = _height(x, z + 3.0) - _height(x, z - 3.0)
			if absf(hx) > 2.6 or absf(hz) > 2.6:
				continue
			var forest: float = _n_forest.get_noise_2d(x, z) * 0.5 + 0.5
			var s: float = rng.randf_range(0.75, 1.55)
			var yaw: float = rng.randf() * TAU
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
			var origin := Vector3(x, h - 0.2, z)
			if h < 6.5:
				if rng.randf() < 0.20 + forest * 0.15:
					palm_t.append(Transform3D(basis, origin))
					palm_c.append(Color(0.30, 0.55, 0.20).lerp(Color(0.45, 0.65, 0.25), rng.randf()))
			elif forest > 0.42 and rng.randf() < forest:
				if h > 26.0 or rng.randf() < 0.45:
					pine_t.append(Transform3D(basis, origin))
					pine_c.append(Color(0.10, 0.32, 0.17).lerp(Color(0.16, 0.42, 0.20), rng.randf()))
				else:
					broad_t.append(Transform3D(basis, origin))
					broad_c.append(Color(0.24, 0.48, 0.14).lerp(Color(0.40, 0.58, 0.16), rng.randf()))

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.33, 0.22, 0.13)
	trunk_mat.roughness = 0.95
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.vertex_color_use_as_albedo = true
	leaf_mat.albedo_color = Color(0.62, 0.66, 0.6)
	leaf_mat.roughness = 0.85

	leaf_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Mesh cây đầy đủ (LOD gần, < 260 m) và bản rút gọn (LOD xa, >= 260 m, tối đa 1200 m).
	var trunk := _tree_tube_mesh(3.6, 0.42, 0.22, 7, 0.0, 2)
	var pine := _tree_tiers_mesh([[0.0, 5.4, 3.35], [2.1, 4.4, 2.55], [4.2, 4.2, 1.65]])
	var broad := _tree_canopy_mesh()
	var palm_trunk := _tree_tube_mesh(8.0, 0.34, 0.16, 7, 0.95, 5)
	var palm_crown := _tree_fronds_mesh()
	# LOD xa: nón đơn 6 cạnh (12 tris), 1 khối tán thấp (24 tris), thân dừa 4 cạnh × 2 đốt (16 tris), 4 tàu lá (16 tris).
	var pine_far := _tree_tiers_mesh([[0.0, 7.2, 3.7]], 6)
	var broad_far := _tree_canopy_low_mesh()
	var palm_trunk_far := _tree_tube_mesh(8.0, 0.34, 0.16, 4, 0.95, 2)
	var palm_crown_far := _tree_fronds_low_mesh()

	# Gom cây theo ô không gian: mỗi ô có MultiMesh gần + xa riêng, AABB đúng theo ô.
	var buckets := {}
	for i in pine_t.size():
		_bucket_add(buckets, "pine", pine_t[i], pine_c[i])
	for i in broad_t.size():
		_bucket_add(buckets, "broad", broad_t[i], broad_c[i])
	for i in palm_t.size():
		_bucket_add(buckets, "palm", palm_t[i], palm_c[i])

	for key in buckets:
		var cell: Dictionary = buckets[key]
		var base: AABB = cell["aabb"]
		# Đệm ngang cho tán/tàu lá, đệm cao cho thân + tán (cây cao nhất ~16 m).
		var bounds := AABB(Vector3(base.position.x - 10.0, base.position.y - 2.0, base.position.z - 10.0), Vector3(base.size.x + 20.0, base.size.y + 22.0, base.size.z + 20.0))
		var tag := "%d_%d" % [key.x, key.y]
		var xf: Array = cell["pine"]
		if not xf.is_empty():
			_add_multimesh("PineTrunks_" + tag, trunk, trunk_mat, xf, PackedColorArray(), Vector3.ZERO, true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("PineCrowns_" + tag, pine, leaf_mat, xf, cell["pine_c"], Vector3(0, 2.0, 0), true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("PineFar_" + tag, pine_far, leaf_mat, xf, cell["pine_c"], Vector3.ZERO, false, TREE_LOD_FAR_END, bounds, TREE_LOD_FAR_BEGIN)
		xf = cell["broad"]
		if not xf.is_empty():
			_add_multimesh("BroadTrunks_" + tag, trunk, trunk_mat, xf, PackedColorArray(), Vector3.ZERO, true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("BroadCrowns_" + tag, broad, leaf_mat, xf, cell["broad_c"], Vector3(0, 5.8, 0), true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("BroadFar_" + tag, broad_far, leaf_mat, xf, cell["broad_c"], Vector3.ZERO, false, TREE_LOD_FAR_END, bounds, TREE_LOD_FAR_BEGIN)
		xf = cell["palm"]
		if not xf.is_empty():
			_add_multimesh("PalmTrunks_" + tag, palm_trunk, trunk_mat, xf, PackedColorArray(), Vector3.ZERO, true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("PalmCrowns_" + tag, palm_crown, leaf_mat, xf, cell["palm_c"], Vector3(0, 8.0, 0), true, TREE_LOD_NEAR_END, bounds)
			_add_multimesh("PalmTrunksFar_" + tag, palm_trunk_far, trunk_mat, xf, PackedColorArray(), Vector3.ZERO, false, TREE_LOD_FAR_END, bounds, TREE_LOD_FAR_BEGIN)
			_add_multimesh("PalmCrownsFar_" + tag, palm_crown_far, leaf_mat, xf, cell["palm_c"], Vector3.ZERO, false, TREE_LOD_FAR_END, bounds, TREE_LOD_FAR_BEGIN)


func _bucket_add(buckets: Dictionary, species: String, t: Transform3D, col: Color) -> void:
	var key := Vector2i(floori(t.origin.x / TREE_CELL), floori(t.origin.z / TREE_CELL))
	if not buckets.has(key):
		buckets[key] = {"aabb": AABB(t.origin, Vector3.ZERO), "pine": [], "pine_c": PackedColorArray(), "broad": [], "broad_c": PackedColorArray(), "palm": [], "palm_c": PackedColorArray()}
	var cell: Dictionary = buckets[key]
	var xf: Array = cell[species]
	xf.append(t)
	cell[species] = xf
	var cols: PackedColorArray = cell[species + "_c"]
	cols.append(col)
	cell[species + "_c"] = cols
	var box: AABB = cell["aabb"]
	box = box.expand(t.origin)
	cell["aabb"] = box


## Thân cây: ống trụ nhiều đốt, có thể uốn cong (dừa).
func _tree_tube_mesh(height: float, r_bot: float, r_top: float, sides: int, bend: float, rings: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in rings + 1:
		var t: float = float(i) / float(rings)
		var y: float = height * t
		var cx: float = bend * t * t
		var rad: float = lerpf(r_bot, r_top, t)
		for j in sides:
			var a: float = TAU * float(j) / float(sides)
			st.add_vertex(Vector3(cx + cos(a) * rad, y, sin(a) * rad))
	for i in rings:
		for j in sides:
			var j2: int = (j + 1) % sides
			var l0: int = i * sides + j
			var l1: int = i * sides + j2
			var u0: int = (i + 1) * sides + j
			var u1: int = (i + 1) * sides + j2
			st.add_index(l0); st.add_index(u0); st.add_index(l1)
			st.add_index(u0); st.add_index(u1); st.add_index(l1)
	st.generate_normals()
	return st.commit()


## Tán lá kim: nhiều tầng nón chồng nhau, đỉnh nhọn (thay CylinderMesh 1 tầng).
func _tree_tiers_mesh(tiers: Array, sides: int = 8) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base: int = 0
	for tier in tiers:
		var by: float = tier[0]
		var h: float = tier[1]
		var rad: float = tier[2]
		for j in sides:
			var a: float = TAU * float(j) / float(sides)
			var rr: float = rad * (0.9 if j % 2 == 0 else 1.06)
			st.add_vertex(Vector3(cos(a) * rr, by, sin(a) * rr))
		st.add_vertex(Vector3(0.0, by + h, 0.0))
		var apex: int = base + sides
		for j in sides:
			var j2: int = (j + 1) % sides
			st.add_index(base + j); st.add_index(apex); st.add_index(base + j2)
		base += sides + 1
	st.generate_normals()
	return st.commit()


func _tree_add_blob(st: SurfaceTool, base: int, c: Vector3, r: float, rings: int, segs: int) -> int:
	st.add_vertex(c + Vector3(0, -r, 0))
	var ring_start: int = base + 1
	for i in range(1, rings):
		var phi: float = -PI * 0.5 + PI * float(i) / float(rings)
		var cy: float = sin(phi) * r
		var cr: float = cos(phi) * r
		for j in segs:
			var th: float = TAU * float(j) / float(segs)
			st.add_vertex(c + Vector3(cos(th) * cr, cy, sin(th) * cr))
	var top_idx: int = ring_start + (rings - 1) * segs
	st.add_vertex(c + Vector3(0, r, 0))
	for j in segs:
		var j2: int = (j + 1) % segs
		st.add_index(base); st.add_index(ring_start + j); st.add_index(ring_start + j2)
	for i in range(rings - 2):
		for j in segs:
			var j2: int = (j + 1) % segs
			var l0: int = ring_start + i * segs + j
			var l1: int = ring_start + i * segs + j2
			var u0: int = ring_start + (i + 1) * segs + j
			var u1: int = ring_start + (i + 1) * segs + j2
			st.add_index(l0); st.add_index(u0); st.add_index(l1)
			st.add_index(u0); st.add_index(u1); st.add_index(l1)
	var top_ring: int = ring_start + (rings - 2) * segs
	for j in segs:
		var j2: int = (j + 1) % segs
		st.add_index(top_idx); st.add_index(top_ring + j2); st.add_index(top_ring + j)
	return 1 + (rings - 1) * segs + 1


## Tán lá rộng: 3 khối cầu lệch nhau tạo dáng tán tự nhiên.
func _tree_canopy_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base: int = 0
	for b in [[Vector3(0.0, 0.4, 0.0), 3.0], [Vector3(1.85, -0.35, 0.45), 2.0], [Vector3(-1.55, -0.35, -0.75), 2.15]]:
		base += _tree_add_blob(st, base, b[0], float(b[1]), 4, 7)
	st.generate_normals()
	return st.commit()


## Tán dừa: 7 tàu lá dài cong xuống, hai mặt để nhìn từ dưới.
func _tree_fronds_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var fronds := 7
	for f in fronds:
		var a: float = TAU * float(f) / float(fronds) + 0.3
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-sin(a), 0.0, cos(a))
		var pts := [Vector3.ZERO, dir * 1.35 + Vector3.UP * 0.4, dir * 2.75 - Vector3.UP * 0.2, dir * 3.9 - Vector3.UP * 1.4]
		var widths := [0.26, 0.62, 0.42, 0.04]
		var base: int = f * 8
		for k in 4:
			var w: float = widths[k]
			st.add_vertex(pts[k] - side * w)
			st.add_vertex(pts[k] + side * w)
		for k in 3:
			var l0: int = base + k * 2
			var r0: int = l0 + 1
			var l1: int = l0 + 2
			var r1: int = l0 + 3
			st.add_index(l0); st.add_index(r0); st.add_index(l1)
			st.add_index(r0); st.add_index(r1); st.add_index(l1)
	st.generate_normals()
	return st.commit()


## Tán rộng LOD xa: 1 khối cầu thấp, 6 cạnh (24 tam giác).
func _tree_canopy_low_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tree_add_blob(st, 0, Vector3(0.0, 4.0, 0.0), 3.8, 3, 6)
	st.generate_normals()
	return st.commit()


## Tán dừa LOD xa: 4 tàu lá, mỗi tàu 2 đoạn (16 tam giác).
func _tree_fronds_low_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base_y := Vector3(0.0, 8.0, 0.0)
	var widths := [0.30, 0.80, 0.08]
	for f in 4:
		var a: float = TAU * float(f) / 4.0 + 0.5
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-sin(a), 0.0, cos(a))
		var pts := [base_y, base_y + dir * 1.9 + Vector3.UP * 0.5, base_y + dir * 3.7 - Vector3.UP * 1.1]
		var base: int = f * 6
		for k in 3:
			var w: float = widths[k]
			st.add_vertex(pts[k] - side * w)
			st.add_vertex(pts[k] + side * w)
		for k in 2:
			var l0: int = base + k * 2
			var r0: int = l0 + 1
			var l1: int = l0 + 2
			var r1: int = l0 + 3
			st.add_index(l0); st.add_index(r0); st.add_index(l1)
			st.add_index(r0); st.add_index(r1); st.add_index(l1)
	st.generate_normals()
	return st.commit()


func _add_multimesh(node_name: String, mesh: Mesh, mat: Material, xf: Array, colors: PackedColorArray, local_offset: Vector3, shadow: bool = true, view_end: float = 0.0, custom_box: AABB = AABB(), view_begin: float = 0.0) -> void:
	if xf.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors.size() == xf.size()
	mm.mesh = mesh
	mm.instance_count = xf.size()
	for i in xf.size():
		var t: Transform3D = xf[i]
		t.origin += t.basis * local_offset
		mm.set_instance_transform(i, t)
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	if not shadow:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if view_end > 0.0:
		mmi.visibility_range_end = view_end
	if view_begin > 0.0:
		mmi.visibility_range_begin = view_begin
	if custom_box.size.x > 0.0:
		mmi.custom_aabb = custom_box
	add_child(mmi)



# ---------------------------------------------------------------- Đường băng, đèn, nhà

func _build_runway_details() -> void:
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(1.0, 0.92, 0.7)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.85, 0.5)
	lamp_mat.emission_energy_multiplier = 3.0
	var green_mat := StandardMaterial3D.new()
	green_mat.albedo_color = Color(0.2, 1.0, 0.4)
	green_mat.emission_enabled = true
	green_mat.emission = Color(0.1, 1.0, 0.3)
	green_mat.emission_energy_multiplier = 3.5
	var red_mat := StandardMaterial3D.new()
	red_mat.albedo_color = Color(1.0, 0.2, 0.15)
	red_mat.emission_enabled = true
	red_mat.emission = Color(1.0, 0.1, 0.08)
	red_mat.emission_energy_multiplier = 3.5
	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.95, 0.95, 0.92)
	white_mat.roughness = 0.8

	var lamp := BoxMesh.new()
	lamp.size = Vector3(0.7, 0.5, 0.7)
	var xf_lamp: Array[Transform3D] = []
	var xf_green: Array[Transform3D] = []
	var xf_red: Array[Transform3D] = []
	var z: float = 280.0
	while z >= -440.0:
		for sx in [-19.5, 19.5]:
			xf_lamp.append(Transform3D(Basis(), Vector3(sx, 4.3, z)))
		z -= 40.0
	for sx in [-16.0, -8.0, 8.0, 16.0]:
		xf_green.append(Transform3D(Basis(), Vector3(sx, 4.3, 286.0)))
		xf_red.append(Transform3D(Basis(), Vector3(sx, 4.3, -446.0)))
	_add_multimesh("RunwayLamps", lamp, lamp_mat, xf_lamp, PackedColorArray(), Vector3.ZERO, false)
	_add_multimesh("ThresholdGreen", lamp, green_mat, xf_green, PackedColorArray(), Vector3.ZERO, false)
	_add_multimesh("ThresholdRed", lamp, red_mat, xf_red, PackedColorArray(), Vector3.ZERO, false)

	# Vạch mép đường băng
	var edge := BoxMesh.new()
	edge.size = Vector3(0.8, 0.04, 740.0)
	var xf_edge: Array[Transform3D] = [
		Transform3D(Basis(), Vector3(-17.0, 4.1, -80.0)),
		Transform3D(Basis(), Vector3(17.0, 4.1, -80.0)),
	]
	_add_multimesh("RunwayEdges", edge, white_mat, xf_edge, PackedColorArray(), Vector3.ZERO, false)


func _build_buildings_details() -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.25, 0.45, 0.6)
	glass.metallic = 0.5
	glass.roughness = 0.15
	glass.emission_enabled = true
	glass.emission = Color(0.25, 0.5, 0.7)
	glass.emission_energy_multiplier = 0.6
	var roof := StandardMaterial3D.new()
	roof.albedo_color = Color(0.55, 0.18, 0.14)
	roof.roughness = 0.7
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.45, 0.48, 0.52)
	metal.metallic = 0.6
	metal.roughness = 0.4

	# Tháp không lưu: buồng kính + mái + cột ăng-ten
	var cab := MeshInstance3D.new()
	var cab_mesh := BoxMesh.new()
	cab_mesh.size = Vector3(16.0, 4.5, 16.0)
	cab.mesh = cab_mesh
	cab.material_override = glass
	cab.position = Vector3(48.0, 30.2, 150.0)
	add_child(cab)
	var cab_roof := MeshInstance3D.new()
	var cr_mesh := BoxMesh.new()
	cr_mesh.size = Vector3(18.0, 0.8, 18.0)
	cab_roof.mesh = cr_mesh
	cab_roof.material_override = roof
	cab_roof.position = Vector3(48.0, 33.0, 150.0)
	add_child(cab_roof)
	var mast := MeshInstance3D.new()
	var mast_mesh := CylinderMesh.new()
	mast_mesh.top_radius = 0.1
	mast_mesh.bottom_radius = 0.2
	mast_mesh.height = 9.0
	mast.mesh = mast_mesh
	mast.material_override = metal
	mast.position = Vector3(48.0, 37.5, 150.0)
	add_child(mast)

	# Nhà chứa máy bay: mái vòm
	var arch := MeshInstance3D.new()
	var arch_mesh := CylinderMesh.new()
	arch_mesh.top_radius = 13.0
	arch_mesh.bottom_radius = 13.0
	arch_mesh.height = 42.0
	arch_mesh.radial_segments = 24
	arch.mesh = arch_mesh
	arch.material_override = roof
	arch.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	arch.scale = Vector3(1.0, 1.0, 0.45)
	arch.position = Vector3(56.0, 16.0, 210.0)
	add_child(arch)
