extends StaticBody3D
## IslandTerrain.gd - Đảo Vọng Hải (Echo Isle), thay cho đảo cũ.
## • Hình học nằm trong echo_isle.glb (dựng từ mã three.js bằng tools/build_echo_isle.mjs):
##   địa hình chia 4×4 ô, đường băng 360 m, bến cảng, làng, rừng, thác, hải đăng, cối xay gió...
## • LOD/culling dùng tính năng sẵn có của Godot (không tự viết lại):
##   - Mesh LOD tự động: trình nhập glTF sinh LOD cho mọi mesh theo ngưỡng pixel của project.
##   - visibility_range: cây gần có bóng (<= 260 m) / cây xa không bóng (LOD bóng), chi tiết nhỏ (<= 340 m),
##     công trình (<= 1800 m). Cụm nào cũng được frustum + occlusion culling theo AABB riêng.
##   - OccluderInstance3D (hộp): nhà, hải đăng, cối xay gió che vật thể phía sau.
## • Độ cao lưu sẵn trong echo_isle_height.bin (lưới 2 m) cho cỏ OpenGrass, minimap và độ sâu bờ biển.

const ISLAND_SCENE := preload("res://res/assets/models/echo_isle.glb")
const HEIGHT_BIN := "res://res/assets/models/echo_isle_height.bin"
const ISLAND_SHADER := preload("res://res/assets/shaders/island.gdshader")
const EMISSIVE_SHADER := preload("res://res/assets/shaders/island_emissive.gdshader")
const BEAM_SHADER := preload("res://res/assets/shaders/lighthouse_beam.gdshader")
const LOD_RISE_SHADER := preload("res://res/assets/shaders/island_lod_rise.gdshader")

const SCALE := 6.5
const HEIGHT_RECT := Rect2(-552.0, -489.0, 1104.0, 978.0)
const HEIGHT_STEP := 3.0
const H_NX := 369
const H_NZ := 327
const MIN_H := -46.0
const MAX_H := 95.0
const MAP_RECT := Rect2(-488.0, -406.0, 976.0, 812.0)
const RUNWAY_Y := 27.40
const RUNWAY_Z := 87.75
const RUNWAY_HALF := 292.5

# Khoảng hiển thị cho từng nhóm node (mét). Khớp tiền tố tên node trong GLB.
const TREES_SHADOW_END := 260.0   # trong 260 m: cây đầy đủ + đổ bóng
const TREES_END := 1500.0         # 240–1500 m: bản sao không đổ bóng (LOD bóng), Godot tự LOD tam giác
const DETAILS_END := 340.0        # hoa, nấm, đèn lồng, thùng gỗ nhỏ
const PROPS_END := 1800.0

# Nhà trong làng (toạ độ gốc three.js: x, z, w, d, h, yaw) - dùng đặt hộp occluder.
const HOUSES := [
	[-20.5, 4.0, 4.6, 3.8, 3.0, 0.32], [-29.5, 1.5, 4.2, 3.5, 2.7, 0.62],
	[-24.5, -6.0, 5.0, 4.0, 3.3, 0.18], [-34.0, -8.0, 4.0, 3.4, 2.6, 0.78],
	[-21.0, -14.5, 4.4, 3.6, 2.9, 0.45], [-30.5, -17.5, 4.0, 3.4, 2.7, 0.85],
	[-16.0, -7.5, 3.9, 3.2, 2.6, -0.35],
]
const LIGHTHOUSE := [29.0, 33.0]
const WINDMILL := [-37.5, -2.0, 0.55]

var _hdata := PackedFloat32Array()
var _terrain_mat: ShaderMaterial
var _emissive_mat: ShaderMaterial
var _beam_mat: ShaderMaterial
var _rise_tree_mat: ShaderMaterial
var _rise_detail_mat: ShaderMaterial
var _rise_prop_mat: ShaderMaterial
var _shore_tex: ImageTexture
var _blades: Node3D
var _beam: Node3D
var _halo: Sprite3D
var _sky_weather: Node
var _beam_on := 0.0
var _noise_tex: ImageTexture
var _boats: Array[Node3D] = []
var _boat_y := PackedFloat32Array()
var _boat_t := 0.0
var _emissive_tick := 0.0
var _sun: DirectionalLight3D


