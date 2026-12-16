shader_type spatial;
render_mode cull_disabled, specular_disabled;

// Cỏ stylized: mỗi bụi là vài lá tam giác, lay theo gió, nhỏ dần rồi biến mất ở xa
uniform vec3 color_base : source_color = vec3(0.10, 0.26, 0.06);
uniform vec3 color_tip : source_color = vec3(0.46, 0.68, 0.22);
uniform float wind_strength = 0.42;
uniform float wind_speed = 1.6;
uniform float fade_start = 120.0;
uniform float fade_end = 210.0;

varying float v_h;

void vertex() {
	v_h = UV.y;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = length(CAMERA_POSITION_WORLD - wp);
	float fade = 1.0 - smoothstep(fade_start, fade_end, d);
	float gust = sin(TIME * wind_speed + wp.x * 0.11 + wp.z * 0.07) * 0.65 + sin(TIME * wind_speed * 2.3 + wp.x * 0.5 + wp.z * 0.4) * 0.35;
	vec3 sway = vec3(gust, 0.0, gust * 0.5) * wind_strength * v_h * v_h;
	VERTEX = (VERTEX + (inverse(mat3(MODEL_MATRIX)) * sway)) * fade;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.8));
}

void fragment() {
	vec3 c = mix(color_base, color_tip, v_h) * COLOR.rgb;
	ALBEDO = c;
	ROUGHNESS = 0.9;
	BACKLIGHT = c * 0.35;
}
