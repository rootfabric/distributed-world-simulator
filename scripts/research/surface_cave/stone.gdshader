shader_type spatial;
render_mode cull_disabled;
uniform bool landscape = false;
uniform float dip = 0.19;
uniform int formation = -1;
uniform float fracture_scale = 3.6;
uniform float phase = 0.0;
uniform float joint_strength = 0.0;
uniform bool contours = false;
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
	float layer = pos.y + pos.x * dip + 0.36 * broad + grain * 0.09;
	float strata = smoothstep(0.17, 0.85, sin(layer * 6.5));
	float sunlit = smoothstep(-0.6, 0.45, pos.y + 0.4) * max(
		smoothstep(3.2, 6.1, pos.z), max(smoothstep(3.5, 6.8, abs(pos.x)), smoothstep(4.2, 6.8, pos.y)));
	if (landscape) sunlit = 1.0;
	float grass = smoothstep(0.61, 0.89, slope.y + (broad - 0.5) * 0.38) * sunlit;
	float trail = 1.0 - smoothstep(1.5, 2.7, abs(pos.x + 0.45 * sin(pos.z)) + broad);
	if (landscape) trail = 0.0;
	grass *= 1.0 - smoothstep(0.02, 0.31, COLOR.a);
	float snow = smoothstep(0.47, 0.76, min(COLOR.r, COLOR.b)) * (1.0 - smoothstep(0.5, 0.7, COLOR.a));
	float ore = smoothstep(0.60, 0.93, COLOR.a);
	float crystal = smoothstep(0.53, 0.72, 0.45 * grain + 0.55 * fine);
	vec3 rock = COLOR.rgb * (0.55 + 0.92 * broad);
	rock *= 0.83 + 0.19 * strata + 0.07 * sin(layer * 35.0);
	vec3 ground = mix(vec3(0.12, 0.155, 0.052), vec3(0.31, 0.35, 0.092), broad);
	if (landscape) {
		float seam = abs(fract(layer * 0.77 + 0.04 * grain) - 0.5);
		float fissure = abs(sin(pos.x * 1.4 + layer * 0.24 + 0.35 * broad + 0.2 * fine));
		rock *= mix(vec3(0.46, 0.53, 0.58), vec3(0.91, 0.95, 1.03), smoothstep(0.0, 0.066, seam));
		rock *= 0.72 + 0.28 * smoothstep(0.0, 0.11, fissure);
		ground = mix(vec3(0.065, 0.084, 0.039), vec3(0.21, 0.212, 0.096), broad);
	}
	ground = mix(ground, vec3(0.36, 0.24, 0.14), trail * smoothstep(2.0, 5.0, pos.z) * (1.0 - smoothstep(14.0, 18.0, pos.z)));
	vec3 albedo = mix(rock, ground, grass) * (0.58 + 0.58 * grain + 0.37 * fine);
	if (formation >= 0) {
		// Preserve the mesh silhouette and collider while lighting the
		// actual planes. Soil keeps the continuous field normals.
		vec3 plane = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		plane *= dot(plane, NORMAL) < 0.0 ? -1.0 : 1.0;
		float edge = smoothstep(0.035, 0.25, 1.0 - dot(plane, NORMAL));
		float bare = smoothstep(0.02, 0.48, COLOR.a);
		NORMAL = normalize(mix(NORMAL, plane, bare * (0.54 + edge * 0.45)));
		int kind = formation;
		if (kind == 5) {
			vec3 origin = MODEL_MATRIX[3].xyz;
			float belt = pos.x + origin.x + 2.2 * sin(phase + 0.28 * (pos.z + origin.z)) + phase;
			kind = belt < -12.0 ? 4 : (belt < -5.0 ? 1 : (belt < 3.0 ? 0 : (belt < 11.0 ? 2 : 3)));
		}
		vec3 tone = vec3(0.245, 0.238, 0.23);
		float band = sin((layer + 0.055 * pos.z) * 18.48 / fracture_scale);
		if (kind == 1) tone = mix(vec3(0.219, 0.135, 0.089), vec3(0.31, 0.207, 0.14), 0.5 + 0.5 * band);
		if (kind == 2) tone = vec3(0.094, 0.108, 0.124);
		if (kind == 3) tone = vec3(0.245, 0.206, 0.157);
		if (kind == 4) tone = vec3(0.31, 0.298, 0.244);
		// Low surfaces collect a shared sediment layer across formation boundaries.
		float sediment = smoothstep(2.0, 10.0, pos.z) * smoothstep(0.32, 0.94, slope.y);
		tone = mix(tone, vec3(0.205, 0.171, 0.129), sediment);
		float joint = abs(fract((pos.x + pos.z * 0.13 + 0.08 * layer) / fracture_scale + phase + 0.021*grain + 0.5) - 0.5);
		vec3 bedrock = tone * (0.42 + 0.55*broad + 0.32*grain + 0.24*fine);
		bedrock *= 1.0 - 0.51 * joint_strength * (1.0 - smoothstep(0.002, 0.017, joint));
		albedo = mix(mix(vec3(0.16,0.112,0.076) * (0.62 + grain), ground, grass), bedrock, bare);
	}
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
	ALBEDO = albedo * mix(0.75, 1.0, sunlit);
	if (contours) {
		float dist = abs(fract(pos.y + 0.5) - 0.5);
		float line = 1.0 - smoothstep(0.01, 0.02 + fwidth(pos.y), dist);
		vec3 elevation = mix(vec3(0.036,0.103,0.106), vec3(0.38,0.32,0.18), smoothstep(-4.0,5.0,pos.y));
		ALBEDO = mix(elevation, vec3(0.57,0.73,0.61), 0.52 * line);
	}
	ROUGHNESS = mix(0.96, 0.47, ore * flecks);
	METALLIC = ore * (0.14 + 0.31 * crystal);
	EMISSION = ore * COLOR.rgb * (0.02 + 0.08 * crystal);
}
