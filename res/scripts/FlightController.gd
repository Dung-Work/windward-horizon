extends RigidBody3D
## FlightController.gd v3 - Mô hình bay Arcade-Sim dễ lái + động cơ (RPM/tải) + va chạm nước thật.
##  • Lực nâng đúng chiều, chế độ hỗ trợ lái (T), giới hạn G, ma sát bánh xe, phanh
##  • Động cơ: engine_rpm / engine_load (quán tính cánh quạt, "windmill" khi bổ nhào) -> cấp cho âm thanh & cánh quạt
##  • Chạm nước (đáy thân thấp hơn mặt sóng): máy bay KHÔNG bị dịch chuyển - nó nổi/chìm tại chỗ,
##    HUD hiện hướng dẫn nhấn phím để quay lại đường băng sau vài giây
##  • Camera chuột tự do kiểu AAA; mọi raycast dùng query tái sử dụng (không cấp phát mỗi frame)

signal water_impact(impact_speed: float)

@export_group("Aerodynamics")
@export var max_thrust: float = 5200.0
@export var air_density: float = 1.225
@export var wing_area: float = 16.0
@export var cl_zero: float = 0.30
@export var cl_slope: float = 4.6
@export var aoa_critical_deg: float = 16.0
@export var cd_parasitic: float = 0.026
@export var induced_drag_k: float = 0.06
@export var airbrake_cd: float = 0.12
@export var fixed_gear_cd: float = 0.03
@export var side_force_coeff: float = 0.5
@export var initial_speed: float = 0.0
@export var initial_throttle: float = 0.0

@export_group("Controls & Handling")
@export var assist_enabled: bool = true
@export var invert_pitch: bool = false
@export var pitch_rate_max: float = 1.75
@export var roll_rate_max: float = 2.65
@export var yaw_rate_max: float = 1.05
@export var max_g: float = 6.0
@export var full_control_speed: float = 42.0
@export var rotate_speed: float = 26.0
@export var control_responsiveness: float = 10.5
@export var weathervane_strength: float = 1.8
@export var wing_level_gain: float = 0.65
@export var trim_gain: float = 3.0
@export var stall_nose_drop: float = 1.0
@export var enable_spin: bool = true
@export var spin_torque: float = 2.0
@export var ground_yaw_rate: float = 1.35
@export var brake_decel: float = 14.0

@export_group("Engine")
@export var idle_rpm: float = 850.0
@export var max_rpm: float = 2700.0
@export var redline_rpm: float = 3000.0

@export_group("Camera")
@export var chase_camera_path: NodePath = ^"../ChaseCamera"
@export var ocean_path: NodePath = ^"../Ocean"
@export var camera_distance: float = 13.0
@export var camera_height: float = 3.4
@export var camera_look_ahead: float = 24.0
@export var camera_rotate_speed: float = 3.2
@export var camera_follow_speed: float = 10.0
@export var camera_fov_normal: float = 72.0
@export var camera_fov_fast: float = 88.0
@export var mouse_sensitivity: float = 0.003
@export var invert_mouse_y: bool = false

@export_group("Trails & Water")
@export var trail_length: int = 36
@export var trail_width: float = 0.22
@export var water_level: float = -1.0
@export var hull_half_height: float = 1.1
@export var spawn_position: Vector3 = Vector3(256.75, 28.9, 87.75)
## Hướng máy bay lúc hồi sinh (radian, quay quanh trục Y). PI/2: mũi hướng -X, dọc đường băng mới.
@export var spawn_yaw: float = PI * 0.5

const WINGTIP_LEFT := Vector3(-5.6, 0.62, -0.1)
const WINGTIP_RIGHT := Vector3(5.6, 0.62, -0.1)

