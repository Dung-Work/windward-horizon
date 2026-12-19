shader_type spatial;

// Địa hình đảo: màu theo độ cao + độ dốc + nhiễu chi tiết (cát, cỏ, đá, đáy biển).
// Tối ưu: đường xa (v_dist > 900 m) chỉ đọc 2 texture; các lớp nhiễu/triplanar chi tiết tự tắt theo khoảng cách.
uniform sampler2D noise_a : repeat_enable, filter_linear_mipmap;
uniform sampler2D noise_b : repeat_enable, filter_linear_mipmap;

uniform vec3 sand_color : source_color = vec3(0.86, 0.77, 0.55);
uniform vec3 wet_sand_color : source_color = vec3(0.55, 0.47, 0.32);
uniform vec3 grass_a : source_color = vec3(0.22, 0.32, 0.09);
uniform vec3 grass_b : source_color = vec3(0.37, 0.45, 0.16);
uniform vec3 dry_grass : source_color = vec3(0.55, 0.50, 0.24);
uniform vec3 rock_a : source_color = vec3(0.34, 0.32, 0.30);
uniform vec3 rock_b : source_color = vec3(0.55, 0.50, 0.43);
uniform vec3 seabed_color : source_color = vec3(0.62, 0.56, 0.40);
uniform vec3 snow_color : source_color = vec3(0.93, 0.95, 0.98);

varying vec3 v_wpos;
varying vec3 v_wnormal;
varying float v_dist;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnormal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	v_dist = length(CAMERA_POSITION_WORLD - v_wpos);
}

void fragment() {
	vec2 p = v_wpos.xz;
	float h = v_wpos.y;
	float n1 = texture(noise_a, p * 0.0035).r;
	float n2 = texture(noise_b, p * 0.022).r;
	// Shader LOD: chi tiết tần số cao tắt dần khi xa camera.
	float near_lod = 1.0 - smoothstep(360.0, 900.0, v_dist);
	float fine_lod = 1.0 - smoothstep(140.0, 420.0, v_dist);
	float slope = 1.0 - clamp(v_wnormal.y, 0.0, 1.0);

	// Lớp trung bình (tần số 0.35) chỉ đọc khi còn gần.
	float n3 = 0.5;
	if (near_lod > 0.001) {
		n3 = texture(noise_b, p * 0.35).r;
	}
	// Lớp siêu chi tiết chỉ đọc khi thật gần.
	float n4 = 0.5;
	if (fine_lod > 0.01) {
		n4 = texture(noise_a, p * 1.7).r;
	}

	// Cỏ: 2 tông xanh + mảng cỏ khô + đốm chi tiết
	vec3 grass = mix(grass_a, grass_b, smoothstep(0.30, 0.70, n2));
	grass = mix(grass, dry_grass, smoothstep(0.55, 0.85, n1) * 0.65);
	grass *= 0.80 + 0.40 * n3;
	grass *= 0.92 + 0.16 * n4;

	// Cát (bãi biển) với dải cát ướt sát mép nước
	float sand_w = 1.0 - smoothstep(1.5, 3.2, h + (n2 - 0.5) * 1.8);
	vec3 sand = mix(sand_color, wet_sand_color, 1.0 - smoothstep(-0.8, 0.9, h));
	sand *= 0.90 + 0.20 * n4;

	// Chiếu triplanar chỉ gần camera (vách đá dựng đứng không bị kéo giãn + vân địa tầng)
	float tri = 0.5;
	float tri_fine = 0.5;
	if (near_lod > 0.001) {
		vec3 tw = pow(abs(v_wnormal), vec3(4.0));
		tw /= (tw.x + tw.y + tw.z + 0.0001);
		tri = texture(noise_b, v_wpos.zy * 0.05).r * tw.x + texture(noise_b, v_wpos.xz * 0.05).r * tw.y + texture(noise_b, v_wpos.xy * 0.05).r * tw.z;
		if (fine_lod > 0.01) {
			tri_fine = texture(noise_a, v_wpos.zy * 0.9).r * tw.x + texture(noise_a, v_wpos.xz * 0.9).r * tw.y + texture(noise_a, v_wpos.xy * 0.9).r * tw.z;
		}
	}
	float strata = 0.5 + 0.5 * sin(h * 0.55 + tri * 5.0);

	// Đá: dốc đứng hoặc rất cao
	float rock_w = smoothstep(0.20, 0.42, slope + (n2 - 0.5) * 0.12) + smoothstep(48.0, 78.0, h + (n1 - 0.5) * 18.0) * 0.8;
	rock_w = clamp(rock_w, 0.0, 1.0);
	vec3 rock = mix(rock_a, rock_b, smoothstep(0.3, 0.8, tri)) * (0.78 + 0.22 * strata) * (0.85 + 0.3 * tri_fine);

	// Tuyết trên đỉnh cao
	float snow_w = smoothstep(82.0, 96.0, h + (n2 - 0.5) * 14.0) * (1.0 - smoothstep(0.35, 0.6, slope));

	vec3 col = mix(grass, sand, sand_w);
	col = mix(col, rock, rock_w);
	col = mix(col, snow_color, snow_w);

	// Đáy biển (nhìn xuyên qua nước nông)
	float sea_w = smoothstep(-0.6, -1.6, h);
	col = mix(col, seabed_color * (0.8 + 0.3 * n3), sea_w);

	ALBEDO = col;
	ROUGHNESS = mix(0.95, 0.72, snow_w);
	SPECULAR = 0.15;
}
