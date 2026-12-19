shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

// Chùm sáng hải đăng kiểu "gian lận thông minh" (AAA/Rockstar):
// • Fresnel cực mềm để mất hẳn viền hình học sắc cạnh của nón.
// • Texture nhiễu cuộn chậm dọc tia sáng tạo cảm giác bụi/hơi sương biển trôi qua.
// • Chỉ bật vào ban đêm hoặc sương mù/bão (beam_on = 0 -> tắt hẳn).
uniform vec3 beam_color : source_color = vec3(1.0, 0.90, 0.56);
uniform float intensity : hint_range(0.0, 2.0) = 0.34;
uniform float beam_on : hint_range(0.0, 1.0) = 0.0;
uniform float beam_length = 247.0; // 38.0 * SCALE (6.5)
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;

varying float v_along;
varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
	v_along = clamp(abs(VERTEX.x) / max(beam_length, 1.0), 0.0, 1.0);
}

void fragment() {
	// Càng nhìn xuyên tâm nón càng sáng, càng gần mép ngoài càng mờ tan về 0.
	float fres = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 2.2);
	// Sáng nhất gần lồng đèn, mờ dần về 0 ở mũi xa.
	float len_fade = smoothstep(1.0, 0.06, v_along);
	len_fade *= len_fade;
	float near_fade = smoothstep(0.0, 0.05, v_along);
	// Hiệu ứng hơi sương/bụi biển trôi dọc chùm sáng (chỉ 1 lần đọc texture).
	vec2 nuv = vec2(v_along * 2.4 - TIME * 0.06, atan(v_local.y, v_local.z) * 0.32 + TIME * 0.02);
	float mist = mix(0.76, 1.18, texture(noise_tex, nuv).r);
	float alpha = fres * len_fade * near_fade * mist * intensity * beam_on;
	ALBEDO = beam_color * alpha;
	ALPHA = alpha;
}
