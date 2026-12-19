extends Node3D
## Chu kỳ ngày đêm (40 phút thực = 24 giờ) và 6 kiểu thời tiết.
## Phím N: tới khung giờ kế. Phím M: đổi thời tiết.
## Tối ưu: sky incremental + radiance 64, mưa dạng quad billboard 2 tam giác/hạt.

@export var day_minutes := 40.0
@export var hour := 8.0

# giờ, trời đỉnh, chân trời, màu nắng, cường độ
const KEYS := [
	[0.0, Color(.01,.02,.07), Color(.05,.08,.18), Color(.55,.65,1), .25],
	[5.0, Color(.18,.14,.38), Color(.95,.6,.45), Color(1,.65,.45), .5],
	[7.5, Color(.1,.28,.66), Color(.74,.86,.95), Color(1,.93,.8), 1.35],
	[15.5, Color(.1,.28,.66), Color(.74,.86,.95), Color(1,.93,.8), 1.35],
	[17.5, Color(.16,.3,.6), Color(1,.72,.38), Color(1,.7,.35), 1.2],
	[19.5, Color(.1,.08,.25), Color(.9,.3,.2), Color(1,.4,.25), .5],
	[21.0, Color(.01,.02,.07), Color(.05,.08,.18), Color(.55,.65,1), .25],
	[24.0, Color(.01,.02,.07), Color(.05,.08,.18), Color(.55,.65,1), .25]]
# mây, sương, gió m/s, sóng, nắng, mưa, nhiễu động, hệ số điểm
const WEATHER := {
	"Nắng quang": [.4, .00006, 2.0, .7, 1.0, false, 0.0, 1.0],
	"Gió chéo mạnh": [.55, .00008, 12.0, 1.2, .95, false, .4, 1.2],
	"Mưa rào nhiệt đới": [.85, .0005, 6.0, 1.1, .55, true, .3, 1.25],
	"Bão dông": [.98, .0009, 18.0, 2.0, .3, true, 1.0, 1.5],
	"Sương mù dày": [.8, .0045, 1.0, .5, .6, false, 0.0, 1.3],
	"Cực quang": [.15, .00005, 0.5, .45, 1.0, false, 0.0, 2.0]}
# Bảng trọng số: nắng 45%, gió 20%, sương 15%, cực quang 10% (đêm), mưa rào 7%, bão 3%.
const WEATHER_WEIGHT := {
	"Nắng quang": 45.0, "Gió chéo mạnh": 20.0, "Sương mù dày": 15.0,
	"Cực quang": 10.0, "Mưa rào nhiệt đới": 7.0, "Bão dông": 3.0}

var weather := "Nắng quang"
var base_multiplier := 1.0
var score_multiplier := 1.0
var combo := 0
var combo_timer := 0.0
var bonus_score := 0.0
var combo_label := ""
var _now: Array = [.4, .00006, 2.0, .7, 1.0, false, 0.0, 1.0]
var _timer := 240.0
var _tick := 0.0
var _flash := 0.0
var _rain: GPUParticles3D
var _label: Label
var _snd := {}
var _drift := 0.0
var _drift_tick := 0.0
var _sky_sent := {}
var _thunder_in := -1.0
var _plane: RigidBody3D
var _ocean: Node
var _grass: Node
var _cloud_quality := -1
const LERP_KEYS := [0, 1, 2, 3, 4, 6]
@onready var _sun: DirectionalLight3D = $"../Sun"
@onready var _env: Environment = $"../WorldEnvironment".environment

const COMBO_WINDOW := 4.0
const COMBO_MAX := 20
# Chất lượng mây (theo Sky3D): 0 phẳng, 1 = 3 bước, 2 = 5 bước, 3 = 8 bước; radiance 32–128.
# Radiance nhỏ hơn + ít bước hơn => bầu trời/TGX môi trường rẻ hơn nhiều trên GPU yếu.
const CLOUD_STEPS := [0, 3, 5, 8]
const CLOUD_RADIANCE := [Sky.RADIANCE_SIZE_32, Sky.RADIANCE_SIZE_32, Sky.RADIANCE_SIZE_64, Sky.RADIANCE_SIZE_128]
const SKY_TICK := 2.0        # giây: gom thay đổi bầu trời/ánh sáng thành từng đợt (mỗi lần đổi làm TGX radiance vẽ lại)
const DRIFT_TICK := 6.0


