shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

// ===== Đại dương v2 =====
// - 8 sóng Gerstner (phân tán sóng nước sâu), sóng nhỏ tự tắt theo khoảng cách để không răng cưa
// - Pháp tuyến chi tiết từ 2 normal map cuộn ngược chiều
// - Màu nước theo độ sâu thật (depth texture): ven đảo xanh ngọc, ngoài khơi xanh thẫm
// - Khúc xạ nhẹ, tán xạ dưới bề mặt (SSS) ở đỉnh sóng, bọt trắng theo Jacobian + bọt ven bờ
// - Phản chiếu bầu trời/mặt trời qua PBR (Fresnel + roughness thấp)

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
uniform vec3 sun_dir = vec3(0.45, 0.5, 0.74);

uniform sampler2D normal_a : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_b : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D foam_tex : repeat_enable, filter_linear_mipmap;
// Chi tiết bọt từ boujie_water_shader (MIT, Chrisknyfe) — foam_2.png.
uniform sampler2D foam_detail : repeat_enable, filter_linear_mipmap;
uniform float ocean_time = 0.0;          // do OceanWave.gd cập nhật (dừng khi pause, khớp với CPU)
uniform float detail_layers = 2.0;       // 1 = chỉ 1 lớp normal map
uniform int wave_count = 8;              // vòng clipmap xa dùng ít sóng Gerstner hơn
#ifndef OCEAN_LITE
// Hai sampler này chỉ tồn tại trên biến thể FULL (vòng gần nhất ở preset Cao/Cực cao).
// Vòng xa dùng biến thể LITE, không đọc screen/depth => không copy framebuffer mỗi frame.
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
#endif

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
		if (i >= wave_count) {
			break;
		}
		float wl = WAVES[i].x;
		float k = 6.2831853 / wl;
		float fade = 1.0 - smoothstep(wl * 4.0, wl * 12.0, dist);   // sóng ngắn biến mất khi ở xa
		float amp = WAVES[i].y * wave_scale * fade / k;               // biên độ (m)
		float a = radians(WAVES[i].z);
		vec2 d = vec2(base.x * cos(a) - base.y * sin(a), base.x * sin(a) + base.y * cos(a));
		float w = sqrt(9.81 * k) * WAVES[i].w * wave_speed;           // ω = sqrt(g k)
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

#ifndef OCEAN_LITE
float linear_depth_at(vec2 uv, mat4 inv_proj) {
	float d = texture(depth_tex, uv).r;
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, d, 1.0);
	v.xyz /= v.w;
	return -v.z;
}
#endif

