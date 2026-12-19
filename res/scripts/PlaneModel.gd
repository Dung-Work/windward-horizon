extends Node3D
## PlaneModel.gd - Dựng model Cessna 172P lúc chạy:
##  • Gộp ~60 surface của model gốc theo vật liệu  => còn ~25 draw call (thay vì 63)
##  • Bỏ các surface phụ trợ không nhìn thấy (hotspot, mesh "transparent") và cánh quạt gốc
##  • Cánh quạt (Propeller / Propeller_Fast) lấy từ file tách sẵn, đặt trên trục PropPivot để quay
##  • Gán shader toon (opaque + viền) hoặc toon_glass (kính, đĩa cánh quạt mờ) - giữ nguyên texture gốc
## Model gốc: trục dài = X (mũi -X), sải cánh = Z. Node này xoay -90° quanh Y để mũi hướng -Z.

const BODY_SCENE := preload("res://res/assets/models/cessna172p.glb")
const PARTS_SCENE := preload("res://res/assets/models/c172p_propeller_parts.glb")
const TOON := preload("res://res/assets/shaders/toon_cel.gdshader")
const OUTLINE := preload("res://res/assets/shaders/toon_outline.gdshader")
const GLASS := preload("res://res/assets/shaders/toon_glass.gdshader")

# Texture sơn: file GLB không nhúng texture nên ghép theo tên vật liệu (theo cessna172p.mtl)
const TEX_DIR := "res://res/assets/models/textures/"
const TEX_BY_MATERIAL := {
	"external_mat_tail": "tail.png",
	"external_mat_wing": "wing.png", "courtesy": "wing.png",
	"interiror_test": "interior.png", "seat-mounts": "interior.png", "seat-mounts.005": "interior.png",
	"mat_panels_rack_base": "panel.png", "metals_plastic": "panel_parts.png", "glareshield": "panel_parts.png",
	"FastProp": "prop.png",
}

# Surface bỏ đi: 18/34 = cánh quạt gốc (dùng bản tách), 35 = đĩa mờ gốc, 4/23/24 = vùng bấm / mesh ẩn
const SKIP_SURFACES := [4, 18, 23, 24, 34, 35]
const SHAFT := Vector3(-1.81, -0.05, 0.0)   # tâm trục cánh quạt trong toạ độ model gốc

var outline_enabled: bool = true:
	set(v):
		outline_enabled = v
		_refresh_outline()

var _body: MeshInstance3D
var _pivot: Node3D
var _blades: MeshInstance3D
var _blur: MeshInstance3D
var _blur_mat: ShaderMaterial
var _toon_mats: Array[ShaderMaterial] = []
var _outline_mats: Array[ShaderMaterial] = []
var _angle: float = 0.0


func _ready() -> void:
	_build_body()
	_build_propeller()
	_refresh_outline()


func _build_body() -> void:
	var src_mi: MeshInstance3D = _find_mesh(BODY_SCENE.instantiate())
	var src: Mesh = src_mi.mesh

	var groups: Dictionary = {}      # id vật liệu -> {mat, v, n, uv, idx}
	var order: Array = []
	for i in src.get_surface_count():
		if SKIP_SURFACES.has(i):
			continue
		var mat: Material = src.surface_get_material(i)
		var key: int = mat.get_instance_id() if mat != null else 0
		if not groups.has(key):
			groups[key] = {"mat": mat, "v": PackedVector3Array(), "n": PackedVector3Array(), "uv": PackedVector2Array(), "idx": PackedInt32Array()}
			order.append(key)
		var g: Dictionary = groups[key]
		var arr: Array = src.surface_get_arrays(i)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var gv: PackedVector3Array = g["v"]
		var gn: PackedVector3Array = g["n"]
		var guv: PackedVector2Array = g["uv"]
		var gi: PackedInt32Array = g["idx"]
		var base: int = gv.size()
		gv.append_array(verts)
		gn.append_array(arr[Mesh.ARRAY_NORMAL])
		var uv: Variant = arr[Mesh.ARRAY_TEX_UV]
		if uv != null:
			guv.append_array(uv)
		else:
			var z := PackedVector2Array()
			z.resize(verts.size())
			guv.append_array(z)
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var off: int = gi.size()
		gi.resize(off + idx.size())
		for k in idx.size():
			gi[off + k] = idx[k] + base
		g["v"] = gv
		g["n"] = gn
		g["uv"] = guv
		g["idx"] = gi

	# Mesh LOD của Godot: gom surface vào ImporterMesh rồi để engine tự sinh LOD theo ngưỡng pixel của project.
	var imp := ImporterMesh.new()
	var si := 0
	for key in order:
		var g: Dictionary = groups[key]
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = g["v"]
		arrays[Mesh.ARRAY_NORMAL] = g["n"]
		arrays[Mesh.ARRAY_TEX_UV] = g["uv"]
		arrays[Mesh.ARRAY_INDEX] = g["idx"]
		imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _make_material(g["mat"]), "surf_%d" % si)
		si += 1
	imp.generate_lods(60.0, 25.0, [])
	var mesh: ArrayMesh = imp.get_mesh()

	_body = MeshInstance3D.new()
	_body.name = "Body"
	_body.mesh = mesh
	_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(_body)
	src_mi.get_parent().get_parent().free()


