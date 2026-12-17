extends Node3D
## Chu kỳ ngày đêm (40 phút thực = 24 giờ) và 6 kiểu thời tiết.
## Phím N: tới khung giờ kế. Phím M: đổi thời tiết.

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

var weather := "Nắng quang"
var score_multiplier := 1.0
var _now: Array = [.4, .00006, 2.0, .7, 1.0, false, 0.0, 1.0]
var _timer := 240.0
var _tick := 0.0
var _flash := 0.0
var _rain: GPUParticles3D
var _label: Label
var _snd := {}
var _drift := 0.0
var _thunder_in := -1.0
@onready var _sun: DirectionalLight3D = $"../Sun"
@onready var _env: Environment = $"../WorldEnvironment".environment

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
	_env.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	_env.sky.radiance_size = Sky.RADIANCE_SIZE_256
	var clouds := NoiseTexture2D.new()
	clouds.width = 512
	clouds.height = 512
	clouds.seamless = true
	var noise := FastNoiseLite.new()
	noise.frequency = 0.012
	noise.fractal_octaves = 5
	clouds.noise = noise
	(_env.sky.sky_material as ShaderMaterial).set_shader_parameter("cloud_noise", clouds)
	_rain = GPUParticles3D.new()
	_rain.amount = 3000
	_rain.lifetime = 0.8
	_rain.local_coords = false
	_rain.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(60, 2, 60)
	pm.direction = Vector3.DOWN
	pm.spread = 3.0
	pm.initial_velocity_min = 55.0
	pm.initial_velocity_max = 70.0
	_rain.process_material = pm
	var drop := BoxMesh.new()
	drop.size = Vector3(.03, 1.4, .03)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(.75, .82, .95)
	drop.material = m
	_rain.draw_pass_1 = drop
	add_child(_rain)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.visible = false
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.position.y = 92
	_label.add_theme_constant_override("outline_size", 5)
	layer.add_child(_label)

func set_weather(w: String) -> void:
	weather = w
	_timer = randf_range(180.0, 360.0)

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
	var p: RigidBody3D = get_node_or_null("../PlayerPlane")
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
		var pool := WEATHER.keys()
		if not _night():
			pool.erase("Cực quang")
		set_weather(pool.pick_random())
	var target: Array = WEATHER[weather]
	for i in [0, 1, 2, 3, 4, 6]:
		_now[i] = lerpf(_now[i], target[i], 1.0 - exp(-delta * 0.3))
	score_multiplier = target[7]
	var cam := get_viewport().get_camera_3d()
	if cam:
		_rain.global_position = cam.global_position + Vector3.UP * 20.0 + (get_node("../PlayerPlane") as RigidBody3D).linear_velocity * 0.35
	_rain.emitting = target[5]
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
	var grass := get_node_or_null("../Grass")
	if grass:
		grass.set_wind(float(_now[2]))
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.3
		_drift += 0.3 * (0.0008 + float(_now[2]) * 0.0004)
		var sky := _env.sky.sky_material as ShaderMaterial
		var top: Color = a[1].lerp(b[1], k)
		var gray := Color(.22, .25, .32) * clampf(lerpf(a[4], b[4], k), .2, 1.0)
		top = top.lerp(gray, 1.0 - dim)
		horizon = horizon.lerp(gray * 1.6, 1.0 - dim)
		var day := clampf(lerpf(a[4], b[4], k), .12, 1.0)
		for pair in [["top_color", top], ["mid_color", top.lerp(horizon, .5)], ["horizon_color", horizon], ["ground_color", horizon * .5], ["cloud_cover", _now[0]], ["cloud_lit", Color(1, .98, .95) * day * maxf(dim, 0.55)], ["cloud_shadow", Color(.52, .6, .72) * day * maxf(dim, 0.55)], ["sun_disc_energy", (1.2 if _night() else 6.0) * (1.0 - overcast)], ["aurora", (1.0 if weather == "Cực quang" else 0.35) * (1.0 - overcast) if _night() else 0.0], ["overcast", overcast], ["drift", _drift]]:
			sky.set_shader_parameter(pair[0], pair[1])
		var ocean := get_node_or_null("../Ocean")
		if ocean:
			ocean.set_wave_scale(_now[3])
		_label.text = "%02d:%02d  •  %s  •  điểm x%.2f" % [int(hour), int(fmod(hour, 1.0) * 60), weather, score_multiplier]