## Áp chất lượng mây từ menu: bước raymarch cumulus và kích thước radiance cubemap.
func apply_cloud_quality(q: int) -> void:
	q = clampi(q, 0, CLOUD_STEPS.size() - 1)
	if _env == null or _env.sky == null or q == _cloud_quality:
		return
	_cloud_quality = q
	_env.sky.radiance_size = CLOUD_RADIANCE[q]
	var sm := _env.sky.sky_material as ShaderMaterial
	if sm != null:
		sm.set_shader_parameter("cloud_steps", int(CLOUD_STEPS[q]))


## Chỉ đẩy tham số sky khi giá trị thực sự đổi: mọi lần set_shader_parameter trên sky đều làm TGX radiance vẽ lại.
func _sky_set(sky: ShaderMaterial, key: String, v: Variant) -> void:
	if sky == null:
		return
	var cur: Variant = _sky_sent.get(key)
	var changed: bool = cur == null
	if not changed:
		if v is Color:
			changed = not (cur as Color).is_equal_approx(v)
		elif v is float:
			changed = absf(float(cur) - float(v)) > 0.0005
		else:
			changed = cur != v
	if changed:
		_sky_sent[key] = v
		sky.set_shader_parameter(key, v)


func _ready() -> void:
	# File cùng tên .ogg do bạn thêm vào sẽ được ưu tiên hơn .wav tạm
	for n in ["rain", "wind", "thunder"]:
		var path: String = "res://res/assets/audio/weather/" + n
		var ap := AudioStreamPlayer.new()
		ap.stream = load(path + (".ogg" if ResourceLoader.exists(path + ".ogg") else ".wav"))
		ap.volume_db = -60.0
		add_child(ap)
		_snd[n] = ap
		if n != "thunder":
			ap.finished.connect(ap.play)
			ap.play()
	# Bầu trời: cập nhật dần vài frame một lần thay vì vẽ lại radiance mỗi frame.
	_env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	apply_cloud_quality(1)
	var sm := _env.sky.sky_material as ShaderMaterial
	var cumulus_tex := load("res://res/assets/shaders/sky_cumulus_noise.png") as Texture2D
	if sm != null and cumulus_tex != null:
		sm.set_shader_parameter("cumulus_noise", cumulus_tex)
	var clouds := NoiseTexture2D.new()
	clouds.width = 512
	clouds.height = 512
	clouds.seamless = true
	var noise := FastNoiseLite.new()
	noise.frequency = 0.012
	noise.fractal_octaves = 5
	clouds.noise = noise
	(_env.sky.sky_material as ShaderMaterial).set_shader_parameter("cloud_noise", clouds)
	_plane = get_node_or_null("../PlayerPlane") as RigidBody3D
	_ocean = get_node_or_null("../Ocean")
	_grass = get_node_or_null("../Grass")
	_build_rain()
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.visible = false
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.position.y = 92
	_label.add_theme_constant_override("outline_size", 5)
	layer.add_child(_label)


func _build_rain() -> void:
	_rain = GPUParticles3D.new()
	_rain.amount = 3000
	_rain.lifetime = 0.8
	_rain.local_coords = false
	_rain.emitting = false
	_rain.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# Hộp bao rộng để không bị frustum-cull khi xoay camera hoặc bay nhanh.
	_rain.visibility_aabb = AABB(Vector3(-80, -80, -80), Vector3(160, 120, 160))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(60, 2, 60)
	pm.direction = Vector3.DOWN
	pm.spread = 3.0
	pm.initial_velocity_min = 55.0
	pm.initial_velocity_max = 70.0
	_rain.process_material = pm
	# 1 quad = 2 tam giác (thay vì BoxMesh 12 tam giác) => giảm 6 lần đa giác.
	var drop := QuadMesh.new()
	drop.size = Vector2(0.055, 1.25)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = _make_rain_texture()
	m.albedo_color = Color(0.78, 0.86, 1.0, 0.55)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	drop.material = m
	_rain.draw_pass_1 = drop
	add_child(_rain)