void fragment() {
	vec3 Ng = normalize(v_wnormal);
	vec2 p = v_wpos.xz;
	float near_f = 1.0 - smoothstep(250.0, 2400.0, v_dist);

	// --- Pháp tuyến chi tiết (2 lớp cuộn ngược chiều) ---
	vec3 na = texture(normal_a, p * 0.040 + vec2(0.020, 0.012) * ocean_time * wave_speed).xyz * 2.0 - 1.0;
	vec2 bump = na.xy * 0.75;
#ifndef OCEAN_LITE
	if (detail_layers > 1.5) {
		vec3 nb = texture(normal_b, p * 0.155 + vec2(-0.034, 0.021) * ocean_time * wave_speed).xyz * 2.0 - 1.0;
		bump += nb.xy * 0.5;
	}
#endif
	bump *= normal_strength * near_f;
	vec3 N = normalize(Ng + vec3(bump.x, 0.0, bump.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(N, 0.0)).xyz);

	vec3 V = normalize(CAMERA_POSITION_WORLD - v_wpos);
	vec3 L = normalize(sun_dir);
	float ndv = clamp(dot(N, V), 0.0, 1.0);

#ifdef OCEAN_LITE
	// Biến thể nhẹ: không đọc screen/depth texture (tiết kiệm 1 lần copy màn hình mỗi frame)
	float thickness = 200.0;
	vec3 bg = deep_color;
#else
	// --- Độ sâu cột nước dọc theo tia nhìn ---
	float surf_depth = -VERTEX.z;
	float thickness = max(linear_depth_at(SCREEN_UV, INV_PROJECTION_MATRIX) - surf_depth, 0.0);

	// --- Khúc xạ: lệch UV, bỏ qua nếu mẫu rơi vào vật nằm trước mặt nước ---
	vec2 ruv = SCREEN_UV + bump * 0.05 * clamp(thickness / 6.0, 0.0, 1.0);
	if (linear_depth_at(ruv, INV_PROJECTION_MATRIX) < surf_depth) {
		ruv = SCREEN_UV;
	}
	vec3 bg = textureLod(screen_tex, ruv, 0.0).rgb;
#endif

	// --- Hấp thụ ánh sáng theo độ sâu (Beer-Lambert) ---
	float t_abs = 1.0 - exp(-thickness * absorb);
	vec3 tint = mix(shallow_color, deep_color, clamp(thickness / depth_fade, 0.0, 1.0));
	vec3 col = mix(bg * mix(vec3(1.0), shallow_color * 1.7, t_abs * 0.55), tint, t_abs);

	// --- Tán xạ dưới bề mặt: đỉnh sóng sáng lên khi nhìn ngược nắng ---
	float sss = pow(clamp(dot(-V, L) * 0.5 + 0.5, 0.0, 1.0), 3.0);
	float crest = smoothstep(-0.2, 1.4, v_height / max(wave_scale, 0.2));
	col += scatter_color * sss * crest * 0.75 * near_f;
	col = mix(col, scatter_color * 0.3, clamp(crest * 0.18, 0.0, 0.2) * near_f);

	// --- Bọt: đỉnh sóng nhọn (Jacobian nhỏ) + bọt ven bờ ---
	// Bọt sóng tắt dần ở xa; vòng ngoài (LITE) không có bọt ven bờ vì không đọc depth.
	float foam_fade = 1.0 - smoothstep(350.0, 2400.0, v_dist);
	#ifdef OCEAN_LITE
	foam_fade *= 1.0 - smoothstep(700.0, 1800.0, v_dist);
	#endif
	// Ngoài tầm bọt: bỏ luôn 4 lần đọc texture bọt (phần lớn màn hình là nước xa).
	float fo_col = 1.0;
	float foam = 0.0;
	if (foam_fade > 0.001) {
		float fn1 = texture(foam_tex, p * 0.055 + vec2(0.010, 0.0) * ocean_time).r;
		float fn2 = texture(foam_tex, p * 0.21 - vec2(0.0, 0.025) * ocean_time).r;
		// Lớp bọt chi tiết (alpha) cuộn ngược chiều: làm bọt đỉnh sóng và bọt ven bờ có vân sợi rõ hơn.
		float fd1 = texture(foam_detail, p * 0.045 + vec2(0.008, 0.004) * ocean_time * wave_speed).a;
		float fd2 = texture(foam_detail, p * 0.13 - vec2(0.013, 0.007) * ocean_time * wave_speed).a;
		fn1 *= mix(0.60, 1.45, fd1);
		fn2 *= mix(0.60, 1.45, fd2);
		float cap = smoothstep(0.70, 0.30, v_jac) * smoothstep(0.30, 0.75, fn1 * 0.55 + fn2 * 0.65);
		float shore = 1.0 - smoothstep(0.0, 3.0, thickness);
		float shore_pulse = 0.5 + 0.5 * sin(thickness * 2.4 - ocean_time * 1.5 + fn1 * 5.0);
		float shore_foam = shore * smoothstep(0.30, 0.70, fn2 * 0.7 + shore_pulse * 0.45);
		fo_col = 0.86 + 0.14 * fd1;
		foam = clamp((cap * foam_amount + shore_foam) * foam_fade, 0.0, 1.0);
	}

	// --- Phối màu cuối: nền nước phát sáng (đã trừ phần phản xạ), phần còn lại do PBR phản chiếu trời ---
	float F = 0.02 + 0.98 * pow(1.0 - ndv, 5.0);
	ALBEDO = foam_color * fo_col * foam;
	EMISSION = col * (1.0 - F) * (1.0 - foam);
	METALLIC = 0.0;
	SPECULAR = 0.5 * (1.0 - foam);
	ROUGHNESS = mix(mix(0.045, 0.45, foam), 0.30, smoothstep(300.0, 3500.0, v_dist));
}