func _ready() -> void:
	_sun = get_node_or_null("../Sun") as DirectionalLight3D
	_sky_weather = get_node_or_null("../SkyWeather")
	_load_heights()
	_spawn_island()
	_build_collision()
	_build_occluders()
	_push_shore()


func _load_heights() -> void:
	var f := FileAccess.open(HEIGHT_BIN, FileAccess.READ)
	if f == null:
		push_error("[IslandTerrain] Không mở được " + HEIGHT_BIN)
		return
	_hdata = f.get_buffer(f.get_length()).to_float32_array()


## Độ cao mặt đất thế giới (mét) tại (x, z); ngoài phạm vi đảo trả về đáy biển sâu.
func _height(x: float, z: float) -> float:
	if _hdata.is_empty():
		return MIN_H
	var u: float = (x - HEIGHT_RECT.position.x) / HEIGHT_STEP
	var v: float = (z - HEIGHT_RECT.position.y) / HEIGHT_STEP
	if u < 0.0 or v < 0.0 or u > float(H_NX - 1) or v > float(H_NZ - 1):
		return MIN_H
	var i: int = mini(int(u), H_NX - 2)
	var j: int = mini(int(v), H_NZ - 2)
	var fx: float = u - float(i)
	var fz: float = v - float(j)
	var at: int = j * H_NX + i
	return lerpf(lerpf(_hdata[at], _hdata[at + 1], fx), lerpf(_hdata[at + H_NX], _hdata[at + H_NX + 1], fx), fz)


func get_map_rect() -> Rect2:
	return MAP_RECT


func get_runway_segment() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-RUNWAY_HALF, RUNWAY_Z), Vector2(RUNWAY_HALF, RUNWAY_Z)])


# ---------------------------------------------------------------- Dựng GLB + LOD/culling

func _spawn_island() -> void:
	var root: Node3D = ISLAND_SCENE.instantiate() as Node3D
	root.name = "EchoIsleMesh"
	add_child(root)

	_terrain_mat = ShaderMaterial.new()
	_terrain_mat.shader = ISLAND_SHADER
	_noise_tex = _make_noise_tex(7, 0.03)
	_terrain_mat.set_shader_parameter("noise_tex", _noise_tex)
	_emissive_mat = ShaderMaterial.new()
	_emissive_mat.shader = EMISSIVE_SHADER
	_emissive_mat.set_shader_parameter("energy", 1.6)
	_emissive_mat.set_shader_parameter("day_factor", 0.6)
	_beam_mat = ShaderMaterial.new()
	_beam_mat.shader = BEAM_SHADER
	_beam_mat.set_shader_parameter("beam_on", 0.0)
	_beam_mat.set_shader_parameter("beam_length", 38.0 * SCALE)
	_beam_mat.set_shader_parameter("noise_tex", _noise_tex)
	_rise_tree_mat = _make_rise_mat(TREES_END, 180.0, 22.0)
	_rise_detail_mat = _make_rise_mat(DETAILS_END, 70.0, 10.0)
	_rise_prop_mat = _make_rise_mat(PROPS_END, 220.0, 26.0)

	for node in root.find_children("*", "MeshInstance3D", true, false):
		_setup_mesh(node as MeshInstance3D)

	_blades = root.find_child("WindmillBlades", true, false) as Node3D
	_beam = root.find_child("LighthouseBeam", true, false) as Node3D
	if _beam != null:
		_beam.visible = false
		_halo = _create_lighthouse_halo()
		_beam.get_parent().add_child(_halo)
		_halo.global_position = _beam.global_position
		_halo.visible = false
	for i in 3:
		var b := root.find_child("Boat_%d" % i, true, false) as Node3D
		if b != null:
			_boats.append(b)
			_boat_y.append(b.position.y)