func _make_rain_texture() -> ImageTexture:
	var w := 16
	var h := 64
	var tex := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var t := float(y) / float(h - 1)
		# Vệt mưa mờ dần về hai đầu, đậm ở giữa.
		var tail := sin(t * PI)
		for x in w:
			var dx := absf(float(x) - float(w - 1) * 0.5) / (float(w) * 0.5)
			var a := exp(-dx * dx * 7.0) * tail * tail
			tex.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf(a, 0.0, 1.0)))
	return ImageTexture.create_from_image(tex)


func set_weather(w: String) -> void:
	weather = w
	_timer = randf_range(180.0, 360.0)


## Chọn thời tiết theo bảng trọng số; bỏ Cực quang vào ban ngày.
func pick_weather() -> String:
	var total := 0.0
	for k in WEATHER_WEIGHT:
		if k == "Cực quang" and not _night():
			continue
		total += float(WEATHER_WEIGHT[k])
	var roll := randf() * total
	for k in WEATHER_WEIGHT:
		if k == "Cực quang" and not _night():
			continue
		roll -= float(WEATHER_WEIGHT[k])
		if roll <= 0.0:
			return k
	return "Nắng quang"


## Cộng điểm và nối chuỗi combo (Sky Rings, bay sát mặt biển...).
func award_action(kind: String, amount: float, add_combo: int = 1) -> void:
	if add_combo > 0:
		combo = mini(combo + add_combo, COMBO_MAX)
		combo_timer = COMBO_WINDOW
	combo_label = kind
	bonus_score += amount * score_multiplier
	_refresh_multiplier()


func _refresh_multiplier() -> void:
	score_multiplier = base_multiplier * (1.0 + float(combo) * 0.05)


func _unhandled_key_input(e: InputEvent) -> void:
	if not e.pressed or e.echo:
		return
	if e.keycode == KEY_N:
		for k in KEYS:
			if k[0] > hour + 0.1:
				hour = fmod(k[0], 24.0)
				return
		hour = 0.0
	elif e.keycode == KEY_M:
		var names := WEATHER.keys()
		set_weather(names[(names.find(weather) + 1) % names.size()])


func _night() -> bool:
	return hour >= 19.5 or hour < 5.0


func _physics_process(delta: float) -> void:
	var p: RigidBody3D = _plane
	if p == null or p.global_position.y < 12.0 or p.wrecked:
		return
	var t := Time.get_ticks_msec() * 0.001
	var gust := 1.0 + float(_now[6]) * sin(t * 2.3) * sin(t * 0.7)
	p.apply_central_force(Vector3(0.82, 0, 0.57) * float(_now[2]) * gust * p.mass * 0.08)
	p.apply_torque(Vector3(sin(t * 3.1), 0, sin(t * 4.3)) * float(_now[6]) * p.mass * 1.5)


