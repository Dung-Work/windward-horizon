shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;
// Viền toon "inverted hull" đẩy theo 3D view-space normal,

// tự thu nhỏ và mờ dần khi zoom xa để không che lấp các chi tiết mỏng của máy bay.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform vec3 outline_tint : source_color = vec3(0.12, 0.10, 0.20);
uniform float width_px : hint_range(0.0, 8.0) = 2.0;
uniform float max_world_width : hint_range(0.001, 0.05) = 0.025;
uniform float fade_start = 18.0;
uniform float fade_end = 38.0;

void vertex() {

	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);

	vec3 view_norm = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);

	float dist = max(-view_pos.z, 0.1);

	float k = 1.0 - smoothstep(fade_start, fade_end, dist);

	float px_to_world = (width_px * 2.0 / VIEWPORT_SIZE.y) * dist / PROJECTION_MATRIX[1][1];

	float offset = min(px_to_world, max_world_width) * k;

	view_pos.xyz += view_norm * offset;

	// Lùi nhẹ theo trục Z trong view-space để tránh z-fighting / đè lên bề mặt mỏng

	view_pos.z -= 0.003 * k;

	POSITION = PROJECTION_MATRIX * view_pos;

}
void fragment() {

	vec3 c = texture(albedo_tex, UV).rgb * albedo_color.rgb;

	ALBEDO = c * outline_tint;

}