## Trạng thái công khai (HUD, âm thanh)
var throttle: float = 0.0
var current_speed: float = 0.0
var current_altitude: float = 0.0
var agl: float = 0.0
var aoa_deg: float = 0.0
var g_force: float = 1.0
var bank_angle_deg: float = 0.0
var flap_level: int = 0 # giữ để tương thích dữ liệu cũ
var reverse_gear: bool = false # F: chuyển đổi chế độ Tới / Lùi khi taxi
var is_air_braking: bool = false
var is_stalling: bool = false
var is_spinning: bool = false
var is_on_ground: bool = true
var spin_direction: float = 0.0
var engine_rpm: float = 850.0
var engine_load: float = 0.0
var engine_running: bool = true
var wrecked: bool = false
var wreck_reason: String = ""        # "water" | "flipped"
var wreck_time: float = 0.0
var submerge: float = 0.0            # 0..1 phần thân đang ngập
var over_water: bool = true

var _camera: Camera3D
var _model: Node
var _ocean: Node
var _left_trail: MeshInstance3D
var _right_trail: MeshInstance3D
var _left_pts := PackedVector3Array()
var _left_sides := PackedVector3Array()
var _right_pts := PackedVector3Array()
var _right_sides := PackedVector3Array()
var _trail_accum: float = 0.0

var _pitch_in: float = 0.0
var _roll_in: float = 0.0
var _yaw_in: float = 0.0
var _ground_timer: float = 0.0
var _flip_timer: float = 0.0
var _cam_fwd := Vector3(0, 0, -1)
var _cam_snap: bool = true
var _cam_yaw: float = 0.0
var _cam_pitch: float = 0.0
var _cam_yaw_target: float = 0.0
var _cam_pitch_target: float = 0.0
var _cam_orbit_timer: float = 0.0
var _mouse_dx: float = 0.0
var _mouse_dy: float = 0.0
var _reset_requested: bool = false
var _agl_query: PhysicsRayQueryParameters3D
var _cam_query: PhysicsRayQueryParameters3D
var _agl_tick: int = 0
var _impact_speed: float = 0.0


