extends SceneTree
# Mô phỏng bay tự động để kiểm tra vật lý (headless).
var _scene: Node
var _plane: RigidBody3D
var _t := 0.0
var _log_t := 0.0
var _phase := "takeoff"
var _phase_t := 0.0

func _initialize() -> void:
	_scene = (load("res://res/scenes/world/MainWorld.tscn") as PackedScene).instantiate()
	root.add_child(_scene)
	_plane = _scene.get_node("PlayerPlane")
	if OS.get_cmdline_user_args().has("noassist"):
		_plane.assist_enabled = false

func _press(a: String, on: bool) -> void:
	if on: Input.action_press(a)
	else: Input.action_release(a)

func _physics_process(dt: float) -> bool:
	_t += dt
	_phase_t += dt
	var p := _plane
	_press("throttle_up", p.throttle < 1.0)
	match _phase:
		"takeoff":
			# giữ phím W khi đã qua tốc độ rotate để thử "cất cánh có chủ đích"
			var pitch_deg := rad_to_deg(asin(clampf((-p.global_transform.basis.z).y, -1.0, 1.0)))
			_press("pitch_up", p.current_speed > 30.0 and pitch_deg < 12.0)
			if p.agl > 40.0:
				_phase = "handsoff"; _phase_t = 0.0; _press("pitch_up", false)
		"handsoff":
			if _phase_t > 10.0: _phase = "bank"; _phase_t = 0.0
		"bank":
			_press("roll_right", _phase_t < 1.2)
			if _phase_t > 14.0: _phase = "done"
	_log_t += dt
	if _log_t >= 1.0:
		_log_t = 0.0
		var hdg := rad_to_deg(atan2(-(-p.global_transform.basis.z).x, (p.global_transform.basis.z).z))
		print("t=%4.1f %-8s spd=%5.1f km/h alt=%6.1f agl=%5.1f aoa=%5.1f bank=%6.1f G=%.1f thr=%.2f gnd=%s stall=%s pos=(%.0f,%.0f)" % [
			_t, _phase, p.current_speed * 3.6, p.current_altitude, p.agl, p.aoa_deg, p.bank_angle_deg, p.g_force, p.throttle, p.is_on_ground, p.is_stalling, p.global_position.x, p.global_position.z])
	if _phase == "done" or _t > 60.0:
		quit()
	return false
