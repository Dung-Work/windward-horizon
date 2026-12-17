extends StaticBody3D
## Quần đảo Zephyr 20x20 km: địa hình 4 khu vực, 128 vật thể blockout, 20 điểm sự kiện.
## Mỗi dòng ITEMS: tên,hình,số lượng,rộng,cao,sâu,màu,x,z,rải_x,rải_z,độ_cao,va_chạm
## Hình: B hộp, C trụ, N nón, S cầu, A vòm, T vòng. x,z tính từ tâm khu; độ_cao -1 = bám đất.
## Muốn thay bằng model thật: thêm vào MODELS {"tên": "res://.../x.glb"}.

const CENTERS := [Vector2(0,0), Vector2(7500,0), Vector2(0,7500), Vector2(-6500,-6500)]
const REGION_NAMES := ["Horizon Zephyr Hub", "Hẻm Núi Răng Cưa", "Vịnh Vòm Đá", "Đỉnh Mây"]
const MODELS := {}
const PAL := {"g":Color(.45,.47,.5),"w":Color(.93,.92,.86),"r":Color(.8,.22,.16),"o":Color(.95,.52,.15),"y":Color(.95,.78,.2),"t":Color(.1,.65,.62),"b":Color(.15,.4,.8),"d":Color(.45,.28,.15),"s":Color(.72,.36,.2),"m":Color(.75,.55,.25),"l":Color(.2,.48,.18),"k":Color(.09,.09,.1)}
var ITEMS := [
"""01 Đường băng chính,B,1,36,.12,1800,g,0,-80,0,0,4.02,0
02 Đường STOL đất,B,1,24,.12,320,s,-260,-500,0,0,4.05,0
03 Tháp không lưu,C,1,14,75,14,d,110,150,0,0,-1,1
04 Radar tháp,T,1,16,16,3,m,110,150,0,0,82,0
05 Cổng Festival,A,1,90,42,6,o,0,-420,0,0,-1,1
06 Nhà chứa máy bay,A,8,34,16,40,w,120,420,0,520,-1,1
07 Sàn nâng thủy lực,B,8,8,2,12,y,120,420,0,520,-1,0
08 Ống gió,N,22,1.2,6,1.2,r,0,-80,70,1700,-1,0
09 Xe bồn,C,12,3,3,7,y,85,250,30,400,-1,1
10 Xe kéo máy bay,B,10,3,2,5,o,80,420,20,500,-1,0
11 Tháp pháo khói,C,16,1,4,1,t,-190,0,0,600,-1,0
12 Lều lễ hội,N,80,9,6,9,o,-420,350,300,400,-1,0
13 Dây cờ đuôi nheo,B,40,20,.4,.4,r,-420,350,300,400,11,0
14 Sân khấu DJ,B,3,30,10,12,b,-500,0,80,0,-1,1
15 Khán đài,B,5,60,8,10,d,-120,-100,0,500,-1,1
16 Food truck,B,10,4,3.5,8,y,-320,200,120,200,-1,1
17 Ô picnic,N,60,4,3,4,w,-700,500,200,300,-1,0
18 Rào neon,B,60,1,1.2,8,t,-55,-80,0,1500,-1,0
19 Biển chỉ dẫn,B,4,4,7,.5,d,-90,300,40,100,-1,0
20 Xe cổ,B,40,2.5,2,4.5,r,450,500,200,200,-1,0
21 Khinh khí cầu,S,6,40,55,40,o,0,0,1800,1500,200,1
22 Blimp,S,2,90,30,30,w,0,0,2400,1800,320,1
23 Cáp neo,C,6,.6,200,.6,k,0,0,1800,1500,4,1
24 Cối xay gió,A,4,30,45,4,w,1100,-300,300,700,-1,1
25 Cầu cảng gỗ,B,1,12,2,260,d,-1850,300,0,0,1,1
26 Bụi cỏ cao,N,400,2,1.6,2,l,200,-300,700,1500,-1,0
27 Hải đăng tây,C,1,12,48,12,r,-1800,-500,0,0,-1,1
28 Đàn hải âu,S,30,1,.5,2,w,-1850,300,30,200,6,0
29 Phao đường nước,C,30,3,3,3,r,-200,1750,1500,100,-1,0
30 Rào lốp và chóp,C,60,1.4,1.2,1.4,k,45,200,8,900,-1,0
31 Bể nhiên liệu,C,6,22,26,22,w,600,-700,150,200,-1,1
32 Nhà kho bí mật,B,1,18,9,24,d,1650,-200,0,0,-1,1""",
"""01 Vách sa thạch,B,60,120,90,120,s,0,0,7000,3000,-1,1
02 Gờ đá nhô,B,30,70,14,150,s,0,0,7000,200,230,1
03 Đường hầm đá,A,4,50,35,220,s,0,0,5000,0,0,1
04 Trụ đá nhọn,N,44,40,170,40,s,0,0,7000,220,-20,1
05 Thác nước,B,7,30,320,3,w,0,-190,6500,0,0,0
06 Sương chân thác,S,7,60,25,60,w,0,-170,6500,0,5,0
07 Sông xanh ngọc,B,70,110,.3,50,t,0,0,7600,30,0,0
08 Cầu treo,B,16,5,1,320,d,0,0,6800,0,150,1
09 Máng nước gỗ,B,12,60,2,3,d,0,170,6000,20,90,0
10 Guồng nước,T,5,16,16,3,d,0,-180,6000,0,10,1
11 Làng nhà sàn,B,30,10,8,10,d,0,190,5000,30,140,1
12 Thang và ròng rọc,B,20,1.5,40,1,d,0,175,5000,20,100,0
13 Đèn lồng,S,150,2,2.5,2,y,0,170,6800,30,60,0
14 Cần cẩu gỗ,B,3,70,3,3,d,0,-150,4000,0,200,1
15 Vải phơi,B,30,14,8,.3,r,0,165,5000,20,160,0
16 Sân đáp STOL vực,B,1,200,3,28,d,500,150,0,0,180,1
17 Đường ray goòng,B,30,30,1,4,k,-900,-180,800,0,110,0
18 Cổng mỏ,A,8,30,22,6,d,0,200,6000,0,2,1
19 Cờ góc nghiêng,N,40,3,8,1,o,0,160,7000,20,120,0
20 Thông lùn,N,300,6,10,6,l,0,0,7000,3200,-1,0
21 Rèm dây leo,B,60,2,50,.5,l,0,0,6000,200,180,0
22 Rêu dương xỉ,S,80,7,3,7,l,0,-180,6500,20,3,0
23 Bụi cây khô,S,120,5,3,5,m,-2000,0,3000,3000,-1,0
24 Chim én,S,40,1.5,.4,.8,k,0,0,6000,100,130,0
25 Đá vụn,S,80,3,3,3,g,0,150,7000,50,2,0
26 Phao slalom,S,24,6,6,6,y,-1500,0,3200,90,25,0
27 Biển cảnh báo,B,3,8,4,1,y,-3900,0,60,120,30,0
28 Thuyền đáy hẻm,B,6,4,1.5,11,d,0,60,6000,10,0,0
29 Cầu quan sát mini,S,3,14,18,14,o,0,0,5000,50,220,1
30 Tháp canh,C,1,12,35,12,d,-3600,350,0,0,-1,1
31 Tượng thần gió,S,1,70,100,30,m,800,210,0,0,130,0
32 Hang sau thác,A,1,40,25,30,g,400,-220,0,0,0,1""",
"""01 Vòm đá biển,A,18,70,60,14,s,0,0,5000,4000,-8,1
02 Cầu cạn cổ,A,24,110,40,14,w,0,500,2900,0,-4,1
03 Gạch đổ,B,20,10,6,8,w,0,540,2900,40,0,1
04 Đèn lửa cổ,S,48,3,4,3,t,0,500,2900,8,38,0
05 Trụ cổng cảng,C,2,18,60,18,g,0,-2500,240,0,-5,1
06 Hải đăng đá,C,1,16,55,16,t,0,2800,0,0,-1,1
07 San hô,S,120,9,4,9,r,-600,-600,3000,2000,-6,0
08 Tàu đắm,B,3,9,8,35,d,800,-900,800,500,-5,1
09 Mỏ neo,T,12,5,5,1,k,0,500,2500,200,-4,0
10 Làng chài nổi,B,24,9,6,9,d,-1500,1200,200,200,0,1
11 Cột phơi lưới,C,30,.6,14,.6,d,-1500,1200,260,260,0,0
12 Thuyền buồm,N,15,8,14,2,w,0,0,5500,4500,0,0
13 Phao chuông,C,30,3,4,3,r,0,-1200,3000,200,0,0
14 Cồn cát,C,20,120,5,60,y,0,0,6000,5000,-4,1
15 Dừa,N,200,9,12,9,l,1500,1200,1200,900,-1,0
16 Lều trại lửa,N,10,6,5,6,o,1500,1200,900,700,-1,0
17 Cầu tàu mục,B,6,4,1,45,d,1500,1200,1100,900,1,1
18 Hải âu,S,60,1,.5,2,w,0,500,2900,30,45,0
19 Đàn cá đuối,S,60,6,.5,4,k,0,0,2000,2000,-5,0
20 Sinh vật phát quang,S,200,1.5,.4,1.5,t,-600,-600,3000,2000,-1.2,0
21 Cột đá phù điêu,C,12,8,35,8,g,600,-300,1500,1200,-6,1
22 Đền chìm,S,1,90,50,90,w,0,0,0,0,-6,1
23 Cổng laser biển,A,1,30,8,1,t,0,560,0,0,-1.5,0
24 Phao đáp thủy phi cơ,S,12,4,4,4,y,-800,-1800,900,300,0,0
25 Dây đèn nhà nổi,S,60,1,1,1,y,-1500,1200,200,200,9,0
26 Vỏ sò gỗ dạt,S,80,2,1,2,w,1500,1200,1200,900,-1,0
27 Bàn ghế dù,N,30,4,3,4,o,1500,1200,800,600,-1,0
28 Cầu quan sát biển,S,3,22,28,22,y,0,500,2000,0,150,1
29 Cối xay bơm nước,A,3,10,18,3,d,-1250,1200,0,400,0,1
30 Bãi cát chữ S,B,1,30,6,260,y,1000,-1600,0,0,-2,1
31 Tượng cá voi,S,1,90,45,40,g,-1000,-2600,0,0,0,1
32 Nhà thủy phi cơ cổ,A,1,60,30,70,d,-2600,0,0,0,-6,1""",
"""01 Tháp Đỉnh Mây,C,1,50,260,50,w,0,0,0,0,-1,1
02 Thiên cầu,T,3,60,60,4,m,0,0,0,0,1190,0
03 Đảo bay,S,8,140,60,140,l,0,0,2400,2400,850,1
04 Sân tế lễ,C,3,90,3,90,w,0,0,700,700,-1,1
05 Cột hành lang,C,120,7,32,7,w,0,0,900,900,-1,1
06 Cột gãy vắt ngang,B,12,60,7,7,w,0,0,900,900,930,1
07 Cổng Torii,A,10,44,35,6,w,0,900,0,1300,-1,1
08 Tượng chim gió,N,6,30,40,12,g,0,0,800,800,-1,1
09 Lan can bậc xoắn,B,80,12,2,3,g,0,0,1300,1300,-1,0
10 Bánh răng đồng,T,4,24,24,5,m,0,0,700,700,-1,1
11 Cánh quạt đá,A,4,20,30,3,g,0,0,1000,1000,-1,1
12 Chuông gió,C,8,6,16,6,m,0,0,500,500,960,1
13 Cột lốc nâng,C,8,70,600,70,t,0,0,1900,1900,500,0
14 Biển mây,S,140,450,70,450,w,0,0,2900,2900,480,0
15 Thác sương,C,8,8,200,8,w,0,0,2400,2400,650,0
16 Bãi tuyết,S,60,40,4,40,w,0,0,600,600,-1,0
17 Cây lá vàng đỏ,S,100,10,12,10,o,0,0,1400,1400,-1,0
18 Hoa gió,S,150,1.5,1.5,1.5,t,0,0,900,900,-1,0
19 Hồ gương băng,C,1,260,.5,260,b,450,-450,0,0,915,1
20 Trại thời tiết,N,5,14,10,14,o,-900,600,120,120,-1,0
21 Cột đo gió,C,8,1,25,1,g,0,0,900,900,-1,0
22 Đèn pha trời,C,3,4,900,4,w,0,0,600,600,900,0
23 Bàn bản đồ sao,C,1,14,2,14,g,400,400,0,0,-1,1
24 Xích neo đảo,B,8,3,3,600,k,0,0,1600,1600,820,1
25 Cổng cực quang,T,2,60,60,4,t,900,0,400,400,950,0
26 Sếu mây,S,30,3,.6,6,w,0,0,2200,2200,900,0
27 Cầu trạm thời tiết,S,2,30,38,30,y,0,0,600,600,1150,1
28 Đường STOL đá,B,1,22,3,180,g,0,-1000,0,0,700,1
29 Bia đá phát sáng,B,60,3,5,1,t,0,0,1800,1800,-1,0
30 Đuốc gió,S,4,6,9,6,t,0,0,60,60,1165,0
31 Tàu bay cổ,B,1,14,8,45,d,0,-1900,0,0,860,1
32 Hầm kho báu,A,1,16,12,18,g,250,-200,0,0,-1,1"""]

