shader_type spatial;
render_mode unshaded, cull_disabled, world_vertex_coords;

uniform vec3 root_color : source_color;
uniform vec3 tip_color : source_color;
uniform vec3 dry_color : source_color;
uniform float dryness = 0.2;
uniform float blade_height = 2.8;
uniform float blade_width = 0.50;
uniform vec2 wind_dir = vec2(0.82, 0.57);
uniform float wind_strength = 0.45;
uniform float clumping = 0.5;
uniform float seed_heads = 0.1;
uniform vec3 head_color : source_color = vec3(0.92, 0.89, 0.76);
uniform float backlight = 0.85;
uniform float arch = 0.5;
uniform float flexibility = 0.92;
uniform int head_shape = 0;
uniform vec3 head_color_2 : source_color = vec3(0.68, 0.44, 0.92);
uniform float radius = 140.0;
uniform float near_distance = 22.0;
uniform vec2 edge_center;
uniform float edge_radius = 0.0;
uniform float dim = 1.0;
uniform vec3 focus;
uniform bool use_heightmap = false;
uniform sampler2D heightmap : filter_linear, repeat_disable;
uniform vec4 terrain_rect;
uniform float height_scale = 1.0;
uniform float base_height = 0.0;
uniform bool use_mask = false;
uniform sampler2D density_mask : filter_linear, repeat_disable;
uniform vec4 mask_rect;
uniform bool use_data_tex = false;
uniform sampler2D data_tex : filter_linear, repeat_disable;
uniform bool use_species_mix = true;
uniform float altitude_fade = 1.0;
uniform vec3 sun_dir = vec3(0.45, 0.72, 0.52);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 ambient_color : source_color = vec3(0.32, 0.40, 0.46);

// Unused compat uniforms kept so OpenGrass3D pushes cleanly
uniform vec4 bodies[16];
uniform int body_count = 0;
uniform bool use_trails = false;
uniform sampler2D trail_any : filter_linear, repeat_enable;
uniform sampler2D trail_map : filter_nearest, repeat_enable;
uniform float trail_size = 128.0;
uniform float trail_now = 0.0;
uniform float trail_recovery = 40.0;
uniform vec2 trail_center;
uniform bool use_horizon = false;
uniform sampler2D horizon : filter_nearest, repeat_disable;
uniform vec3 horizon_origin;
uniform float horizon_step = 2.0;
uniform float horizon_slack = 3.0;
uniform float horizon_margin = 0.03;

varying vec3 v_col;

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