func _setup_mesh(mi: MeshInstance3D) -> void:
	if mi == null:
		return
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var mesh: Mesh = mi.mesh
	if mesh != null:
		for s in mesh.get_surface_count():
			var m: Material = mesh.surface_get_material(s)
			var mn: String = m.resource_name if m != null else ""
			if mn == "IslandTerrain":
				mi.set_surface_override_material(s, _terrain_mat)
			elif mn == "IslandEmissive":
				mi.set_surface_override_material(s, _emissive_mat)
			elif mn == "FX_Beam":
				mi.set_surface_override_material(s, _beam_mat)
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var nm: String = mi.name
	if nm.begins_with("Terrain"):
		return
	if nm.begins_with("Trees_"):
		_apply_rise_material(mi, mesh, _rise_tree_mat)
		# LOD bóng bằng visibility_range của Godot: gần đổ bóng, xa tắt đổ bóng + chồi lên mượt bằng GPU vertex shader.
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = TREES_SHADOW_END
		mi.visibility_range_end_margin = 30.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		var far := MeshInstance3D.new()
		far.name = nm + "_Far"
		far.mesh = mesh
		far.transform = mi.transform
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		far.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		far.visibility_range_begin = TREES_SHADOW_END - 20.0
		far.visibility_range_begin_margin = 16.0
		far.visibility_range_end = TREES_END
		far.visibility_range_end_margin = 80.0
		far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if mesh != null:
			for s in mesh.get_surface_count():
				var ov: Material = mi.get_surface_override_material(s)
				if ov != null:
					far.set_surface_override_material(s, ov)
		mi.get_parent().add_child(far)
	elif nm.begins_with("Details_"):
		_apply_rise_material(mi, mesh, _rise_detail_mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = DETAILS_END
		mi.visibility_range_end_margin = 40.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	elif nm.begins_with("Props_"):
		_apply_rise_material(mi, mesh, _rise_prop_mat)
		mi.visibility_range_end = PROPS_END
		mi.visibility_range_end_margin = 80.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


func _create_lighthouse_halo() -> Sprite3D:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	var c := float(sz - 1) * 0.5
	for y in sz:
		for x in sz:
			var dx := (float(x) - c) / c
			var dy := (float(y) - c) / c
			var r := sqrt(dx * dx + dy * dy)
			var glow := exp(-r * r * 5.5)
			var star := (exp(-absf(dy) * 14.0) + exp(-absf(dx) * 14.0)) * 0.25 * clampf(1.0 - r, 0.0, 1.0)
			var a := clampf(glow + star, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 0.92, 0.62, a))
	var sp := Sprite3D.new()
	sp.name = "LighthouseHalo"
	sp.texture = ImageTexture.create_from_image(img)
	sp.pixel_size = 0.55
	sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sp.no_depth_test = false
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sp.modulate = Color(1.4, 1.25, 0.85, 0.0) # vượt HDR threshold 1.1 để tận dụng glow có sẵn
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_texture = sp.texture
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	sp.material_override = m
	return sp


func _make_noise_tex(seed_v: int, freq: float) -> ImageTexture:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_v
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	var img: Image = n.get_seamless_image(128, 128, false, false, 0.2)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- Vật cản (collision) từ lưới độ cao 4 m

func _build_collision() -> void:
	var x0: float = -488.0
	var z0: float = -422.0
	var step: float = 6.5
	var nx: int = 150
	var nz: int = 130
	var vz: int = nz + 1
	var hs := PackedFloat32Array()
	hs.resize((nx + 1) * vz)
	for i in nx + 1:
		for j in vz:
			hs[i * vz + j] = _height(x0 + float(i) * step, z0 + float(j) * step)
	var faces := PackedVector3Array()
	for i in nx:
		var xa: float = x0 + float(i) * step
		for j in nz:
			var a: int = i * vz + j
			var b: int = (i + 1) * vz + j
			var c: int = i * vz + j + 1
			var d: int = (i + 1) * vz + j + 1
			var hmax: float = maxf(maxf(hs[a], hs[b]), maxf(hs[c], hs[d]))
			if hmax < -1.5:
				continue
			var za: float = z0 + float(j) * step
			var va := Vector3(xa, hs[a], za)
			var vb := Vector3(xa + step, hs[b], za)
			var vc := Vector3(xa, hs[c], za + step)
			var vd := Vector3(xa + step, hs[d], za + step)
			faces.append_array([va, vb, vc, vb, vd, vc])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var cs := CollisionShape3D.new()
	cs.name = "TerrainCollision"
	cs.shape = shape
	add_child(cs)