# khu, loại, tên, x, z, độ cao
const EVENTS := [
	[0,"speed","Speed Trap đường băng",0,-200,45],[0,"slalom","Drift/Slalom cối xay",1100,-300,70],[0,"race","Zephyr Circuit",0,-420,30],[0,"stol","STOL đất nện",-260,-500,10],[0,"relic","Barn Find: nhà kho",1650,-200,12],
	[1,"speed","Speed Trap cửa hầm",1400,0,20],[1,"slalom","Slalom rừng trụ đá",-1500,0,40],[1,"race","Gorge Knife-Edge Run",-3700,0,80],[1,"stol","STOL sân vực",500,150,190],[1,"relic","Hang sau thác",400,-220,12],
	[2,"speed","Speed Trap sát biển",0,560,5],[2,"slalom","Slalom san hô",-600,-600,20],[2,"race","Archway Skimmer Cup",0,0,70],[2,"stol","STOL cồn cát",1000,-1600,7],[2,"relic","Nhà thủy phi cơ cổ",-2600,0,8],
	[3,"speed","Dive Speed Trap",0,1800,700],[3,"slalom","Slalom đảo bay",1200,0,880],[3,"race","Cloudspire Descent",0,0,1230],[3,"stol","STOL đá cổ",0,-1000,710],[3,"relic","Hầm kho báu",250,-200,0]]