func _ready() -> void:
	_camera = get_node_or_null(chase_camera_path) as Camera3D
	if _camera != null:
		_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_ocean = get_node_or_null(ocean_path)
	_model = get_node_or_null("Model")
	_left_trail = get_node_or_null("LeftTrail") as MeshInstance3D
	_right_trail = get_node_or_null("RightTrail") as MeshInstance3D
	_agl_query = PhysicsRayQueryParameters3D.new()
	_agl_query.exclude = [get_rid()]
	_cam_query = PhysicsRayQueryParameters3D.new()
	_cam_query.exclude = [get_rid()]
	throttle = initial_throttle
	linear_velocity = -global_transform.basis.z * initial_speed
	angular_velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("flaps_toggle"):
		reverse_gear = not reverse_gear
	elif event.is_action_pressed("reset_plane"):
		_rewind_requested = true
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			camera_distance = clampf(camera_distance - 1.2, 6.0, 40.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			camera_distance = clampf(camera_distance + 1.2, 6.0, 40.0)
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not get_tree().paused:
		# Gom chuyển động chuột trong input; _process áp dụng mượt theo thời gian frame.
		var mm := event as InputEventMouseMotion
		_mouse_dx += mm.relative.x
		_mouse_dy += mm.relative.y
		_cam_orbit_timer = 4.5
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_C:
			_cam_yaw = 0.0
			_cam_pitch = 0.0
			_cam_yaw_target = 0.0
			_cam_pitch_target = 0.0
			_cam_orbit_timer = 0.0
		elif event.keycode == KEY_T:
			assist_enabled = not assist_enabled


var _rewind_requested := false

func request_reset() -> void:
	_history.clear()
	_reset_requested = true


## Độ cao mặt nước tại vị trí p (có sóng nếu có node Ocean)
func water_surface_at(p: Vector3) -> float:
	if _ocean != null and _ocean.has_method("get_height"):
		return _ocean.get_height(p.x, p.z)
	return water_level


## Làm mượt phím: tiến tới mục tiêu chậm, về 0 nhanh hơn => cảm giác analog.
func _smooth_axis(cur: float, target: float, dt: float) -> float:
	var returning: bool = absf(target) < absf(cur) or signf(target) != signf(cur)
	var rate: float = 11.0 if returning else 7.8
	return move_toward(cur, target, rate * dt)


## Tua lại mượt có đường cong (tối đa 5 điểm lưu — tự thêm mới & xóa cũ nhất để không tốn RAM/CPU).
const MAX_REWIND_POINTS := 5
const REWIND_INTERVAL := 3.0
const REWIND_DURATION := 0.55

var _history: Array = []
var _record_t := 0.0
var _rewind_active := false
var _rewind_t := 0.0
var _rewind_from_tf := Transform3D.IDENTITY
var _rewind_to_tf := Transform3D.IDENTITY
var _rewind_target_vel := Vector3.ZERO
var _rewind_target_thr := 0.0

func _start_rewind(state: PhysicsDirectBodyState3D) -> void:
	if _history.is_empty():
		_respawn_to_runway(state)
		return
	var h: Array = _history.pop_back()
	_rewind_active = true
	_rewind_t = 0.0
	_rewind_from_tf = state.transform
	_rewind_to_tf = h[0]
	_rewind_target_vel = h[1]
	_rewind_target_thr = h[2]
	wrecked = false
	wreck_reason = ""
	wreck_time = 0.0
	submerge = 0.0
	engine_running = true
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _rewind_active:
		_rewind_t += state.step / REWIND_DURATION
		var u: float = clampf(_rewind_t, 0.0, 1.0)
		# Đường cong easeInOutCubic + nhấc vòng cung nhẹ để cảm giác tua mượt mà, không giật teleport.
		var curve: float = 4.0 * u * u * u if u < 0.5 else 1.0 - pow(-2.0 * u + 2.0, 3.0) * 0.5
		var pos: Vector3 = _rewind_from_tf.origin.lerp(_rewind_to_tf.origin, curve)
		pos.y += sin(u * PI) * 2.4
		var q0: Quaternion = _rewind_from_tf.basis.orthonormalized().get_rotation_quaternion()
		var q1: Quaternion = _rewind_to_tf.basis.orthonormalized().get_rotation_quaternion()
		state.transform = Transform3D(Basis(q0.slerp(q1, curve)), pos)
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		if u >= 1.0:
			_rewind_active = false
			state.transform = _rewind_to_tf
			state.linear_velocity = _rewind_target_vel
			throttle = _rewind_target_thr
			_pitch_in = 0.0
			_roll_in = 0.0
			_yaw_in = 0.0
			reset_physics_interpolation()
		return
	if _rewind_requested:
		_rewind_requested = false
		_start_rewind(state)
		return
	_record_t += state.step
	if _record_t >= REWIND_INTERVAL and not wrecked and submerge <= 0.0:
		_record_t = 0.0
		_history.append([state.transform, state.linear_velocity, throttle, flap_level])
		if _history.size() > MAX_REWIND_POINTS:
			_history.pop_front()
	if _reset_requested:
		_reset_requested = false
		_respawn_to_runway(state)
		return

	var dt: float = state.step
	var tf: Transform3D = state.transform
	var b: Basis = tf.basis.orthonormalized()
	var forward: Vector3 = -b.z
	var up: Vector3 = b.y
	var right: Vector3 = b.x

	var vel: Vector3 = state.linear_velocity
	var speed: float = vel.length()
	var v_local: Vector3 = b.inverse() * vel
	var forward_speed: float = maxf(-v_local.z, 0.0)
	var weight: float = mass * 9.8

	current_speed = speed
	current_altitude = tf.origin.y

	# --- Nước: đáy thân thấp hơn mặt sóng => ngập (KHÔNG dịch chuyển người chơi) ---
	var surf_y: float = water_surface_at(tf.origin)
	submerge = clampf((surf_y - (tf.origin.y - hull_half_height)) / (hull_half_height * 2.0), 0.0, 1.0)
	if submerge > 0.06 and not wrecked:
		wrecked = true
		wreck_reason = "water"
		wreck_time = 0.0
		engine_running = false
		_impact_speed = speed
		water_impact.emit.call_deferred(speed)

	if state.get_contact_count() > 0:
		_ground_timer = 0.15
	else:
		_ground_timer = maxf(_ground_timer - dt, 0.0)
	var on_ground: bool = _ground_timer > 0.0
	is_on_ground = on_ground

	_agl_tick += 1
	if _agl_tick % 3 == 0:
		agl = _compute_agl(state, tf.origin, surf_y)

	if wrecked:
		_wreck_physics(state, dt, weight)
		return

	# lật úp trên đất > 2 giây => coi là hỏng, hiện hướng dẫn (không tự dịch chuyển)
	if on_ground and up.y < 0.25 and speed < 3.0:
		_flip_timer += dt
		if _flip_timer > 2.0:
			wrecked = true
			wreck_reason = "flipped"
			wreck_time = 0.0
			engine_running = false
	else:
		_flip_timer = 0.0

	# --- 1. Ga & phanh ---
	if Input.is_action_pressed("throttle_up"):
		throttle = clampf(throttle + 0.5 * dt, 0.0, 1.0)
	if Input.is_action_pressed("throttle_down"):
		throttle = clampf(throttle - 0.5 * dt, 0.0, 1.0)
	is_air_braking = Input.is_action_pressed("air_brake")

	var pitch_target: float = Input.get_axis("pitch_down", "pitch_up")
	if invert_pitch:
		pitch_target = -pitch_target
	_pitch_in = _smooth_axis(_pitch_in, pitch_target, dt)
	_roll_in = _smooth_axis(_roll_in, Input.get_axis("roll_right", "roll_left"), dt)
	_yaw_in = _smooth_axis(_yaw_in, Input.get_axis("yaw_right", "yaw_left"), dt)

	# --- 2. AoA & góc nghiêng (dương = cánh phải chúc xuống) ---
	var aoa_rad: float = 0.0
	if speed > 3.0:
		aoa_rad = atan2(-v_local.y, maxf(-v_local.z, 0.5))
	aoa_deg = rad_to_deg(aoa_rad)
	var bank_rad: float = atan2(-right.y, up.y)
	bank_angle_deg = rad_to_deg(bank_rad)

	# --- 3. Hệ số nâng & stall ---
	var flap_cl: float = 0.25 * float(flap_level)
	var flap_cd: float = 0.025 * float(flap_level)
	var crit_rad: float = deg_to_rad(aoa_critical_deg + 2.0 * float(flap_level))
	var abs_aoa: float = absf(aoa_rad)
	var cl: float = 0.0
	var stall_cd: float = 0.0
	if on_ground or speed < 12.0 or abs_aoa <= crit_rad:
		is_stalling = false
		cl = cl_zero + cl_slope * aoa_rad + flap_cl
	else:
		is_stalling = true
		var over_deg: float = rad_to_deg(abs_aoa - crit_rad)
		var stall_drop: float = maxf(exp(-over_deg * 0.07), 0.5)
		var peak_cl: float = cl_zero + cl_slope * crit_rad * signf(aoa_rad) + flap_cl
		cl = peak_cl * stall_drop
		stall_cd = 0.16 * (1.0 - stall_drop)

	# --- 4. Spin (chỉ khi tắt hỗ trợ) ---
	if on_ground or assist_enabled or not enable_spin:
		is_spinning = false
		spin_direction = 0.0
	elif not is_spinning:
		if is_stalling and absf(bank_angle_deg) > 30.0 and speed < 40.0:
			is_spinning = true
			spin_direction = signf(bank_angle_deg)
	else:
		var opposite_rudder: bool = (_yaw_in * spin_direction) < -0.3
		if (opposite_rudder and speed > 28.0) or speed > 70.0:
			is_spinning = false
			spin_direction = 0.0

	# --- 5. Bốn lực khí động học ---
	var q: float = 0.5 * air_density * speed * speed * wing_area

	var lift_dir: Vector3 = up
	if speed > 3.0:
		var cand: Vector3 = right.cross(vel / speed)
		if cand.length_squared() > 0.05:
			lift_dir = cand.normalized()
	var flow_factor: float = clampf(forward_speed / maxf(speed, 0.1) * 1.5, 0.0, 1.0)
	var ground_effect: float = 1.0 + 0.12 * clampf(1.0 - agl / 8.0, 0.0, 1.0)
	var lift_mag: float = clampf(q * cl * flow_factor * ground_effect, -3.0 * weight, 9.0 * weight)
	var lift_force: Vector3 = lift_dir * lift_mag
	state.apply_central_force(lift_force)

	var cd: float = cd_parasitic + induced_drag_k * cl * cl + flap_cd + stall_cd + fixed_gear_cd
	if is_air_braking:
		cd += airbrake_cd
	if speed > 0.1:
		state.apply_central_force(-vel / speed * (q * cd))

	if not on_ground and speed > 5.0:
		var side: float = clampf(v_local.x / speed, -0.6, 0.6)
		state.apply_central_force(-right * (q * side_force_coeff * side))

	if not on_ground and reverse_gear:
		reverse_gear = false
	var thrust_k: float = lerpf(1.0, 0.35, clampf(forward_speed / 130.0, 0.0, 1.0))
	var dir_sign: float = -0.55 if (on_ground and reverse_gear) else 1.0
	state.apply_central_force(forward * (throttle * max_thrust * thrust_k * dir_sign))

	if on_ground:
		var lateral: float = v_local.x
		state.linear_velocity -= right * lateral * clampf(7.0 * dt, 0.0, 1.0)
		if speed > 0.2:
			var rolling: float = 0.35 + (brake_decel if is_air_braking else 0.0)
			state.apply_central_force(-vel / speed * mass * rolling)

	# --- 6. Điều khiển xoay ---
	var eff: float = clampf(speed / full_control_speed, 0.2, 1.0)
	var pitch_rate: float = minf(pitch_rate_max, max_g * 9.81 / maxf(speed, 25.0))
	var pitch_cmd: float = _pitch_in * pitch_rate * eff * (1.0 if _pitch_in > 0.0 else 0.95)
	var roll_cmd: float = _roll_in * roll_rate_max * (0.4 + 0.6 * eff)
	var yaw_cmd: float = _yaw_in * yaw_rate_max * eff
	var world_turn: float = 0.0

	if on_ground:
		var rot: float = smoothstep(rotate_speed - 6.0, rotate_speed + 4.0, forward_speed)
		pitch_cmd = maxf(pitch_cmd, 0.0) * rot
		if assist_enabled and forward_speed > rotate_speed + 2.0 and _pitch_in >= -0.05:
			pitch_cmd = maxf(pitch_cmd, 0.22)
		roll_cmd = bank_rad * 2.0
		var steer: float = clampf(forward_speed / 8.0, 0.0, 1.0) * (1.0 - 0.55 * clampf(speed / 60.0, 0.0, 1.0))
		yaw_cmd = _yaw_in * ground_yaw_rate * steer
	else:
		if speed > 10.0 and not is_spinning:
			var slip_yaw: float = clampf(v_local.x / speed, -0.5, 0.5)
			yaw_cmd -= slip_yaw * weathervane_strength

		if assist_enabled:
			var level_w: float = (1.0 - 0.65 * smoothstep(1.2, 2.2, absf(bank_rad))) * (1.0 - clampf(absf(_roll_in) * 3.0, 0.0, 1.0))
			roll_cmd += bank_rad * wing_level_gain * level_w
			if speed > 20.0:
				world_turn = -9.81 * tan(clampf(bank_rad, -1.1, 1.1)) / maxf(speed, 20.0) * 0.9
			var trim_w: float = 1.0 - smoothstep(1.1, 1.5, absf(bank_rad))
			if speed > 18.0 and not is_spinning and trim_w > 0.0:
				var cosb: float = maxf(cos(clampf(bank_rad, -1.2, 1.2)), 0.45)
				var gamma: float = asin(clampf(vel.y / maxf(speed, 1.0), -1.0, 1.0))
				var cl_need: float = weight / maxf(q, 1.0) / cosb * clampf(1.0 - 2.5 * sin(gamma), 0.6, 1.6)
				var aoa_trim: float = clampf((cl_need - cl_zero - flap_cl) / cl_slope, deg_to_rad(-3.0), crit_rad * 0.7)
				pitch_cmd += (aoa_trim - aoa_rad) * trim_gain * trim_w * (1.0 - clampf(absf(_pitch_in) * 1.5, 0.0, 1.0))
			var lim: float = 1.0 - smoothstep(crit_rad * 0.75, crit_rad * 0.98, aoa_rad)
			if pitch_cmd > 0.0:
				pitch_cmd *= lim
		else:
			pitch_cmd -= clampf(aoa_rad * 0.25, -0.4, 0.4) * (1.0 - absf(_pitch_in))

		if is_stalling:
			var nose_drop: float = stall_nose_drop * (0.5 if assist_enabled else 0.9)
			pitch_cmd -= nose_drop * signf(aoa_rad) * 0.6
			roll_cmd *= 0.6

		if is_spinning:
			roll_cmd = spin_direction * spin_torque
			yaw_cmd = spin_direction * spin_torque * 0.7 + _yaw_in * yaw_rate_max
			pitch_cmd = -0.6

	var desired_global: Vector3 = b * Vector3(pitch_cmd, yaw_cmd, roll_cmd) + Vector3.UP * world_turn
	var blend: float = clampf(control_responsiveness * dt, 0.0, 1.0)
	state.angular_velocity = state.angular_velocity.lerp(desired_global, blend)

	# --- 7. G-force & trạng thái động cơ cho HUD/âm thanh ---
	var raw_g: float = lift_force.dot(up) / maxf(weight, 1.0)
	if on_ground:
		raw_g = maxf(raw_g, 1.0)
	g_force = lerpf(g_force, raw_g, clampf(10.0 * dt, 0.0, 1.0))
	var climb: float = maxf(forward.y, 0.0)
	engine_load = clampf(throttle - 0.25 * clampf(forward_speed / 80.0, 0.0, 1.0) + 0.7 * climb, 0.0, 1.0)


## Máy bay đã hỏng (chìm / lật): không điều khiển; nổi tại chỗ nếu ở dưới nước
func _wreck_physics(state: PhysicsDirectBodyState3D, dt: float, weight: float) -> void:
	wreck_time += dt
	throttle = move_toward(throttle, 0.0, dt)
	is_stalling = false
	is_spinning = false
	g_force = 1.0
	if submerge > 0.0:
		# lực nổi > trọng lượng khi ngập hết => thân nổi lập lờ, cản nước mạnh
		state.apply_central_force(Vector3.UP * weight * (1.12 * submerge))
		var damp: float = clampf((0.9 + 2.4 * submerge) * dt, 0.0, 1.0)
		state.linear_velocity *= (1.0 - damp)
		state.angular_velocity *= (1.0 - clampf(1.6 * dt, 0.0, 1.0))


func _compute_agl(state: PhysicsDirectBodyState3D, origin: Vector3, surf_y: float) -> float:
	var h: float = origin.y - surf_y
	var space := state.get_space_state()
	if space != null:
		_agl_query.from = origin
		_agl_query.to = origin + Vector3.DOWN * 400.0
		var hit: Dictionary = space.intersect_ray(_agl_query)
		over_water = hit.is_empty() or (hit["position"] as Vector3).y < surf_y
		if not hit.is_empty():
			h = minf(h, origin.y - (hit["position"] as Vector3).y)
	return maxf(h, 0.0)


func _respawn_to_runway(state: PhysicsDirectBodyState3D) -> void:
	state.transform = Transform3D(Basis(Vector3.UP, spawn_yaw), spawn_position)
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO
	# Đặt lại nội suy ngay sau khi teleport để không bị trượt/giật một frame.
	reset_physics_interpolation()
	throttle = 0.0
	flap_level = 0
	reverse_gear = false
	_rewind_active = false
	is_stalling = false
	is_spinning = false
	wrecked = false
	wreck_reason = ""
	wreck_time = 0.0
	submerge = 0.0
	engine_running = true
	engine_rpm = idle_rpm
	g_force = 1.0
	_pitch_in = 0.0
	_roll_in = 0.0
	_yaw_in = 0.0
	_flip_timer = 0.0
	_ground_timer = 0.3
	_cam_snap = true
	_cam_yaw = 0.0
	_cam_pitch = 0.0
	_cam_yaw_target = 0.0
	_cam_pitch_target = 0.0
	_mouse_dx = 0.0
	_mouse_dy = 0.0
	_left_pts.clear()
	_left_sides.clear()
	_right_pts.clear()
	_right_sides.clear()


func _process(delta: float) -> void:
	_update_mouse_look(delta)
	_update_engine(delta)
	_update_camera(delta)
	_update_trails(delta)
	if _model != null:
		_model.update_prop(engine_rpm, delta)


## Gộp chuột đã gom trong input, làm mượt góc quay và tự trả camera về sau đuôi.
func _update_mouse_look(delta: float) -> void:
	if absf(_mouse_dx) + absf(_mouse_dy) > 0.001:
		var ysign: float = -1.0 if invert_mouse_y else 1.0
		_cam_yaw_target = wrapf(_cam_yaw_target - _mouse_dx * mouse_sensitivity, -PI, PI)
		_cam_pitch_target = clampf(_cam_pitch_target + _mouse_dy * mouse_sensitivity * ysign, -0.7, 1.3)
		_mouse_dx = 0.0
		_mouse_dy = 0.0
	if _cam_orbit_timer > 0.0:
		_cam_orbit_timer -= delta
	else:
		var recenter: float = 1.0 - exp(-2.4 * delta)
		_cam_yaw_target = lerp_angle(_cam_yaw_target, 0.0, recenter)
		_cam_pitch_target = lerpf(_cam_pitch_target, 0.0, recenter)
	# Lọc mượt, không phụ thuộc trực tiếp vào delta dao động của từng frame.
	var k: float = 1.0 - exp(-22.0 * delta)
	_cam_yaw = lerp_angle(_cam_yaw, _cam_yaw_target, k)
	_cam_pitch = lerpf(_cam_pitch, _cam_pitch_target, k)


## RPM có quán tính; cánh quạt cố định bước: bay nhanh/bổ nhào thì RPM tăng ("windmill")
func _update_engine(delta: float) -> void:
	var xtf: Transform3D = get_global_transform_interpolated()
	var fwd_speed: float = maxf(-(xtf.basis.inverse() * linear_velocity).z, 0.0)
	var target: float = 0.0
	if engine_running:
		var thr_curve: float = pow(throttle, 0.85)
		target = idle_rpm + (max_rpm - idle_rpm) * thr_curve
		target += clampf(fwd_speed / 70.0, 0.0, 1.0) * 380.0 * (0.25 + 0.75 * throttle)
		target = minf(target, redline_rpm)
	else:
		target = clampf(fwd_speed * 9.0, 0.0, 700.0) if wreck_reason != "water" else 0.0
	var rate: float = 2.6 if target > engine_rpm else 1.5
	engine_rpm = lerpf(engine_rpm, target, 1.0 - exp(-rate * delta))


func _update_camera(delta: float) -> void:
	if _camera == null or not is_instance_valid(_camera):
		return

	# Đọc transform ĐÃ NỘI SUY của RigidBody (60 Hz) trong _process để camera không rung.
	var xtf: Transform3D = get_global_transform_interpolated()
	var nose: Vector3 = -xtf.basis.z
	var target_fwd: Vector3 = nose
	if current_speed > 8.0:
		target_fwd = nose.lerp(linear_velocity / current_speed, 0.35).normalized()
	if _cam_snap:
		_cam_fwd = target_fwd
	else:
		_cam_fwd = _cam_fwd.slerp(target_fwd, 1.0 - exp(-camera_rotate_speed * delta)).normalized()

	var up_hint: Vector3 = Vector3.UP
	if absf(_cam_fwd.y) > 0.96:
		up_hint = xtf.basis.y
	var cam_basis: Basis = Basis.looking_at(_cam_fwd, up_hint)
	var orbit: Basis = Basis.from_euler(Vector3(-(_cam_pitch + 0.12), _cam_yaw, 0.0))
	var dist: float = camera_distance + throttle * 2.0
	var offset: Vector3 = cam_basis * (orbit * Vector3(0.0, 0.0, dist))
	offset.y += camera_height

	var pivot: Vector3 = xtf.origin + Vector3.UP * 0.8
	var desired: Vector3 = pivot + offset

	# Không cho camera chui xuống đất / nước
	var space := get_world_3d().direct_space_state
	_cam_query.from = pivot
	_cam_query.to = desired
	var hit: Dictionary = space.intersect_ray(_cam_query)
	if not hit.is_empty():
		var safe_pos: Vector3 = (hit["position"] as Vector3) + (hit["normal"] as Vector3) * 1.4
		desired = desired.lerp(safe_pos, 0.85)
	desired.y = maxf(desired.y, water_surface_at(desired) + 1.8)

	if _cam_snap:
		_camera.global_position = desired
	else:
		var pred: Vector3 = _camera.global_position + linear_velocity * delta
		_camera.global_position = pred.lerp(desired, 1.0 - exp(-camera_follow_speed * delta))

	# Giữ tâm nhìn ổn định quanh máy bay khi xoay camera / zoom xa (không bị giật góc ở biên 1.5 rad).
	var look_scale: float = 1.0 - smoothstep(0.15, 1.2, absf(_cam_yaw))
	var look_target: Vector3 = pivot + _cam_fwd * (camera_look_ahead * 0.45 * look_scale)
	if _camera.global_position.distance_to(look_target) > 0.5:
		var cam_up: Vector3 = Vector3.UP
		if absf((look_target - _camera.global_position).normalized().dot(cam_up)) > 0.985:
			cam_up = xtf.basis.y
		_camera.look_at(look_target, cam_up)

	var speed_t: float = clampf((current_speed - 50.0) / 90.0, 0.0, 1.0)
	var target_fov: float = lerpf(camera_fov_normal, camera_fov_fast, speed_t)
	_camera.fov = lerpf(_camera.fov, target_fov, clampf(4.0 * delta, 0.0, 1.0))
	_cam_snap = false


## Vệt cánh: cập nhật 30 Hz thay vì mỗi frame (ImmediateMesh dựng lại khá tốn)
func _update_trails(delta: float) -> void:
	if _left_trail == null and _right_trail == null:
		return
	_trail_accum += delta
	if _trail_accum < 1.0 / 30.0:
		return
	_trail_accum = 0.0
	if current_speed < 45.0 or is_on_ground or wrecked:
		if _left_pts.size() > 0:
			_left_pts.remove_at(0)
			_left_sides.remove_at(0)
			_right_pts.remove_at(0)
			_right_sides.remove_at(0)
			_rebuild_trail(_left_trail, _left_pts, _left_sides)
			_rebuild_trail(_right_trail, _right_pts, _right_sides)
		return
	var tf: Transform3D = get_global_transform_interpolated()
	_push(_left_pts, _left_sides, tf * WINGTIP_LEFT, tf.basis.x)
	_push(_right_pts, _right_sides, tf * WINGTIP_RIGHT, tf.basis.x)
	_rebuild_trail(_left_trail, _left_pts, _left_sides)
	_rebuild_trail(_right_trail, _right_pts, _right_sides)


func _push(pts: PackedVector3Array, sides: PackedVector3Array, p: Vector3, s: Vector3) -> void:
	pts.push_back(p)
	sides.push_back(s)
	while pts.size() > trail_length:
		pts.remove_at(0)
		sides.remove_at(0)


func _rebuild_trail(mi: MeshInstance3D, pts: PackedVector3Array, sides: PackedVector3Array) -> void:
	if mi == null:
		return
	var im := mi.mesh as ImmediateMesh
	if im == null:
		return
	im.clear_surfaces()
	var n: int = pts.size()
	if n < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in n:
		var t: float = float(i) / float(n - 1)
		var w: float = trail_width * t
		var col := Color(1.0, 1.0, 1.0, 0.6 * t)
		var side: Vector3 = sides[i] * w
		im.surface_set_color(col)
		im.surface_set_uv(Vector2(t, 0.0))
		im.surface_add_vertex(pts[i] + side)
		im.surface_set_color(col)
		im.surface_set_uv(Vector2(t, 1.0))
		im.surface_add_vertex(pts[i] - side)
	im.surface_end()
