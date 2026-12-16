extends SceneTree
# Chụp ảnh thử: godot --path . -s res://tools/shot.gd -- out.png frames preset
var _frames := 0
var _out := "/tmp/shot.png"
var _wait := 60
var _preset := "chase"
var _scene: Node
var _cam: Camera3D
var _plane: RigidBody3D

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: _out = args[0]
	if args.size() > 1: _wait = int(args[1])
	if args.size() > 2: _preset = args[2]
	var t0 := Time.get_ticks_msec()
	_scene = (load("res://res/scenes/world/MainWorld.tscn") as PackedScene).instantiate()
	root.add_child(_scene)
	print("scene ready in ms: ", Time.get_ticks_msec() - t0)
	_cam = _scene.get_node("ChaseCamera")
	_plane = _scene.get_node("PlayerPlane")

func _place(pos: Vector3, look: Vector3, fov := 70.0) -> void:
	_plane.set_process(false)
	_plane.freeze = true
	_cam.global_position = pos
	_cam.look_at(look, Vector3.UP)
	_cam.fov = fov

func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 5 and _preset != "chase":
		match _preset:
			"sea": _place(Vector3(0, 6, 700), Vector3(300, 0, 200), 75)
			"seahigh": _place(Vector3(-200, 90, 1100), Vector3(0, 0, 300), 70)
			"island": _place(Vector3(-350, 160, 620), Vector3(40, 10, -100), 70)
			"beach": _place(Vector3(350, 14, 560), Vector3(120, 0, 420), 70)
			"runway": _place(Vector3(0, 14, 330), Vector3(0, 8, -200), 70)
			"mountain": _place(Vector3(420, 70, 80), Vector3(235, 40, -190), 70)
			"horizon": _place(Vector3(0, 40, 900), Vector3(0, 10, 3000), 80)
			"plane": _place(Vector3(10.5, 5.6, 232.0), Vector3(0, 5.2, 240), 45)
			"planefront": _place(Vector3(-8.0, 5.0, 228.0), Vector3(0, 5.0, 240), 50)
			"air":
				_plane.global_position = Vector3(0, 140, 100)
				_plane.linear_velocity = Vector3(0, 0, -48)
				_plane.throttle = 0.7
			"menu":
				_scene.get_node("PauseMenu").open_menu()
			"wreck":
				_plane.global_position = Vector3(0, -1.5, 1000)
				_plane.wrecked = true
				_plane.wreck_reason = "water"
				_plane.engine_running = false
				_plane.wreck_time = 3.0
	if _preset == "wreck" and _frames > 5:
		_plane.wreck_time = maxf(_plane.wreck_time, 3.0)
	if _frames == _wait:
		var img := root.get_texture().get_image()
		img.save_png(_out)
		print("saved ", _out)
		quit()
	return false
