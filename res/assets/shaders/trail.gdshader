shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

// Vệt gió ở đầu cánh: dải băng mềm hai mép, mờ dần về đuôi, có sọc gió chạy dọc
varying vec4 v_color;
varying vec2 v_uv;

void vertex() {
	v_color = COLOR;
	v_uv = UV;
}

void fragment() {
	float edge = 1.0 - abs(v_uv.y * 2.0 - 1.0);
	float soft = smoothstep(0.0, 0.65, edge);
	float streak = 0.75 + 0.25 * sin(v_uv.x * 55.0 - TIME * 14.0);
	ALBEDO = v_color.rgb;
	ALPHA = v_color.a * soft * streak;
}