func _build_propeller() -> void:
	var parts: Node = PARTS_SCENE.instantiate()
	_pivot = Node3D.new()
	_pivot.name = "PropPivot"
	_pivot.position = SHAFT
	add_child(_pivot)
	for mi in _all_meshes(parts):
		var nm: String = mi.name
		if nm == "Propeller":
			_blades = _clone_part(mi, false)
		elif nm == "Propeller_Fast":
			_blur = _clone_part(mi, true)
	parts.free()


func _clone_part(src: MeshInstance3D, blur: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = src.name
	mi.mesh = src.mesh
	mi.position = -SHAFT
	var src_mat: Material = src.mesh.surface_get_material(0)
	if blur:
		var m := ShaderMaterial.new()
		m.shader = GLASS
		m.set_shader_parameter("albedo_tex", load(TEX_DIR + "prop.png"))
		m.set_shader_parameter("albedo_color", Color(0.9, 0.9, 0.9, 1.0))
		m.set_shader_parameter("glass_amount", 0.0)
		m.set_shader_parameter("alpha_mul", 0.0)
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_blur_mat = m
		mi.visible = false
	else:
		var bm := src_mat as BaseMaterial3D
		var tex_b: Texture2D = bm.albedo_texture if bm != null and bm.albedo_texture != null else load(TEX_DIR + "fuselage.png")
		var mb := ShaderMaterial.new()
		mb.shader = TOON
		mb.set_shader_parameter("albedo_tex", tex_b)
		mb.set_shader_parameter("spec_strength", 0.2)
		mi.material_override = mb
	_pivot.add_child(mi)
	return mi


func _texture_for(mat_name: String) -> Texture2D:
	var file: String = TEX_BY_MATERIAL.get(mat_name, "fuselage.png")
	return load(TEX_DIR + file) as Texture2D


func _make_material(src: Material, with_outline: bool = true) -> Material:
	var bm := src as BaseMaterial3D
	var tex: Texture2D = bm.albedo_texture if bm != null else null
	var is_glass_mat: bool = src.resource_name.to_lower().contains("glass")
	if tex == null and not is_glass_mat and src.resource_name != "beacon_light":
		tex = _texture_for(src.resource_name)
	var col: Color = bm.albedo_color if bm != null else Color.WHITE
	var transparent: bool = bm != null and bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	var sm := ShaderMaterial.new()
	if transparent:
		sm.shader = GLASS
		sm.set_shader_parameter("albedo_tex", tex)
		var is_glass: bool = src.resource_name.to_lower().contains("glass")
		sm.set_shader_parameter("albedo_color", Color(0.55, 0.78, 0.92, 1.0) if is_glass else col)
		sm.set_shader_parameter("glass_amount", 1.0 if is_glass else 0.0)
		return sm
	sm.shader = TOON
	if tex != null:
		sm.set_shader_parameter("albedo_tex", tex)
	sm.set_shader_parameter("albedo_color", col)
	_toon_mats.append(sm)
	if with_outline:
		var om := ShaderMaterial.new()
		om.shader = OUTLINE
		if tex != null:
			om.set_shader_parameter("albedo_tex", tex)
		om.set_shader_parameter("albedo_color", col)
		_outline_mats.append(om)
		sm.next_pass = om
	return sm


func _refresh_outline() -> void:
	for i in _toon_mats.size():
		var m: ShaderMaterial = _toon_mats[i]
		if m.next_pass == null and outline_enabled and i < _outline_mats.size():
			m.next_pass = _outline_mats[i]
		elif not outline_enabled:
			m.next_pass = null


## Gọi mỗi frame: rpm -> góc quay + chuyển giữa cánh rõ nét và đĩa mờ
func update_prop(rpm: float, delta: float) -> void:
	if _pivot == null:
		return
	var rpm_n: float = clampf(rpm / 2700.0, 0.0, 1.2)
	_angle = fposmod(_angle + rpm_n * 38.0 * delta, TAU)   # tốc độ nhìn thấy được, tránh hiệu ứng "bánh xe quay ngược"
	_pivot.rotation.x = _angle
	var blur_a: float = smoothstep(380.0, 1150.0, rpm)
	if _blur != null:
		_blur.visible = blur_a > 0.01
		_blur_mat.set_shader_parameter("alpha_mul", blur_a * 0.62)
	if _blades != null:
		_blades.visible = blur_a < 0.9


func _find_mesh(n: Node) -> MeshInstance3D:
	for m in _all_meshes(n):
		return m
	return null


func _all_meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_all_meshes(c))
	return out
