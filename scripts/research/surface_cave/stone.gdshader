shader_type spatial;
render_mode cull_disabled;
varying vec3 pos;
varying vec3 slope;

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec3 d = vec3(1, 0, 0);
	return mix(mix(mix(hash(cell), hash(cell + d), f.x),
		mix(hash(cell + d.yxz), hash(cell + d.xxy), f.x), f.y),
		mix(mix(hash(cell + d.yzx), hash(cell + d.xyx), f.x),
		mix(hash(cell + d.yxx), hash(cell + vec3(1)), f.x), f.y), f.z);
}

void vertex() {
	pos = VERTEX;
	slope = NORMAL;
}

void fragment() {
	float broad = noise3(pos * 0.85);
	float grain = noise3(pos * 5.0);
	float fine = noise3(pos * 33.0);
	float layer = pos.y + pos.x * 0.19 + 0.36 * broad + grain * 0.09;
	float strata = smoothstep(0.17, 0.85, sin(layer * 6.5));
	float sunlit = smoothstep(-0.6, 0.45, pos.y + 0.4) * max(
		smoothstep(3.2, 6.1, pos.z), max(smoothstep(3.5, 6.8, abs(pos.x)), smoothstep(4.2, 6.8, pos.y)));
	float grass = smoothstep(0.61, 0.89, slope.y + (broad - 0.5) * 0.38) * sunlit;
	float trail = 1.0 - smoothstep(1.5, 2.7, abs(pos.x + 0.45 * sin(pos.z)) + broad);
	vec3 rock = mix(vec3(0.095, 0.082, 0.079), vec3(0.44, 0.295, 0.18), broad);
	rock *= 0.83 + 0.19 * strata + 0.07 * sin(layer * 35.0);
	vec3 ground = mix(vec3(0.12, 0.155, 0.052), vec3(0.31, 0.35, 0.092), broad);
	ground = mix(ground, vec3(0.36, 0.24, 0.14), trail * smoothstep(2.0, 5.0, pos.z) * (1.0 - smoothstep(14.0, 18.0, pos.z)));
	vec3 albedo = mix(rock, ground, grass) * (0.58 + 0.58 * grain + 0.37 * fine);
	float vein = 1.0 - smoothstep(0.01, 0.09, abs(sin(1.8 * layer + pos.z * 0.55)));
	albedo = mix(albedo, vec3(0.56, 0.42, 0.265), vein * broad * 0.58 * (1.0 - grass));
	ALBEDO = albedo * mix(0.75, 1.0, sunlit);
	ROUGHNESS = 0.96;
	NORMAL = normalize(mix(NORMAL, normalize(cross(dFdx(VERTEX), dFdy(VERTEX))), 0.23));
}
