shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

// ===== Đại dương v3 (tối ưu cho GPU yếu) =====
// - MỘT lưới tròn liên tục bám camera (không vòng clipmap, không lỗ vuông, không chồng mép)
// - 8 sóng Gerstner, sóng ngắn tự tắt theo khoảng cách
// - Màu nước theo độ sâu lấy từ heightmap bờ (1 lần đọc texture) — KHÔNG đọc screen/depth texture,
//   KHÔNG copy framebuffer, KHÔNG depth prepass => bỏ hẳn biến thể FULL/LITE cũ.
// - Bọt đỉnh sóng (Jacobian) + bọt ven bờ + tán xạ dưới bề mặt + phản chiếu trời qua PBR.

uniform vec3 deep_color : source_color = vec3(0.004, 0.055, 0.12);
uniform vec3 shallow_color : source_color = vec3(0.04, 0.46, 0.52);
uniform vec3 scatter_color : source_color = vec3(0.07, 0.55, 0.50);
uniform vec3 foam_color : source_color = vec3(0.93, 0.97, 1.0);

uniform float wave_scale : hint_range(0.0, 3.0) = 0.75;
uniform float choppiness : hint_range(0.0, 1.5) = 0.8;
uniform float wave_speed : hint_range(0.0, 3.0) = 1.0;
uniform vec2 wind_dir = vec2(0.82, 0.57);
uniform float absorb : hint_range(0.01, 1.0) = 0.11;
uniform float depth_fade = 16.0;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.55;
uniform float foam_amount : hint_range(0.0, 2.0) = 1.0;
uniform float detail_layers = 2.0;       // 1 = chỉ 1 lớp normal map
uniform float alt_lod : hint_range(0.0, 1.0) = 0.0;   // 0 = gần mặt nước (đầy đủ), 1 = nhìn từ trên cao (giảm chi tiết)
uniform vec3 sun_dir = vec3(0.45, 0.5, 0.74);

uniform sampler2D normal_a : repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_b : repeat_enable, filter_linear_mipmap;
uniform sampler2D foam_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D foam_detail : repeat_enable, filter_linear_mipmap;
uniform float ocean_time = 0.0;

// Heightmap bờ biển (kênh R) để tính độ sâu nước mà không cần depth texture của màn hình.
uniform bool use_shore = false;
uniform sampler2D shore_map : filter_linear, repeat_disable;
uniform vec4 shore_rect = vec4(0.0);
uniform float shore_min = -60.0;
uniform float shore_span = 220.0;

varying vec3 v_wpos;
varying vec3 v_wnormal;
varying float v_jac;
varying float v_height;
varying float v_dist;

// x: bước sóng (m), y: độ dốc a*k, z: lệch hướng so với gió (độ), w: hệ số tốc độ
const vec4 WAVES[8] = vec4[8](
	vec4(260.0, 0.075, 0.0, 1.0),
	vec4(170.0, 0.075, 23.0, 1.0),
	vec4(110.0, 0.080, -31.0, 1.0),
	vec4(70.0, 0.085, 47.0, 1.03),
	vec4(44.0, 0.095, -57.0, 1.05),
	vec4(27.0, 0.105, 15.0, 1.08),
	vec4(16.0, 0.115, -78.0, 1.1),
	vec4(9.5, 0.125, 71.0, 1.12)
);

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = length(CAMERA_POSITION_WORLD - wp);
	v_dist = dist;

	vec2 base = normalize(wind_dir);
	vec3 offset = vec3(0.0);
	vec3 tang = vec3(1.0, 0.0, 0.0);
	vec3 binorm = vec3(0.0, 0.0, 1.0);

	for (int i = 0; i < 8; i++) {
		float wl = WAVES[i].x;
		float k = 6.2831853 / wl;
		float fade = 1.0 - smoothstep(wl * 4.0, wl * 12.0, dist);   // sóng ngắn biến mất khi ở xa
		if (fade <= 0.001) {
			continue;
		}
		float amp = WAVES[i].y * wave_scale * fade / k;
		float a = radians(WAVES[i].z);
		vec2 d = vec2(base.x * cos(a) - base.y * sin(a), base.x * sin(a) + base.y * cos(a));
		float w = sqrt(9.81 * k) * WAVES[i].w * wave_speed;
		float f = k * dot(d, wp.xz) - w * ocean_time;
		float s = sin(f);
		float c = cos(f);
		float ak = amp * k;

		offset.x += choppiness * amp * d.x * c;
		offset.z += choppiness * amp * d.y * c;
		offset.y += amp * s;

		tang += vec3(-choppiness * ak * d.x * d.x * s, ak * d.x * c, -choppiness * ak * d.x * d.y * s);
		binorm += vec3(-choppiness * ak * d.x * d.y * s, ak * d.y * c, -choppiness * ak * d.y * d.y * s);
	}

	// Giới hạn mềm độ cao đỉnh sóng (tối đa ~2.4 m) để không bao giờ tràn lên đảo (cao 4 m)
	offset.y = 2.4 * tanh(offset.y / 2.4);
	v_wnormal = normalize(cross(binorm, tang));
	v_jac = tang.x * binorm.z - tang.z * binorm.x;
	v_height = offset.y;
	v_wpos = wp + offset;
	VERTEX += offset;
}