# ---------------------------------------------------------------- Occluder: nhà, hải đăng, cối xay gió

func _make_rise_mat(fade_end: float, fade_band: float, rise_height: float) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = LOD_RISE_SHADER
	sm.set_shader_parameter("fade_end", fade_end)
	sm.set_shader_parameter("fade_band", fade_band)
	sm.set_shader_parameter("rise_height", rise_height)
	return sm


func _apply_rise_material(mi: MeshInstance3D, mesh: Mesh, rise_mat: ShaderMaterial) -> void:
	if mesh == null or rise_mat == null:
		return
	for s in mesh.get_surface_count():
		if mi.get_surface_override_material(s) != null:
			continue
		var m: Material = mesh.surface_get_material(s)
		var mn: String = m.resource_name if m != null else ""
		if mn in ["IslandEmissive", "FX_Beam", "FX_Water", "FX_Pool", "FX_Mist"]:
			continue
		mi.set_surface_override_material(s, rise_mat)


## Đẩy heightmap bờ sang Ocean để tô nước nông/bọt ven bờ ngay cả khi đã tắt hoàn toàn IslandGrass.
func _push_shore() -> void:
	var ocean := get_node_or_null("../Ocean")
	if ocean == null or not ocean.has_method("set_shore_map") or _hdata.is_empty():
		return
	var n := 256
	var himg := Image.create_empty(n, n, false, Image.FORMAT_RF)
	var span := MAX_H - MIN_H
	for j in n:
		var z: float = MAP_RECT.position.y + (float(j) + 0.5) / float(n) * MAP_RECT.size.y
		for i in n:
			var x: float = MAP_RECT.position.x + (float(i) + 0.5) / float(n) * MAP_RECT.size.x
			var h: float = _height(x, z)
			himg.set_pixel(i, j, Color(clampf((h - MIN_H) / span, 0.0, 1.0), 0.0, 0.0, 1.0))
	_shore_tex = ImageTexture.create_from_image(himg)
	ocean.set_shore_map(_shore_tex, MAP_RECT, MIN_H, span)


func _add_box_occluder(pos: Vector3, size: Vector3, yaw: float, nm: String) -> void:
	var occ := OccluderInstance3D.new()
	occ.name = nm
	var box := BoxOccluder3D.new()
	box.size = size
	occ.occluder = box
	occ.position = pos
	occ.rotation.y = yaw
	add_child(occ)


func _add_box_collider(pos: Vector3, size: Vector3, yaw: float, nm: String) -> void:
	var cs := CollisionShape3D.new()
	cs.name = nm
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position = pos
	cs.rotation.y = yaw
	add_child(cs)


func _add_cyl_collider(pos: Vector3, radius: float, height: float, nm: String) -> void:
	var cs := CollisionShape3D.new()
	cs.name = nm
	var cyl := CylinderShape3D.new()
	cyl.radius = radius
	cyl.height = height
	cs.shape = cyl
	cs.position = pos
	add_child(cs)


