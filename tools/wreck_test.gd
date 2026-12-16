extends SceneTree
var _scene: Node
var _plane: RigidBody3D
var _t := 0.0
var _log := 0.0
var _set := false
func _initialize() -> void:
	_scene = (load("res://res/scenes/world/MainWorld.tscn") as PackedScene).instantiate()
	root.add_child(_scene)
	_plane = _scene.get_node("PlayerPlane")
func _physics_process(dt: float) -> bool:
	_t += dt
	if not _set and _t > 0.5:
		_set = true
		_plane.global_position = Vector3(0, 3.0, 1000)
		_plane.linear_velocity = Vector3(0, -9, -30)
		_plane.throttle = 0.0
	_log += dt
	if _log >= 0.5:
		_log = 0.0
		var a: Node = _scene.get_node("AircraftAudio")
		print("t=%4.1f pos=(%.0f,%.1f,%.0f) spd=%4.1f wrecked=%s why=%s sub=%.2f wt=%.1f rpm=%4.0f overwater=%s audio_ms=%.3f" % [_t, _plane.global_position.x, _plane.global_position.y, _plane.global_position.z, _plane.current_speed, _plane.wrecked, _plane.wreck_reason, _plane.submerge, _plane.wreck_time, _plane.engine_rpm, _plane.over_water, a.get_cpu_ms()])
	if _t > 9.0: quit()
	return false