void fragment() {
	vec3 Ng = normalize(v_wnormal);
	vec2 p = v_wpos.xz;
	// Ở trên cao: chi tiết normal/bọt chỉ cần gần camera (xa hơn là vài pixel).
	float near_f = 1.0 - smoothstep(mix(180.0, 420.0, alt_lod), mix(1500.0, 720.0, alt_lod), v_dist);

	// --- Pháp tuyến chi tiết ---
	vec3 na = texture(normal_a, p * 0.040 + vec2(0.020, 0.012) * ocean_time * wave_speed).xyz * 2.0 - 1.0;
	vec2 bump = na.xy * 0.75;
	if (detail_layers > 1.5 && near_f > 0.001 && (alt_lod < 0.5 || v_dist < 260.0)) {
		vec3 nb = texture(normal_b, p * 0.155 + vec2(-0.034, 0.021) * ocean_time * wave_speed).xyz * 2.0 - 1.0;
		bump += nb.xy * 0.5;
	}
	bump *= normal_strength * near_f;
	vec3 N = normalize(Ng + vec3(bump.x, 0.0, bump.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(N, 0.0)).xyz);

	vec3 V = normalize(CAMERA_POSITION_WORLD - v_wpos);
	vec3 L = normalize(sun_dir);
	float ndv = clamp(dot(N, V), 0.0, 1.0);

	// --- Độ dày cột nước từ heightmap bờ (rẻ hơn nhiều so với đọc depth/screen texture) ---
	float thickness = 200.0;
	if (use_shore) {
		vec2 suv = (p - shore_rect.xy) / shore_rect.zw;
		if (suv.x > 0.0 && suv.x < 1.0 && suv.y > 0.0 && suv.y < 1.0) {
			float ground = shore_min + texture(shore_map, suv).r * shore_span;
			float shore_t = max(v_wpos.y - ground, 0.0);
			// Làm mờ mượt về độ sâu đại dương trước khi chạm mép hình chữ nhật shore_rect (hết lỗi ô vuông xanh ngọc).
			float edge = min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y));
			float mask = smoothstep(0.0, 0.16, edge);
			thickness = mix(200.0, shore_t, mask);
		}
	}

	// --- Hấp thụ ánh sáng theo độ sâu (Beer-Lambert) ---
	float t_abs = 1.0 - exp(-thickness * absorb);
	vec3 tint = mix(shallow_color, deep_color, clamp(thickness / depth_fade, 0.0, 1.0));
	vec3 col = mix(shallow_color * 1.15, tint, t_abs);

	// --- Tán xạ dưới bề mặt: đỉnh sóng sáng lên khi nhìn ngược nắng ---
	float sss = pow(clamp(dot(-V, L) * 0.5 + 0.5, 0.0, 1.0), 3.0);
	float crest = smoothstep(-0.2, 1.4, v_height / max(wave_scale, 0.2));
	col += scatter_color * sss * crest * 0.75 * near_f;
	col = mix(col, scatter_color * 0.3, clamp(crest * 0.18, 0.0, 0.2) * near_f);

	// --- Bọt: đỉnh sóng nhọn (Jacobian nhỏ) + bọt ven bờ ---
	float foam_fade = 1.0 - smoothstep(mix(260.0, 90.0, alt_lod), mix(1400.0, 520.0, alt_lod), v_dist);
	float fo_col = 1.0;
	float foam = 0.0;
	if (foam_amount > 0.001 && foam_fade > 0.001) {
		float fn1 = texture(foam_tex, p * 0.055 + vec2(0.010, 0.0) * ocean_time).r;
		float fn2 = texture(foam_tex, p * 0.21 - vec2(0.0, 0.025) * ocean_time).r;
		float fd1 = texture(foam_detail, p * 0.045 + vec2(0.008, 0.004) * ocean_time * wave_speed).a;
		float fd2 = texture(foam_detail, p * 0.13 - vec2(0.013, 0.007) * ocean_time * wave_speed).a;
		fn1 *= mix(0.60, 1.45, fd1);
		fn2 *= mix(0.60, 1.45, fd2);
		float cap = smoothstep(0.70, 0.30, v_jac) * smoothstep(0.30, 0.75, fn1 * 0.55 + fn2 * 0.65);
		float shore = 1.0 - smoothstep(0.0, 3.0, thickness);
		float shore_pulse = 0.5 + 0.5 * sin(thickness * 2.4 - ocean_time * 1.5 + fn1 * 5.0);
		float shore_foam = shore * smoothstep(0.30, 0.70, fn2 * 0.7 + shore_pulse * 0.45);
		fo_col = 0.86 + 0.14 * fd1;
		foam = clamp((cap + shore_foam) * foam_amount * foam_fade, 0.0, 1.0);
	}

	// --- Phối màu cuối: nền nước phát sáng (đã trừ phần phản xạ), phần còn lại do PBR phản chiếu trời ---
	float F = 0.02 + 0.98 * pow(1.0 - ndv, 5.0);
	ALBEDO = foam_color * fo_col * foam;
	EMISSION = col * (1.0 - F) * (1.0 - foam) * (1.0 - smoothstep(1200.0, 2200.0, v_dist));
	METALLIC = 0.0;
	SPECULAR = 0.5 * (1.0 - foam);
	ROUGHNESS = mix(mix(0.045, 0.45, foam), 0.30, smoothstep(300.0, 3500.0, v_dist));
}
