shader_type sky;

// Bầu trời: gradient nhiều tầng, mặt trời + quầng sáng, mây tầng thấp và mây cumulus thể tích.
// Phần mây cumulus lấy cảm hứng và công thức từ Sky3D (MIT, TokisanGames):
//   https://github.com/TokisanGames/Sky3D  (shader/SkyRender.gdshaderinc, noiseClouds.png)
// Bản rút gọn: dùng 2 lát noise 2D thay cho noise 3D (chế độ LQ của Sky3D), 0–8 bước raymarch.
// cloud_steps = 0: mây phẳng cũ (nhẹ nhất); 4/6/8: cumulus thể tích (Vừa/Cao/Cực cao).
// Không dùng TIME để radiance chỉ render lại khi thông số đổi.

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
uniform sampler2D cumulus_noise : repeat_enable, filter_linear_mipmap;

// ----- Sky3D cumulus (rút gọn) -----
uniform int cloud_steps = 4;
uniform float cumulus_coverage : hint_range(0.0, 1.0) = 0.55;
uniform float cumulus_thickness = 0.0243;
uniform float cumulus_size = 0.5;
uniform float cumulus_noise_freq = 2.7;
uniform float cumulus_absorption = 2.0;
uniform float cumulus_intensity = 1.0;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// Ghép 2 lát noise 2D thành noise 3D rẻ tiền (giống Sky3D khi cumulus_hq_noise = false).
float cumulus_noise_at(vec3 p) {
	vec3 pos = vec3(p * 0.01);
	pos.z *= 256.0;
	vec2 offset = vec2(0.317, 0.123);
	vec4 uv = vec4(0.0);
	uv.xy = pos.xy + offset * floor(pos.z);
	uv.zw = uv.xy + offset;
	float x1 = textureLod(cumulus_noise, uv.xy, 0.0).r;
	float x2 = textureLod(cumulus_noise, uv.zw, 0.0).r;
	return mix(x1, x2, fract(pos.z));
}

float cumulus_fbm(vec3 p, float l) {
	float ret = 0.51749673 * cumulus_noise_at(p);
	p *= l;
	ret += 0.25584929 * cumulus_noise_at(p);
	p *= l;
	ret += 0.12527603 * cumulus_noise_at(p);
	p *= l;
	ret += 0.06255931 * cumulus_noise_at(p);
	return ret;
}

float cumulus_density(vec3 p, vec3 wind, float t) {
	vec3 pos = p * 0.0212242 - wind;
	float dens = cumulus_fbm(pos, cumulus_noise_freq);
	dens += dens;
	float cov = 1.0 - cumulus_coverage;
	cov = smoothstep(0.0, cov * 3.5 + t, dens);
	dens *= cov;
	dens = clamp((dens - (1.0 - cov)) / max(cov, 0.0001), 0.0, 1.0);
	return clamp(dens, 0.0, 1.0);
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
	float sun_vis = 1.0;
	if (y > 0.0) {
		float clear = 1.0;
		if (cloud_steps > 0) {
			// Cầu mây bán kính 500 m, tâm cao 450 m (như Sky3D); tia chỉ cắt cầu khi y > 0.
			vec3 ro = vec3(0.0, 450.0, 0.0);
			float b = 2.0 * dot(ro, dir);
			float c = dot(ro, ro) - 250000.0;
			float tt = max(0.5 * (-b + sqrt(max(b * b - 4.0 * c, 0.0))), 0.001);
			vec3 n = ro + tt * dir;
			int steps = cloud_steps;
			float march_step = 100.0 * cumulus_thickness / float(steps);
			float ry = max(y, 0.0001);
			vec3 dir_step = dir / ry * march_step;
			vec3 pos = n * cumulus_size;
			vec3 wind = vec3(drift * 90.0, 0.0, drift * 55.0);
			float trans = 1.0;
			float acc = 0.0;
			float alpha = 0.0;
			for (int i = 0; i < steps; i++) {
				float h = float(i) / float(steps);
				float dens = cumulus_density(pos, wind, h);
				float sh = exp(-cumulus_absorption * dens * march_step);
				trans *= sh;
				acc += trans * exp(h) * 0.571428571 * dens * march_step;
				alpha += (1.0 - sh) * (1.0 - alpha);
				pos += dir_step;
			}
			float a = clamp(alpha * smoothstep(0.0, 0.07, y), 0.0, 1.0);
			vec3 ccol = mix(cloud_shadow, cloud_lit, clamp(acc / max(alpha, 0.001) * cumulus_intensity, 0.0, 1.0));
			ccol *= 0.88 + 0.28 * sd;
			ccol = mix(ccol, cloud_shadow * 0.96, overcast * 0.55);
			col = mix(col, ccol, a);
			sun_vis = 1.0 - a * 0.9;
			clear = 1.0 - a;
		} else {
			vec2 uv = dir.xz / (y + 0.18) * 0.22 + vec2(drift, drift * 0.4);
			float n = texture(cloud_noise, uv).r * 0.7 + texture(cloud_noise, uv * 2.7 + vec2(drift)).r * 0.3;
			float edge = mix(0.72, 0.2, cloud_cover);
			float dens = mix(smoothstep(edge, edge + 0.18, n), 1.0, overcast);
			vec3 ccol = mix(cloud_lit, cloud_shadow, smoothstep(edge + 0.05, edge + 0.35, n));
			ccol = mix(ccol, cloud_shadow * (0.6 + 0.5 * (1.0 - n)), overcast);
			col = mix(col, ccol, dens * smoothstep(0.0, 0.14, y));
			clear = 1.0 - dens;
			sun_vis = 1.0 - dens * 0.9;
		}
		// Sao và cực quang chỉ hiện ở chỗ trời quang.
		col += vec3(step(0.9975, hash31(floor(dir * 260.0)))) * aurora * clear * smoothstep(0.05, 0.3, y);
		float wave = sin(dir.x * 6.0 + texture(cloud_noise, dir.xz * 0.6).r * 9.0);
		float band = pow(max(wave, 0.0), 4.0) * smoothstep(0.12, 0.4, y) * (1.0 - smoothstep(0.55, 0.9, y));
		col += mix(vec3(0.1, 0.8, 0.45), vec3(0.45, 0.2, 0.8), y) * band * aurora * clear * 0.5;
	}
	if (!AT_CUBEMAP_PASS) {
		col += vec3(1.0, 0.95, 0.82) * smoothstep(0.99955, 0.99985, sd) * sun_disc_energy * (1.0 - overcast) * sun_vis;
	}
	COLOR = col;
}
