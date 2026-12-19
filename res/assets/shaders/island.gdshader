shader_type spatial;
// Địa hình Đảo Vọng Hải (Echo Isle): màu đã vẽ sẵn theo đỉnh (vertex color từ GLB) + nhiễu chi tiết rẻ.
// Tối ưu: chỉ đọc 1 texture nhiễu (2 lần lấy mẫu) khi gần; xa hơn 520 m bỏ hẳn lấy mẫu, chỉ dùng vertex color.
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform float detail_scale = 0.045;
uniform float near_begin = 130.0;
uniform float near_end = 540.0;

varying vec3 v_wpos;
varying float v_dist;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_dist = length(CAMERA_POSITION_WORLD - v_wpos);
}

void fragment() {
	vec3 col = COLOR.rgb;
	float near_f = 1.0 - smoothstep(near_begin, near_end, v_dist);
	if (near_f > 0.001) {
		float n1 = texture(noise_tex, v_wpos.xz * detail_scale).r;
		float n2 = texture(noise_tex, v_wpos.xz * detail_scale * 5.6).r;
		col *= 1.0 + (n1 - 0.5) * 0.30 * near_f + (n2 - 0.5) * 0.18 * near_f * near_f;
	}
	// Bãi cát ướt sát mép nước (y thấp) tối và bóng nhẹ hơn.
	float wet = 1.0 - smoothstep(0.4, 2.6, v_wpos.y);
	col *= mix(1.0, 0.78, wet);
	ALBEDO = col;
	ROUGHNESS = mix(0.95, 0.55, wet);
	SPECULAR = 0.14;
}