var _noise := FastNoiseLite.new()
var _toast: Label
var _toast_t := 0.0
var _stol: Array[Area3D] = []
var _plane: RigidBody3D

func _ready() -> void:
	_noise.seed = 11
	_noise.frequency = 0.0035
	_build_terrain()
	for r in 4:
		for line in (ITEMS[r] as String).split("\n"):
			_build_item(r, line.split(","))
	_build_events()

func _height(x: float, z: float) -> float:
	var h := -30.0
	var p := Vector2(x, z)
	var n := _noise.get_noise_2d(x, z)
	# Hub
	var d := ((p - CENTERS[0]) / Vector2(2000, 1600)).length()
	if d < 1.2:
		var land := lerpf(4.0, -30.0, smoothstep(0.85, 1.15, d + n * 0.08))
		var hill := smoothstep(550.0, 950.0, absf(x)) * (1.0 - smoothstep(0.55, 0.85, d))
		h = land + hill * maxf(n + 0.35, 0.0) * 190.0
	# Hẻm núi: sông uốn lượn, khe thắt còn ~20 m ở lõi
	var q: Vector2 = p - CENTERS[1]
	if absf(q.x) < 4000.0 and absf(q.y) < 1750.0:
		var off := absf(q.y - sin(q.x / 650.0) * 120.0)
		var half := lerpf(12.0, 80.0, smoothstep(300.0, 2500.0, absf(q.x)))
		var wall := smoothstep(half, half + 110.0, off) * (1.0 - smoothstep(1100.0, 1750.0, off))
		wall *= 1.0 - smoothstep(3600.0, 4000.0, absf(q.x))
		h = maxf(h, lerpf(-20.0, 360.0 + n * 120.0, wall))
	# Đảo nhỏ ở vịnh
	q = p - CENTERS[2]
	if q.length() < 3600.0:
		h = maxf(h, -10.0 + maxf(_noise.get_noise_2d(x * 0.45, z * 0.45) - 0.22, 0.0) * 90.0)
	# Núi Đỉnh Mây: đỉnh phẳng ~900 m, có bậc thang
	d = p.distance_to(CENTERS[3])
	if d < 2900.0:
		var m := 900.0 * (1.0 - smoothstep(900.0, 2800.0, d)) - 30.0
		h = maxf(h, m + n * 60.0 * smoothstep(900.0, 1400.0, d))
	return h

