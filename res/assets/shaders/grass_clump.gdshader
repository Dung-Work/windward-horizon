shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;

// Shader bụi cỏ Crossed Quads siêu nhẹ:
// • Alpha-scissor cắt dáng bụi cỏ (không cần sort trong suốt).
// • Gió nhẹ ở phần ngọn (UV.y càng nhỏ = càng gần đỉnh bụi).
// • Thu nhỏ dần mượt mà theo khoảng cách (vertex shader) => tan vào màu nền đảo, không pop-in.
uniform sampler2D clump_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 root_color : source_color = vec3(0.24, 0.37, 0.11);
uniform vec3 tip_color : source_color = vec3(0.46, 0.60, 0.21);
uniform float wind_strength : hint_range(0.0, 1.5) = 0.35;
uniform vec2 wind_dir = vec2(0.82, 0.57);
uniform float fade_start = 110.0;
uniform float fade_end = 240.0;

varying float v_tip;

void vertex() {
	// UV.y = 0 ở đỉnh bụi, 1 ở gốc bụi.
	float tip = 1.0 - UV.y;
	v_tip = tip;
	vec3 wpos = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float dist = length(CAMERA_POSITION_WORLD - wpos);
	// Thu nhỏ dần theo đường cong mượt khi ra xa.
	float vis = 1.0 - smoothstep(fade_start, fade_end, dist);
	VERTEX *= vis;
	// Đung đưa nhẹ theo gió ở phần ngọn (rất rẻ, chỉ 1 phép sin).
	if (vis > 0.02) {
		float phase = TIME * (1.4 + wind_strength * 1.2) + wpos.x * 0.07 + wpos.z * 0.05;
		float sway = sin(phase) * wind_strength * 0.45 * tip * tip * vis;
		vec2 wd = normalize(wind_dir);
		VERTEX.x += wd.x * sway;
		VERTEX.z += wd.y * sway;
	}
}

void fragment() {
	vec4 tex = texture(clump_tex, UV);
	if (tex.a < 0.45) {
		discard;
	}
	vec3 col = mix(root_color, tip_color, smoothstep(0.0, 1.0, v_tip)) * tex.rgb;
	ALBEDO = col;
	ROUGHNESS = 0.9;
	SPECULAR = 0.05;
}
