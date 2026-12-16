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

	_plant_trees()
	_plant_grass()
	_build_runway_details()
	_build_buildings_details()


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

	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.22
	trunk.bottom_radius = 0.4
	trunk.height = 3.4
	trunk.radial_segments = 6
	trunk.rings = 1
	var pine := CylinderMesh.new()
	pine.top_radius = 0.0
	pine.bottom_radius = 2.7
	pine.height = 9.0
	pine.radial_segments = 8
	pine.rings = 1
	var broad := SphereMesh.new()
	broad.radius = 3.1
	broad.height = 5.4
	broad.radial_segments = 8
	broad.rings = 4
	var palm_trunk := CylinderMesh.new()
	palm_trunk.top_radius = 0.16
	palm_trunk.bottom_radius = 0.3
	palm_trunk.height = 8.0
	palm_trunk.radial_segments = 6
	palm_trunk.rings = 1
	var palm_crown := SphereMesh.new()
	palm_crown.radius = 3.4
	palm_crown.height = 1.5
	palm_crown.radial_segments = 8
	palm_crown.rings = 3

	var plain_c := PackedColorArray()
	_add_multimesh("PineTrunks", trunk, trunk_mat, pine_t, plain_c, Vector3(0, 1.7, 0))
	_add_multimesh("PineCrowns", pine, leaf_mat, pine_t, pine_c, Vector3(0, 7.0, 0))
	_add_multimesh("BroadTrunks", trunk, trunk_mat, broad_t, plain_c, Vector3(0, 1.7, 0))
	_add_multimesh("BroadCrowns", broad, leaf_mat, broad_t, broad_c, Vector3(0, 5.6, 0))
	_add_multimesh("PalmTrunks", palm_trunk, trunk_mat, palm_t, plain_c, Vector3(0, 4.0, 0))
	_add_multimesh("PalmCrowns", palm_crown, leaf_mat, palm_t, palm_c, Vector3(0, 8.2, 0))


func _add_multimesh(node_name: String, mesh: Mesh, mat: Material, xf: Array[Transform3D], colors: PackedColorArray, local_offset: Vector3) -> void:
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
	add_child(mmi)



# ---------------------------------------------------------------- Cỏ (bụi lay theo gió, chia ô để cắt theo khoảng cách)

func _make_tuft_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	var blades: int = 5
	for b in blades:
		var ang: float = TAU * float(b) / float(blades) + 0.4
		var dirv := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dirv.z, 0.0, dirv.x)
		var hgt: float = 0.55 + 0.25 * float(b % 3)
		var lean: float = 0.18 + 0.06 * float(b % 2)
		var base: Vector3 = dirv * 0.10
		verts.append(base - side * 0.07)
		verts.append(base + side * 0.07)
		verts.append(base + dirv * lean + Vector3(0.0, hgt, 0.0))
		uvs.append(Vector2(0.0, 0.0))
		uvs.append(Vector2(1.0, 0.0))
		uvs.append(Vector2(0.5, 1.0))
		for k in 3:
			norms.append(Vector3.UP)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


func _plant_grass() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var mesh: ArrayMesh = _make_tuft_mesh()
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://res/assets/shaders/grass.gdshader")

	var cell: float = 140.0
	var bucket_t: Dictionary = {}
	var bucket_c: Dictionary = {}
	var main: Dictionary = _islands[0]
	var c: Vector2 = main["c"]
	var r: Vector2 = main["r"]
	for a in 30000:
		var x: float = c.x + rng.randf_range(-0.9, 0.9) * r.x
		var z: float = c.y + rng.randf_range(-0.9, 0.9) * r.y
		if absf(x) < 23.0 and z > RUNWAY_Z_MIN - 12.0 and z < RUNWAY_Z_MAX + 12.0:
			continue   # không mọc cỏ trên nhựa đường
		var h: float = _height(x, z)
		if h < 3.7 or h > 34.0:
			continue
		var sc: float = rng.randf_range(0.8, 1.7)
		var tint: float = rng.randf_range(0.82, 1.18)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.85, 1.4), sc))
		var key := Vector2i(floori(x / cell), floori(z / cell))
		if not bucket_t.has(key):
			var ta: Array[Transform3D] = []
			bucket_t[key] = ta
			bucket_c[key] = []
		(bucket_t[key] as Array[Transform3D]).append(Transform3D(b, Vector3(x, h - 0.05, z)))
		(bucket_c[key] as Array).append(Color(tint, tint * rng.randf_range(0.95, 1.1), tint * 0.9))

	for key in bucket_t.keys():
		var xf: Array[Transform3D] = bucket_t[key]
		var cols: Array = bucket_c[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = xf.size()
		for i in xf.size():
			mm.set_instance_transform(i, xf[i])
			mm.set_instance_color(i, cols[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Grass_%d_%d" % [key.x, key.y]
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 300.0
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
	_add_multimesh("RunwayLamps", lamp, lamp_mat, xf_lamp, PackedColorArray(), Vector3.ZERO)
	_add_multimesh("ThresholdGreen", lamp, green_mat, xf_green, PackedColorArray(), Vector3.ZERO)
	_add_multimesh("ThresholdRed", lamp, red_mat, xf_red, PackedColorArray(), Vector3.ZERO)

	# Vạch mép đường băng
	var edge := BoxMesh.new()
	edge.size = Vector3(0.8, 0.04, 740.0)
	var xf_edge: Array[Transform3D] = [
		Transform3D(Basis(), Vector3(-17.0, 4.1, -80.0)),
		Transform3D(Basis(), Vector3(17.0, 4.1, -80.0)),
	]
	_add_multimesh("RunwayEdges", edge, white_mat, xf_edge, PackedColorArray(), Vector3.ZERO)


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