func _build_terrain() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://res/assets/shaders/terrain.gdshader")
	for k in ["noise_a", "noise_b"]:
		var t := NoiseTexture2D.new()
		t.seamless = true
		t.noise = FastNoiseLite.new()
		mat.set_shader_parameter(k, t)
	var sizes := [Vector2(4800, 3900), Vector2(8000, 3600), Vector2(7200, 7200), Vector2(5800, 5800)]
	var cells := [30.0, 16.0, 40.0, 40.0]
	for r in 4:
		# chia mảnh 8x8 để engine cắt bỏ phần ngoài khung hình
		var tile: Vector2 = sizes[r] / 8.0
		for tx in 8:
			for tz in 8:
				_tile(CENTERS[r] - sizes[r] / 2.0 + tile * Vector2(tx, tz), tile, cells[r], mat)

func _tile(o: Vector2, s: Vector2, cell: float, mat: Material) -> void:
	var nx := ceili(s.x / cell)
	var nz := ceili(s.y / cell)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := -99.0
	for j in nz + 1:
		for i in nx + 1:
			var x := o.x + s.x * i / nx
			var z := o.y + s.y * j / nz
			var y := _height(x, z)
			top = maxf(top, y)
			st.add_vertex(Vector3(x, y, z))
	if top < -8.0:
		return
	for j in nz:
		for i in nx:
			var a := j * (nx + 1) + i
			var c := a + nx + 1
			for v in [a, a + 1, c, a + 1, c + 1, c]:
				st.add_index(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = mi.mesh.create_trimesh_shape()
	add_child(cs)

func _part(mesh: Mesh, offset := Vector3.ZERO, size := Vector3.ONE) -> Array:
	return [mesh, Transform3D(Basis.from_scale(size), offset)]

func _build_item(r: int, f: PackedStringArray) -> void:
	var count := int(f[2])
	var size := Vector3(float(f[3]), float(f[4]), float(f[5]))
	var box := BoxMesh.new()
	var parts: Array = []
	match f[1]:
		"B": parts = [_part(box, Vector3(0, size.y / 2, 0), size)]
		"C", "N":
			var c := CylinderMesh.new()
			c.top_radius = 0.0 if f[1] == "N" else 0.5
			c.bottom_radius = 0.5
			c.height = 1.0
			c.radial_segments = 10
			parts = [_part(c, Vector3(0, size.y / 2, 0), size)]
		"S":
			var s := SphereMesh.new()
			s.radial_segments = 10
			s.rings = 5
			parts = [_part(s, Vector3(0, size.y / 2, 0), Vector3(size.x, size.y, size.z))]
		"A":
			var leg := Vector3(size.x * 0.12, size.y, size.z)
			for side in [-1.0, 1.0]:
				parts.append(_part(box, Vector3(side * size.x * 0.5, size.y / 2, 0), leg))
			parts.append(_part(box, Vector3(0, size.y, 0), Vector3(size.x * 1.12, size.y * 0.15, size.z)))
		"T":
			var t := TorusMesh.new()
			t.inner_radius = 0.42
			t.outer_radius = 0.5
			parts = [[t, Transform3D(Basis(Vector3.RIGHT, PI / 2) * Basis.from_scale(Vector3(size.x, size.z * 4, size.y)), Vector3(0, size.y / 2, 0))]]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = PAL[f[6]]
	mat.roughness = 0.9
	if f[6] in ["t", "y"]:
		mat.emission_enabled = true
		mat.emission = PAL[f[6]]
		mat.emission_energy_multiplier = 0.4
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(f[0]) + r
	var places: Array[Transform3D] = []
	for i in count:
		var spread := Vector2(float(f[9]), float(f[10]))
		var off := Vector2.ZERO
		if count > 1:
			# rải đều theo trục dài, ngẫu nhiên trục còn lại
			var u := float(i) / (count - 1) - 0.5
			var v := rng.randf() - 0.5
			off = Vector2(u, v) * spread if spread.x >= spread.y else Vector2(v, u) * spread
		var p: Vector2 = CENTERS[r] + Vector2(float(f[7]), float(f[8])) + off
		var y := float(f[11])
		if y == -1.0:
			y = _height(p.x, p.y)
			if y < 0.0:
				y = 0.0
		places.append(Transform3D(Basis(), Vector3(p.x, y, p.y)))
	var item_name: String = f[0]
	if MODELS.has(item_name):
		for xf in places:
			var model: Node3D = load(MODELS[item_name]).instantiate()
			model.transform = xf
			add_child(model)
		return
	for part in parts:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part[0]
		mm.instance_count = count
		for i in count:
			mm.set_instance_transform(i, places[i] * part[1])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "R%d_%s" % [r + 1, item_name.validate_node_name()]
		mmi.multimesh = mm
		mmi.material_override = mat
		add_child(mmi)
		if f[12] == "1":
			var pb: Transform3D = part[1]
			var shape := BoxShape3D.new()
			shape.size = pb.basis.get_scale().abs()
			for xf in places:
				var cs := CollisionShape3D.new()
				cs.shape = shape
				cs.position = xf.origin + pb.origin
				add_child(cs)

func _build_events() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_toast = Label.new()
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.position.y = 130
	_toast.add_theme_font_size_override("font_size", 26)
	_toast.add_theme_constant_override("outline_size", 6)
	layer.add_child(_toast)
	for e in EVENTS:
		var c: Vector2 = CENTERS[e[0]] + Vector2(e[3], e[4])
		var area := Area3D.new()
		area.position = Vector3(c.x, e[5], c.y)
		var cs := CollisionShape3D.new()
		var shape := SphereShape3D.new()
		shape.radius = 30.0
		cs.shape = shape
		area.add_child(cs)
		var tag := Label3D.new()
		tag.text = "◆ " + e[2]
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.fixed_size = true
		tag.pixel_size = 0.0006
		tag.position.y = 25
		tag.visibility_range_end = 2500
		area.add_child(tag)
		add_child(area)
		area.body_entered.connect(_on_enter.bind(e))
		if e[1] == "stol":
			area.set_meta("title", e[2])
			_stol.append(area)

func toast(text: String) -> void:
	_toast.text = text
	_toast_t = 4.0

func _on_enter(body: Node, e: Array) -> void:
	if not body is RigidBody3D:
		return
	var msg: String = e[2]
	if e[1] == "speed":
		msg += ": %d km/h" % roundi(body.linear_velocity.length() * 3.6)
	elif e[1] == "relic":
		msg = "Đã tìm thấy " + msg
	toast(msg)

func _process(delta: float) -> void:
	_toast_t -= delta
	_toast.visible = _toast_t > 0.0
	if _plane == null:
		_plane = get_node_or_null("../PlayerPlane")
		return
	for a in _stol:
		if a.has_meta("title") and a.overlaps_body(_plane) and _plane.linear_velocity.length() < 2.0:
			toast("Hạ cánh thành công: " + str(a.get_meta("title")))

func _unhandled_key_input(event: InputEvent) -> void:
	# Phím 5-8: bay thử nhanh tới từng khu (đứng trên cao, đã có vận tốc)
	var i: int = event.keycode - KEY_5
	if event.pressed and not event.echo and i >= 0 and i < 4 and _plane != null:
		var alt: float = [180.0, 520.0, 220.0, 1300.0][i]
		var c: Vector2 = CENTERS[i]
		_plane.global_transform = Transform3D(Basis(Vector3.UP, PI / 2 if i == 1 else 0.0), Vector3(c.x + (4300.0 if i == 1 else 0.0), alt, c.y + (0.0 if i == 1 else 2200.0)))
		_plane.linear_velocity = -_plane.global_transform.basis.z * 60.0
		toast(REGION_NAMES[i])
