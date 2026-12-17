shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, world_vertex_coords;
// Texture cỏ: SimpleGrassTextured (MIT, IcterusGames)
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 wind = vec2(3.0, 2.0);   // m/s
uniform float radius = 100.0;
uniform vec3 plane_pos = vec3(0.0, -999.0, 0.0);
instance uniform vec3 tint : source_color = vec3(1.0);

void vertex() {
	float w = 1.0 - UV.y;
	float speed = length(wind);
	vec2 dir = wind / max(speed, 0.001);
	float wave = sin(dot(VERTEX.xz, dir) * 0.16 - TIME * (1.6 + speed * 0.12));
	float flutter = sin(TIME * (3.0 + speed * 0.3) + VERTEX.x * 1.7 + VERTEX.z * 1.3);
	float amp = 0.07 + min(speed, 20.0) * 0.022;   // luôn có chuyển động tối thiểu
	VERTEX.xz += dir * (wave * 0.8 + 0.5 + flutter * 0.25) * amp * w;
	// gió cánh quạt khi máy bay ở thấp
	vec3 d = VERTEX - plane_pos;
	float wash = (1.0 - smoothstep(3.0, 14.0, length(d))) * w;
	VERTEX.xz += normalize(d.xz + 0.001) * wash * (0.7 + 0.2 * flutter);
	float fade = smoothstep(radius * 0.7, radius, distance(VERTEX.xz, CAMERA_POSITION_WORLD.xz));
	VERTEX.y -= w * fade * 1.4;
}

void fragment() {
	vec4 c = texture(tex, UV);
	ALBEDO = c.rgb * tint * mix(0.55, 1.15, 1.0 - UV.y);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	BACKLIGHT = ALBEDO * 0.25;
}
