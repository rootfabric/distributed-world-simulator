shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled;

uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec2 centre;
uniform float half_size;
uniform float margin;
varying mat4 local_from_eye;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
	local_from_eye = inverse(MODELVIEW_MATRIX);
}

void fragment() {
	float z = textureLod(scene_depth, SCREEN_UV, 0.0).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		z = z * 2.0 - 1.0;
	#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	vec3 ray = mat3(local_from_eye) * normalize(view.xyz);
	vec3 origin = local_from_eye[3].xyz;
	vec2 start = origin.xz - centre;
	// Intersect the visible ray with the same infinite vertical prism as M3.
	vec2 denom = mix(vec2(-1.0), vec2(1.0), step(vec2(0.0),ray.xz)) * max(abs(ray.xz),vec2(0.000001));
	vec2 a = (-half_size - start) / denom;
	vec2 b = (half_size - start) / denom;
	vec2 lo = min(a,b);
	vec2 hi = max(a,b);
	float entry = max(lo.x,lo.y);
	float exit_t = min(hi.x,hi.y);
	float end_t = min(length(view.xyz) / max(abs(view.w),0.0000001), 1500.0);
	float span = max(0.0, min(exit_t,end_t) - max(entry,0.0));
	float hit = entry > 0.0 ? entry : exit_t;
	vec3 gold = vec3(1.0,0.63,0.17);
	vec3 blue = vec3(0.15,0.64,1.0);
	vec3 glow = mix(blue,gold,smoothstep(0.0,1.0,span/max(end_t,0.01))) * 0.038;
	vec3 p = origin + hit * ray;
	vec3 grid = abs(fract((p - vec3(centre.x,0.0,centre.y))/8.0 + 0.5)-0.5);
	vec2 cell = vec2(lo.x > lo.y ? grid.z : grid.x,grid.y);
	if (entry <= 0.0) {cell.x = hi.x < hi.y ? grid.z : grid.x;}
	float line = 1.0 - smoothstep(0.0,clamp(hit*0.00025,0.006,0.045),min(cell.x,cell.y));
	if (entry < exit_t && hit > 0.0 && hit <= end_t) {
		glow += (entry > 0.0 ? gold : blue) * (0.085 + 0.18*line);
	}
	vec2 edge = abs(start + ray.xz * end_t) - half_size;
	glow += vec3(0.12,0.13,0.09) * (1.0 - smoothstep(0.0, margin, abs(max(edge.x,edge.y))));
	ALBEDO = glow;
	ALPHA = 1.0;
}