void vertex() {
	float t = UV.y;
	float b_id = UV2.x; // 0.0, 0.333, 0.666 cho 3 lá trong cùng 1 cụm
	vec3 root = MODEL_MATRIX[3].xyz;
	float h0 = hash(root.xz);
	float h1 = hash(root.zx + 19.7);
	float hb = fract(h0 * 13.7 + b_id * 7.31);
	root.xz += (vec2(h0, h1) - 0.5) * 0.85;

	// Chỉ 1 lần fetch texture duy nhất: R = height, G = grass_mask, B = species_patch_noise
	float h_norm = 0.0;
	float m = 1.0;
	float n_patch = h0;
	if (use_data_tex) {
		vec2 duv = (root.xz - terrain_rect.xy) / terrain_rect.zw;
		if (duv == clamp(duv, vec2(0.0), vec2(1.0))) {
			vec4 d4 = textureLod(data_tex, duv, 0.0);
			h_norm = d4.r;
			m = d4.g;
			n_patch = d4.b;
		} else {
			m = 0.0;
		}
	} else {
		if (use_heightmap) {
			h_norm = textureLod(heightmap, (root.xz - terrain_rect.xy) / terrain_rect.zw, 0.0).r;
		}
		if (use_mask) {
			vec2 muv = (root.xz - mask_rect.xy) / mask_rect.zw;
			m = (muv == clamp(muv, vec2(0.0), vec2(1.0))) ? textureLod(density_mask, muv, 0.0).r : 0.0;
		}
	}
	root.y = base_height + h_norm * height_scale;

	float d = distance(root, focus);
	float keep = d <= near_distance ? 1.0 : pow(near_distance / d, 0.75);
	// Hiệu ứng LOD đường cong mượt 2 chiều (trồi lên khi lại gần / lặn xuống đất khi ra xa hoặc bay cao)
	float u_keep = smoothstep(0.0, 0.38, 1.0 - INSTANCE_CUSTOM.x / keep);
	float u_dist = 1.0 - smoothstep(radius * 0.52, radius, d);
	float u_near = smoothstep(0.8, 2.6, distance(root + vec3(0.0, blade_height * 0.8, 0.0), focus));
	float u_mask = step(h1, m * 1.02 - 0.01) * mix(0.60, 1.0, m);
	float u_raw = clamp(u_keep * u_dist * u_near * altitude_fade, 0.0, 1.0);
	// EaseOutBack nhẹ (vọt lên mượt rồi đáp êm) + EaseInOut cho chiều lặn xuống
	float c1 = 1.35;
	float c3 = c1 + 1.0;
	float um = u_raw - 1.0;
	float pop_curve = clamp(1.0 + c3 * um * um * um + c1 * um * um, 0.0, 1.12);
	float alive = pop_curve * u_mask;
	float sink_offset = (1.0 - smoothstep(0.0, 0.85, u_raw)) * blade_height * 0.65;

	// Chỉ 1 hàm noise() duy nhất cho sóng gió lượn toàn đảo
	float n_gust = noise(root.xz * 0.068 - wind_dir * TIME * 0.85);

	// Phối 4 loài cỏ đúng tỷ lệ 60% / 15% / 10% / 15% ngay trong 1 cụm, 1 draw call
	float sp_h = 1.0;
	float sp_w = 1.0;
	float sp_arch = arch;
	float sp_flex = flexibility;
	vec3 r_col = root_color;
	vec3 t_col = mix(tip_color, dry_color, smoothstep(1.0 - dryness - 0.15, 1.0 - dryness + 0.15, n_patch));
	vec3 hd_col = head_color;
	float is_flower = 0.0;

	if (use_species_mix) {
		float sp = clamp(n_patch * 0.55 + h0 * 0.45, 0.0, 1.0);
		if (sp < 0.60) {
			// 60% Meadow - nền chính xanh đồng cỏ
			r_col = vec3(0.07, 0.16, 0.04);
			t_col = mix(vec3(0.34, 0.54, 0.16), vec3(0.46, 0.62, 0.22), hb);
			sp_h = 0.94 + 0.26 * hb;
			sp_w = 1.08;
			sp_arch = 0.46;
		} else if (sp < 0.75) {
			// 15% Feather Grass - cao, mềm, vàng kem nhẹ
			r_col = vec3(0.18, 0.20, 0.08);
			t_col = vec3(0.72, 0.68, 0.44);
			hd_col = vec3(0.94, 0.91, 0.78);
			sp_h = 1.38 + 0.24 * hb;
			sp_w = 0.80;
			sp_arch = 0.78;
			sp_flex = flexibility * 1.25;
			is_flower = 0.4;
		} else if (sp < 0.85) {
			// 10% Wildflowers - điểm nhấn hoa trắng kem & tím lavender
			r_col = vec3(0.06, 0.14, 0.04);
			t_col = vec3(0.33, 0.52, 0.17);
			hd_col = (h1 > 0.48) ? vec3(0.96, 0.94, 0.86) : vec3(0.68, 0.44, 0.92);
			sp_h = 0.92 + 0.20 * hb;
			sp_w = 1.02;
			sp_arch = 0.35;
			is_flower = (b_id < 0.15) ? 1.0 : 0.0; // 1 bông hoa nổi bật mỗi cụm hoa
		} else {
			// 15% Steppe / Fescue Tussock - cụm cỏ khô & xanh rêu bụi
			if (h1 > 0.45) {
				r_col = vec3(0.24, 0.19, 0.08);
				t_col = vec3(0.78, 0.63, 0.32);
				sp_h = 1.08;
				sp_arch = 0.64;
			} else {
				r_col = vec3(0.09, 0.14, 0.08);
				t_col = vec3(0.42, 0.55, 0.40);
				sp_h = 0.82;
				sp_arch = 0.76;
			}
			sp_w = 1.15;
		}
	}

	float h = blade_height * sp_h * (0.72 + 0.56 * hb) * alive;
	float yaw = h0 * TAU + b_id * TAU;
	vec3 side = vec3(cos(yaw), 0.0, sin(yaw));
	vec3 front = vec3(-side.z, 0.0, side.x);
	float lean = 0.22 + 0.42 * hb;

	// Xòe nhẹ 3 lá ra khỏi tâm cụm + lượn theo gió
	vec2 bend = front.xz * lean + wind_dir * wind_strength * sp_flex * (0.45 + 1.05 * n_gust * n_gust);
	float b = min(length(bend), 1.3);
	vec2 off = b > 0.001 ? normalize(bend) * b : vec2(0.0);

	vec3 v = root + front.xyz * (0.28 * u_raw * u_mask) - vec3(0.0, sink_offset, 0.0);
	v.xz += off * h * (t * t) * 0.85;
	v.y += h * (t * (1.0 - 0.32 * b * t) - sp_arch * b * t * t * t);

	float shape = 1.0 - t * 0.88;
	if (is_flower > 0.85 && t > 0.72) {
		shape = 2.6;
	}
	float hw = 0.5 * blade_width * sp_w * shape * min(inversesqrt(max(keep, 0.001)), 1.5) * smoothstep(0.02, 0.25, u_raw) * step(0.001, u_mask);
	float depth = length((VIEW_MATRIX * vec4(v, 1.0)).xyz);
	float px = (PROJECTION_MATRIX[3][3] > 0.5 ? 2.0 : 2.0 * depth) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float wide = max(hw, 0.45 * px * step(0.001, alive));
	float cover = hw / max(wide, 0.0001);
	// Y-axis billboard: luôn quay bề rộng lá về phía camera để không mỏng khi nhìn xiên
	vec3 to_cam_xz = vec3(CAMERA_POSITION_WORLD.x - v.x, 0.0, CAMERA_POSITION_WORLD.z - v.z);
	float cam_xz_len = length(to_cam_xz);
	vec3 cam_right = cam_xz_len > 0.001 ? cross(vec3(0.0, 1.0, 0.0), to_cam_xz / cam_xz_len) : side;
	v += cam_right * (UV.x * 2.0 - 1.0) * wide;
	VERTEX = v;

	// Vertex-lit toàn phần: bỏ hẳn PBR light()/AO/shadow trên từng pixel!
	vec3 n = normalize(vec3(0.0, 1.0, 0.0) + front * 0.32);
	float sun_y = max(sun_dir.y, 0.0);
	float wrap = clamp(dot(n, normalize(sun_dir)) * 0.55 + 0.45, 0.0, 1.0);
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - v);
	float through = pow(clamp(dot(-view_dir, normalize(sun_dir)), 0.0, 1.0), 2.5) * backlight * t * t * sun_y;
	float shade = mix(0.68, 1.24, smoothstep(0.20, 0.80, n_gust * 0.65 + n_patch * 0.35));
	float ao = mix(0.45, 1.0, smoothstep(0.0, 0.78, t));

	vec3 base_c = mix(r_col, t_col, smoothstep(0.0, 0.88, t));
	if (is_flower > 0.85) {
		base_c = mix(base_c, hd_col, smoothstep(0.68, 0.82, t));
	} else if (is_flower > 0.25) {
		base_c = mix(base_c, hd_col, smoothstep(0.75, 0.98, t) * 0.75);
	}
	base_c = mix(mix(r_col, t_col, 0.5), base_c, clamp(cover * 1.5, 0.0, 1.0));
	vec3 lit = ambient_color + sun_color * (wrap * 0.82 + through * 0.75);
	v_col = base_c * lit * shade * ao * dim;
}

void fragment() {
	ALBEDO = v_col;
}
