shader_type spatial;
render_mode cull_back;

// Shader vật thể đảo (cây, chi tiết, nhà/props) tích hợp animation "chồi từ dưới đất lên" theo đường cong
// chạy hoàn toàn trên GPU (vertex shader) => gần như 0 ms CPU, thay cho pop-in đột ngột của LOD.
uniform float fade_end = 1500.0;
uniform float fade_band = 140.0;
uniform float rise_height = 18.0;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.88;
uniform float specular_val : hint_range(0.0, 1.0) = 0.15;

varying float v_vis;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = length(CAMERA_POSITION_WORLD - wpos);
	// t = 0 ở ngoài khoảng fade_end (chìm dưới đất), t = 1 khi vào trong fade_end - fade_band (mọc lên đầy đủ).
	float t = clamp((fade_end - dist) / max(fade_band, 1.0), 0.0, 1.0);
	// Đường cong easeOutBack nhẹ để vật thể nảy mượt lên khỏi mặt đất.
	float s = 1.15;
	float tm1 = t - 1.0;
	float curve = 1.0 + (s + 1.0) * tm1 * tm1 * tm1 + s * tm1 * tm1;
	curve = clamp(curve, 0.0, 1.12);
	float sink = (1.0 - min(curve, 1.0)) * rise_height;
	VERTEX.y -= sink;
	v_vis = smoothstep(0.0, 0.35, t);
}

void fragment() {
	if (v_vis < 0.02) {
		discard;
	}
	ALBEDO = COLOR.rgb;
	ROUGHNESS = roughness_val;
	SPECULAR = specular_val;
}
