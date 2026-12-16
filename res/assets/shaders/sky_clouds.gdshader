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

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.7);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = EYEDIR;
	float y = dir.y;
	vec3 sun_dir = LIGHT0_DIRECTION;

	vec3 col;
	if (y >= 0.0) {
		float t = pow(clamp(y, 0.0, 1.0), 0.5);
		col = mix(horizon_color, mid_color, smoothstep(0.0, 0.35, t));
		col = mix(col, top_color, smoothstep(0.30, 1.0, t));
	} else {
		col = mix(horizon_color, ground_color, smoothstep(0.0, 0.25, -y));
	}

	float sd = clamp(dot(dir, sun_dir), 0.0, 1.0);
	col += sun_glow_color * (pow(sd, 6.0) * 0.28 + pow(sd, 64.0) * 0.5) * LIGHT0_ENERGY;

	if (y > 0.0) {
		vec2 uv = dir.xz / (y + 0.12) * cloud_scale;
		float c = fbm(uv + vec2(3.7, 1.3));
		float d = fbm(uv * 2.3 - vec2(8.1, 4.4));
		float dens = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.28, c * 0.8 + d * 0.28);
		dens *= smoothstep(0.0, 0.16, y);
		// phía mặt trời sáng viền, phía xa tối hơn
		float lit = clamp(0.55 + 0.45 * dot(normalize(dir.xz + vec2(0.0001)), normalize(sun_dir.xz + vec2(0.0001))), 0.0, 1.0);
		float thick = smoothstep(0.35, 1.0, c);
		vec3 ccol = mix(cloud_lit, cloud_shadow, thick * 0.65 * (1.0 - lit * 0.5));
		ccol += sun_glow_color * pow(sd, 8.0) * 0.35 * (1.0 - thick);
		col = mix(col, ccol, dens * 0.92);
	}

	if (!AT_CUBEMAP_PASS) {
		float disc = smoothstep(0.99955, 0.99985, sd);
		col += vec3(1.0, 0.95, 0.82) * disc * sun_disc_energy;
	}
	COLOR = col;
}
