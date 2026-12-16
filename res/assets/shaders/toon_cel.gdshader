shader_type spatial;
render_mode cull_back;

// =====================================================================
//  Toon "anime AAA" (phong cách Genshin Impact / Zelda BotW) - rẻ cho GPU:
//   • 1 lần lấy texture, toàn bộ ramp là phép toán (không đọc ramp texture)
//   • Bóng 2 tầng: bóng thường + bóng sâu, tông màu bị đẩy hue (lạnh/tím) thay vì chỉ tối đi
//   • Dải "terminator" ấm ở biên sáng/tối (hiệu ứng da/sơn thấu sáng đặc trưng của anime)
//   • Specular đốm cứng + vệt Fresnel sheen cho kim loại/sơn bóng
//   • Rim light chỉ xuất hiện ở phía hứng sáng
//   • Bóng đổ shadow-map được "bẻ cứng" để ăn khớp với đường biên toon
//  Viền (outline) là pass riêng: toon_outline.gdshader (gắn qua next_pass).
// =====================================================================

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float saturation : hint_range(0.5, 1.8) = 1.18;
uniform float exposure : hint_range(0.3, 1.5) = 0.80;

group_uniforms shadows;
uniform vec3 shadow_tint : source_color = vec3(0.56, 0.58, 0.88);
uniform vec3 deep_shadow_tint : source_color = vec3(0.34, 0.35, 0.62);
uniform float shadow_threshold : hint_range(-1.0, 1.0) = 0.10;
uniform float deep_threshold : hint_range(-1.0, 1.0) = -0.32;
uniform float edge_softness : hint_range(0.001, 0.3) = 0.025;
uniform vec3 terminator_color : source_color = vec3(1.0, 0.50, 0.32);
uniform float terminator_width : hint_range(0.01, 0.4) = 0.10;
uniform float terminator_strength : hint_range(0.0, 1.0) = 0.22;
uniform float ambient_boost : hint_range(0.0, 1.0) = 0.10;

group_uniforms highlights;
uniform vec3 spec_color : source_color = vec3(1.0, 0.97, 0.90);
uniform float spec_size : hint_range(0.001, 0.4) = 0.045;
uniform float spec_strength : hint_range(0.0, 2.0) = 0.40;
uniform float sheen_strength : hint_range(0.0, 1.0) = 0.12;
uniform vec3 rim_color : source_color = vec3(0.85, 0.93, 1.0);
uniform float rim_power : hint_range(0.5, 8.0) = 3.0;
uniform float rim_threshold : hint_range(0.0, 1.0) = 0.35;
uniform float rim_strength : hint_range(0.0, 2.0) = 0.45;

void fragment() {
	vec4 t = texture(albedo_tex, UV);
	vec3 c = t.rgb * albedo_color.rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(l), c, saturation);
	c *= exposure;
	ALBEDO = c;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	EMISSION = c * ambient_boost;
}

void light() {
	vec3 N = normalize(NORMAL);
	float ndl = dot(N, LIGHT);
	// shadow-map -> biên cứng (không bị viền mờ xám của PCF)
	float att = smoothstep(0.12, 0.60, ATTENUATION);

	float lit = smoothstep(shadow_threshold - edge_softness, shadow_threshold + edge_softness, ndl) * att;
	float deep = smoothstep(deep_threshold - edge_softness, deep_threshold + edge_softness, ndl);
	vec3 shade = mix(deep_shadow_tint, shadow_tint, deep);
	vec3 col = mix(shade, vec3(1.0), lit);

	// dải ấm ở ranh giới sáng/tối
	float band = 1.0 - smoothstep(0.0, terminator_width, abs(ndl - shadow_threshold));
	col += terminator_color * band * terminator_strength * att;

	DIFFUSE_LIGHT += col * LIGHT_COLOR * (1.0 / PI);

	// specular đốm cứng
	vec3 V = normalize(VIEW);
	vec3 H = normalize(LIGHT + V);
	float nh = max(dot(N, H), 0.0);
	float spec = smoothstep(1.0 - spec_size, 1.0 - spec_size + 0.015, nh) * step(0.0, ndl) * att;
	// vệt sheen rộng, mờ (sơn bóng / kim loại)
	float sheen = pow(nh, 14.0) * sheen_strength * lit;
	SPECULAR_LIGHT += spec_color * LIGHT_COLOR * (spec * spec_strength + sheen) * (1.0 / PI) * 2.0;

	// rim chỉ phía hứng sáng
	float ndv = clamp(dot(N, V), 0.0, 1.0);
	float rim = smoothstep(rim_threshold, rim_threshold + 0.10, pow(1.0 - ndv, rim_power));
	rim *= clamp(ndl * 0.6 + 0.55, 0.0, 1.0) * (0.35 + 0.65 * att);
	SPECULAR_LIGHT += rim_color * rim * rim_strength * LIGHT_COLOR * (1.0 / PI);
}
