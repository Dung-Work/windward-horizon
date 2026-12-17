shader_type sky;

// Bầu trời: gradient nhiều tầng, mặt trời + quầng sáng, mây tầng thấp (tĩnh, không dùng TIME để radiance chỉ render một lần)
uniform vec3 top_color : source_color = vec3(0.10, 0.28, 0.66);
uniform vec3 mid_color : source_color = vec3(0.32, 0.58, 0.88);
uniform vec3 horizon_color : source_color = vec3(0.74, 0.86, 0.95);
uniform vec3 ground_color : source_color = vec3(0.30, 0.42, 0.55);
uniform vec3 sun_glow_color : source_color = vec3(1.0, 0.80, 0.52);
uniform vec3 cloud_lit : source_color = vec3(1.0, 0.98, 0.95);
uniform vec3 cloud_shadow : source_color = vec3(0.52, 0.60, 0.72);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.52;
uniform float cloud_scale = 1.6;
uniform float sun_disc_energy = 6.0;
uniform float aurora = 0.0;
uniform float overcast = 0.0;
uniform float drift = 0.0;
uniform sampler2D cloud_noise : repeat_enable, filter_linear_mipmap;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void sky() {
	vec3 dir = EYEDIR;
	float y = dir.y;
	float sd = clamp(dot(dir, LIGHT0_DIRECTION), 0.0, 1.0);
	float t = sqrt(clamp(y, 0.0, 1.0));
	vec3 col = mix(horizon_color, mid_color, smoothstep(0.0, 0.45, t));
	col = mix(col, top_color, smoothstep(0.35, 1.0, t));
	col = mix(col, ground_color, smoothstep(0.0, 0.25, -y));
	col += sun_glow_color * (pow(sd, 8.0) * 0.2 + pow(sd, 96.0) * 0.5) * (1.0 - overcast);
	if (y > 0.0) {
		vec2 uv = dir.xz / (y + 0.18) * 0.22 + vec2(drift, drift * 0.4);
		float n = texture(cloud_noise, uv).r * 0.7 + texture(cloud_noise, uv * 2.7 + vec2(drift)).r * 0.3;
		float edge = mix(0.72, 0.2, cloud_cover);
		float dens = mix(smoothstep(edge, edge + 0.18, n), 1.0, overcast);
		vec3 ccol = mix(cloud_lit, cloud_shadow, smoothstep(edge + 0.05, edge + 0.35, n));
		ccol = mix(ccol, cloud_shadow * (0.6 + 0.5 * (1.0 - n)), overcast);
		col = mix(col, ccol, dens * smoothstep(0.0, 0.14, y));
		float clear = 1.0 - dens;
		col += vec3(step(0.9975, hash31(floor(dir * 260.0)))) * aurora * clear * smoothstep(0.05, 0.3, y);
		float wave = sin(dir.x * 6.0 + texture(cloud_noise, dir.xz * 0.6).r * 9.0);
		float band = pow(max(wave, 0.0), 4.0) * smoothstep(0.12, 0.4, y) * (1.0 - smoothstep(0.55, 0.9, y));
		col += mix(vec3(0.1, 0.8, 0.45), vec3(0.45, 0.2, 0.8), y) * band * aurora * clear * 0.5;
	}
	if (!AT_CUBEMAP_PASS) {
		col += vec3(1.0, 0.95, 0.82) * smoothstep(0.99955, 0.99985, sd) * sun_disc_energy * (1.0 - overcast);
	}
	COLOR = col;
}