func _process(delta: float) -> void:
	hour = fmod(hour + delta * 24.0 / (day_minutes * 60.0), 24.0)
	_timer -= delta
	if _timer <= 0.0:
		set_weather(pick_weather())
	if combo > 0:
		combo_timer -= delta
		if combo_timer <= 0.0:
			combo = 0
			combo_label = ""
	var target: Array = WEATHER[weather]
	var k_lerp: float = 1.0 - exp(-delta * 0.3)
	for i in LERP_KEYS:
		_now[i] = lerpf(_now[i], target[i], k_lerp)
	base_multiplier = target[7]
	_refresh_multiplier()
	var cam := get_viewport().get_camera_3d()
	if cam:
		if _plane != null:
			_rain.global_position = cam.global_position + Vector3.UP * 20.0 + _plane.linear_velocity * 0.35
		else:
			_rain.global_position = cam.global_position + Vector3.UP * 20.0
	var emitting: bool = bool(target[5])
	if _rain.emitting != emitting:
		_rain.emitting = emitting
	_flash = maxf(_flash - delta * 6.0, 0.0)
	if weather == "Bão dông" and randf() < delta * 0.15:
		_flash = 1.0
		_thunder_in = randf_range(0.5, 3.0)
	if _thunder_in > 0.0:
		_thunder_in -= delta
		if _thunder_in <= 0.0:
			_snd["thunder"].volume_db = -2.0
			_snd["thunder"].play()
	var wet: float = smoothstep(0.55, 0.85, float(_now[0])) if target[5] else 0.0
	_snd["rain"].volume_db = linear_to_db(maxf(wet * 0.8, 0.001))
	_snd["wind"].volume_db = linear_to_db(clampf(float(_now[2]) / 18.0, 0.001, 1.0) * 0.8)
	var a: Array = KEYS[0]
	var b: Array = KEYS[1]
	for i in KEYS.size() - 1:
		if hour >= KEYS[i][0] and hour < KEYS[i + 1][0]:
			a = KEYS[i]
			b = KEYS[i + 1]
	var k := inverse_lerp(a[0], b[0], hour)
	var overcast := smoothstep(0.55, 0.82, float(_now[0]))
	var dim := float(_now[4]) * (1.0 - 0.6 * overcast)
	var elev := 0.12 + absf(sin((hour - 6.0) / 12.0 * PI)) * 0.85
	_sun.rotation = Vector3(-elev, lerp_angle(_sun.rotation.y, 1.25 - (hour - 12.0) * 0.12, 0.05), 0)
	_sun.light_color = a[3].lerp(b[3], k).lerp(Color(.6, .65, .75), overcast)
	_sun.shadow_opacity = 1.0 - overcast * 0.85
	_sun.light_energy = lerpf(a[4], b[4], k) * maxf(dim, 0.45) + _flash * 4.0
	var horizon: Color = a[2].lerp(b[2], k)
	var fog := float(_now[1])
	_env.fog_density = fog
	_env.fog_light_color = horizon.lerp(Color(.45, .48, .55) * clampf(_sun.light_energy, .15, 1.0), 1.0 - dim)
	_drift_tick -= delta
	if _drift_tick <= 0.0:
		_drift_tick = DRIFT_TICK
		_drift += DRIFT_TICK * (0.0004 + float(_now[2]) * 0.0002)
	_tick -= delta
	if _tick <= 0.0:
		_tick = SKY_TICK
		var sky := _env.sky.sky_material as ShaderMaterial
		var top: Color = a[1].lerp(b[1], k)
		var gray := Color(.22, .25, .32) * clampf(lerpf(a[4], b[4], k), .2, 1.0)
		top = top.lerp(gray, 1.0 - dim)
		horizon = horizon.lerp(gray * 1.6, 1.0 - dim)
		var day := clampf(lerpf(a[4], b[4], k), .12, 1.0)
		for pair in [["top_color", top], ["mid_color", top.lerp(horizon, .5)], ["horizon_color", horizon], ["ground_color", horizon * .5], ["cloud_cover", _now[0]], ["cloud_lit", Color(1, .98, .95) * day * maxf(dim, 0.55)], ["cloud_shadow", Color(.52, .6, .72) * day * maxf(dim, 0.55)], ["sun_disc_energy", (1.2 if _night() else 6.0) * (1.0 - overcast)], ["aurora", (1.0 if weather == "Cực quang" else 0.35) * (1.0 - overcast) if _night() else 0.0], ["overcast", overcast], ["drift", _drift]]:
			_sky_set(sky, pair[0], pair[1])
		# Mây cumulus Sky3D: độ che phủ theo thời tiết (trời quang ~0.4, bão ~0.98).
		_sky_set(sky, "cumulus_coverage", clampf(float(_now[0]), 0.0, 1.0))
		if _ocean != null:
			_ocean.set_wave_scale(_now[3])
		if _grass != null:
			_grass.set_wind(float(_now[2]))
		var combo_txt := ("  •  chuỗi x%d %s" % [combo, combo_label]) if combo > 0 else ""
		_label.text = "%02d:%02d  •  %s  •  điểm x%.2f  •  %d điểm%s" % [int(hour), int(fmod(hour, 1.0) * 60), weather, score_multiplier, int(bonus_score), combo_txt]