func _build_occluders() -> void:
	for i in HOUSES.size():
		var hs: Array = HOUSES[i]
		var hx: float = float(hs[0]) * SCALE
		var hz: float = float(hs[1]) * SCALE
		var w: float = float(hs[2])
		var d: float = float(hs[3])
		var h: float = float(hs[4])
		var gy: float = _height(hx, hz)
		var hpos := Vector3(hx, gy + (0.5 + h * 0.5) * SCALE, hz)
		var hsize := Vector3((w + 0.3) * SCALE, h * SCALE, (d + 0.3) * SCALE)
		_add_box_occluder(hpos, hsize, float(hs[5]), "HouseOccluder%d" % i)
		# Simple BoxShape3D collider cho nhà (nhẹ cho Jolt Physics).
		_add_box_collider(hpos + Vector3(0.0, 0.3 * SCALE, 0.0), hsize + Vector3(0.0, 1.2 * SCALE, 0.0), float(hs[5]), "HouseCollider%d" % i)
	var lx: float = LIGHTHOUSE[0] * SCALE
	var lz: float = LIGHTHOUSE[1] * SCALE
	var lpos := Vector3(lx, _height(lx, lz) + (-0.5 + 7.9) * SCALE, lz)
	_add_box_occluder(lpos, Vector3(3.6 * SCALE, 12.2 * SCALE, 3.6 * SCALE), 0.0, "LighthouseOccluder")
	_add_cyl_collider(lpos, 2.35 * SCALE, 16.0 * SCALE, "LighthouseCollider")
	var wx: float = WINDMILL[0] * SCALE
	var wz: float = WINDMILL[1] * SCALE
	var wpos := Vector3(wx, _height(wx, wz) + (-0.5 + 5.1) * SCALE, wz)
	_add_box_occluder(wpos, Vector3(4.2 * SCALE, 10.6 * SCALE, 4.2 * SCALE), WINDMILL[2], "WindmillOccluder")
	_add_cyl_collider(wpos, 2.4 * SCALE, 13.0 * SCALE, "WindmillCollider")


# ---------------------------------------------------------------- Chuyển động nhẹ (cánh cối xay, đèn hải đăng, thuyền)

func _should_lighthouse_be_on() -> bool:
	if _sky_weather != null:
		var hr: float = float(_sky_weather.get("hour"))
		var w: String = str(_sky_weather.get("weather"))
		return hr >= 18.0 or hr < 6.0 or w == "Sương mù dày" or w == "Bão dông"
	if _sun != null:
		return _sun.global_transform.basis.z.y < 0.08
	return false


func _process(delta: float) -> void:
	if _blades != null:
		_blades.rotation.z -= delta * 0.65
	if _beam != null:
		var want_on := _should_lighthouse_be_on()
		_beam_on = move_toward(_beam_on, 1.0 if want_on else 0.0, delta * 0.6)
		var is_on := _beam_on > 0.005
		if _beam.visible != is_on:
			_beam.visible = is_on
		if _halo != null and _halo.visible != is_on:
			_halo.visible = is_on
		if is_on:
			_beam.rotate_y(delta * 0.82)
			if _beam_mat != null:
				_beam_mat.set_shader_parameter("beam_on", _beam_on)
			if _halo != null:
				var cam := get_viewport().get_camera_3d()
				if cam != null:
					var to_cam := (cam.global_position - _halo.global_position).normalized()
					var dir_a := _beam.global_transform.basis.x.normalized()
					var look := pow(maxf(absf(dir_a.dot(to_cam)), 0.0), 8.0)
					var s_flare := lerpf(0.75, 2.1, look) * _beam_on
					_halo.scale = Vector3.ONE * s_flare
					_halo.modulate.a = clampf((0.35 + 0.65 * look) * _beam_on, 0.0, 1.0)
	if not _boats.is_empty():
		_boat_t += delta
		for i in _boats.size():
			var b: Node3D = _boats[i]
			var ph: float = float(i) * 1.9
			b.position.y = _boat_y[i] + sin(_boat_t * 1.5 + ph) * 0.14 * SCALE
			b.rotation.z = sin(_boat_t * 1.2 + ph) * 0.04
			b.rotation.x = cos(_boat_t * 1.0 + ph) * 0.025
	# Đèn đảo: ban ngày mờ hơn, hoàng hôn/tối sáng hơn.
	_emissive_tick -= delta
	if _emissive_tick <= 0.0 and _emissive_mat != null:
		_emissive_tick = 0.5
		var sun_up: float = _sun.global_transform.basis.z.y if _sun != null else 0.5
		var df := clampf(1.0 - sun_up * 1.4, 0.0, 1.0)
		_emissive_mat.set_shader_parameter("day_factor", df)

