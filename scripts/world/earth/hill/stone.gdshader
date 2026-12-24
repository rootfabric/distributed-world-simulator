shader_type spatial;
render_mode cull_disabled;
uniform bool lunar = false;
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
	grass *= 1.0 - smoothstep(0.02, 0.31, COLOR.a);
	float snow = smoothstep(0.47, 0.76, min(COLOR.r, COLOR.b)) * (1.0 - smoothstep(0.5, 0.7, COLOR.a));
	float ore = smoothstep(0.60, 0.93, COLOR.a);
	float crystal = smoothstep(0.53, 0.72, 0.45 * grain + 0.55 * fine);
	vec3 rock = COLOR.rgb * (0.55 + 0.92 * broad);
	rock *= 0.83 + 0.19 * strata + 0.07 * sin(layer * 35.0);
	vec3 ground = mix(vec3(0.12, 0.155, 0.052), vec3(0.31, 0.35, 0.092), broad);
	ground = mix(ground, vec3(0.36, 0.24, 0.14), trail * smoothstep(2.0, 5.0, pos.z) * (1.0 - smoothstep(14.0, 18.0, pos.z)));
	vec3 albedo = mix(rock, ground, grass) * (0.58 + 0.58 * grain + 0.37 * fine);
	float vein = 1.0 - smoothstep(0.01, 0.09, abs(sin(1.8 * layer + pos.z * 0.55)));
	albedo *= 1.0 + vein * broad * 0.39 * (1.0 - grass);
	albedo = mix(albedo, vec3(0.51, 0.62, 0.72) * (0.79 + 0.14 * grain + 0.13 * fine), snow);
	float flecks = smoothstep(0.28, 0.72, grain + (fine - 0.5) * 0.53);
	vec3 mineral = COLOR.rgb * (0.53 + 0.45 * flecks + 0.41 * crystal);
	mineral += crystal * vec3(0.085, 0.08, 0.075);
	albedo = mix(albedo, mineral, ore);
	// Material damage comes from the loaded section. World coordinates
	// keep the narrow fracture traces continuous across mesh tiles.
	if (UV2.x > 0.0) {
		float depth = clamp(UV2.x, 0.0, 1.0);
		float ridge = abs(fract(dot(pos, vec3(2.7, 0.65, -0.28)) + 0.41*grain + 0.16*fine) - 0.5);
		float branch = abs(fract(dot(pos, vec3(-0.9, 1.1, 1.7)) + 0.32*grain + 0.1*fine) - 0.5);
		float gap = min(ridge, branch + 0.05*(1.0-depth));
		float cut = 1.0 - smoothstep(0.008, 0.016 + 0.064*depth, gap);
		albedo *= (1.0 - 0.28*depth) * (1.0 - 0.94*cut*smoothstep(0.0, 0.18, depth));
	}
	if (lunar) {
		float dust = dot(albedo,vec3(.3,.6,.1));
		albedo = vec3(.99,.98,1.) * dust;
		ore = 0.;
	}
	ALBEDO = albedo * mix(0.75, 1.0, sunlit);
	ROUGHNESS = mix(0.96, 0.47, ore * flecks);
	METALLIC = ore * (0.14 + 0.31 * crystal);
	EMISSION = albedo * (lunar ? .22 : .025) + ore * COLOR.rgb * (0.02 + 0.08 * crystal);
}
