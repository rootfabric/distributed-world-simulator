// Shared procedural star field for celestial sky shaders (no textures).
// Cube-face 2D grid: each star lies inside [0.3, 0.7] of its cell and emits zero
// beyond 3.5*sigma. Because max 3.5*sigma (0.00245 rad) is far smaller than the
// minimum distance to any cell edge (~0.008 rad), a star's glow can never touch
// a cell boundary or overlap neighbouring cells into polygonal patches.

vec3 celestial_star_hash3(vec3 p) {
	vec3 q = fract(p * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.xxy + q.yxx) * q.zyx);
}

// Returns (u, v, face) for direction d on the unit cube.
vec3 celestial_cube_project(vec3 d) {
	float ax = abs(d.x);
	float ay = abs(d.y);
	float az = abs(d.z);
	if (ax >= ay && ax >= az) {
		if (d.x > 0.0) return vec3(-d.z / ax, -d.y / ax, 0.0);
		return vec3(d.z / ax, -d.y / ax, 1.0);
	}
	if (ay >= az) {
		if (d.y > 0.0) return vec3(d.x / ay, d.z / ay, 2.0);
		return vec3(d.x / ay, -d.z / ay, 3.0);
	}
	if (d.z > 0.0) return vec3(d.x / az, -d.y / az, 4.0);
	return vec3(-d.x / az, -d.y / az, 5.0);
}

vec3 celestial_cube_dir(vec2 uv, float face) {
	if (face < 0.5) return normalize(vec3(1.0, -uv.y, -uv.x));
	if (face < 1.5) return normalize(vec3(-1.0, -uv.y, uv.x));
	if (face < 2.5) return normalize(vec3(uv.x, 1.0, uv.y));
	if (face < 3.5) return normalize(vec3(uv.x, -1.0, -uv.y));
	if (face < 4.5) return normalize(vec3(uv.x, -uv.y, 1.0));
	return normalize(vec3(-uv.x, -uv.y, -1.0));
}

vec3 celestial_star_face(vec3 dir, float face_id, float grid_n, float density, float pangle, float seed_offset) {
	vec3 fuv = celestial_cube_project(dir);
	if (abs(fuv.z - face_id) > 0.1) return vec3(0.0);
	vec2 uv = fuv.xy;
	float cell_size = 2.0 / grid_n;
	vec2 grid_p = (uv + 1.0) * (0.5 * grid_n);
	vec2 cell_id = floor(grid_p);
	if (cell_id.x < 0.0 || cell_id.y < 0.0 || cell_id.x >= grid_n || cell_id.y >= grid_n) return vec3(0.0);
	vec3 h = celestial_star_hash3(vec3(cell_id.x + face_id * 41.0 + seed_offset, cell_id.y + seed_offset * 0.37, face_id * 13.7 + seed_offset));
	if (h.x > density) return vec3(0.0);
	vec2 jitter = 0.3 + celestial_star_hash3(vec3(cell_id.y + seed_offset, cell_id.x + face_id * 19.0, h.y * 100.0)).xy * 0.4;
	vec2 star_uv = (cell_id + jitter) * cell_size - 1.0;
	vec3 star_dir = celestial_cube_dir(star_uv, face_id);
	float d = length(dir - star_dir);
	float rad = clamp(pangle * 0.9, 0.00006, 0.0007);
	if (d > rad * 3.5) return vec3(0.0);
	float core = exp(-(d * d) / (rad * rad));
	float mag = pow(h.z, 3.2);
	vec3 tint = mix(vec3(0.74, 0.84, 1.0), vec3(1.0, 0.87, 0.7), h.y);
	return tint * core * (0.2 + 2.2 * mag);
}

vec3 celestial_stars(vec3 dir, float pangle) {
	vec3 u = normalize(dir);
	float pa = max(pangle, 0.00004);
	// Two interleaved cube-face layers give natural non-grid star positions.
	vec3 a = vec3(0.0);
	a += celestial_star_face(u, 0.0, 36.0, 0.30, pa, 1.0);
	a += celestial_star_face(u, 1.0, 36.0, 0.30, pa, 1.0);
	a += celestial_star_face(u, 2.0, 36.0, 0.30, pa, 1.0);
	a += celestial_star_face(u, 3.0, 36.0, 0.30, pa, 1.0);
	a += celestial_star_face(u, 4.0, 36.0, 0.30, pa, 1.0);
	a += celestial_star_face(u, 5.0, 36.0, 0.30, pa, 1.0);
	// Second rotated layer adds offset positions inside the same faces without
	// sharing phase: evaluate direction rotated into a second cube frame.
	vec3 u2 = normalize(u * mat3(vec3(0.8, 0.6, 0.0), vec3(-0.48, 0.64, 0.6), vec3(0.36, -0.48, 0.8)));
	vec3 b = vec3(0.0);
	b += celestial_star_face(u2, 0.0, 52.0, 0.22, pa, 7.0);
	b += celestial_star_face(u2, 1.0, 52.0, 0.22, pa, 7.0);
	b += celestial_star_face(u2, 2.0, 52.0, 0.22, pa, 7.0);
	b += celestial_star_face(u2, 3.0, 52.0, 0.22, pa, 7.0);
	b += celestial_star_face(u2, 4.0, 52.0, 0.22, pa, 7.0);
	b += celestial_star_face(u2, 5.0, 52.0, 0.22, pa, 7.0);
	return a + b * 0.7;
}
