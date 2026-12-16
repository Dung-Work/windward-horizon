shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

// Kính / cánh quạt mờ kiểu hoạt hình: Fresnel + vệt sáng chéo theo màn hình.
// glass_amount = 1: kính ; 0: chỉ dùng alpha của texture (đĩa quay mờ của cánh quạt)
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(0.55, 0.75, 0.88, 1.0);
uniform float alpha_mul : hint_range(0.0, 1.0) = 1.0;
uniform float glass_amount : hint_range(0.0, 1.0) = 1.0;
uniform float fresnel_power : hint_range(0.5, 8.0) = 3.0;

void fragment() {
	vec4 t = texture(albedo_tex, UV);
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fres = pow(1.0 - ndv, fresnel_power);
	float s = fract((SCREEN_UV.x + SCREEN_UV.y * 0.55) * 2.6);
	float streak = smoothstep(0.0, 0.05, s) * (1.0 - smoothstep(0.13, 0.18, s));
	vec3 c = t.rgb * albedo_color.rgb;
	ALBEDO = mix(c, vec3(1.0), streak * 0.5 * glass_amount);
	float glass_a = clamp(0.20 + fres * 0.55 + streak * 0.30, 0.0, 0.92) * albedo_color.a;
	ALPHA = mix(t.a * albedo_color.a, glass_a, glass_amount) * alpha_mul;
	ROUGHNESS = 0.06;
	SPECULAR = 0.6 * glass_amount;
	METALLIC = 0.0;
}
