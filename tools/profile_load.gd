extends SceneTree
var _step := 0
var _w: Node3D
var _p: RigidBody3D
func _timed(label: String, f: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	f.call()
	print("%-22s %5d ms" % [label, Time.get_ticks_msec() - t0])
func _process(_d: float) -> bool:
	_step += 1
	match _step:
		1:
			_w = Node3D.new(); root.add_child(_w)
		2:
			_timed("Island terrain", func():
				var isl := StaticBody3D.new(); isl.set_script(load("res://res/scripts/IslandTerrain.gd")); _w.add_child(isl))
		3:
			_timed("Ocean", func():
				var o := Node3D.new(); o.set_script(load("res://res/scripts/OceanWave.gd")); _w.add_child(o))
		4:
			_timed("PlaneModel", func():
				var m := Node3D.new(); m.set_script(load("res://res/scripts/PlaneModel.gd")); _w.add_child(m))
		5:
			_p = RigidBody3D.new(); _p.set_script(load("res://res/scripts/FlightController.gd")); _w.add_child(_p)
			_timed("AircraftAudio", func():
				var a := Node.new(); a.set_script(load("res://res/scripts/AircraftAudio.gd")); a.plane_path = _p.get_path(); _w.add_child(a))
		6:
			quit()
	return false
