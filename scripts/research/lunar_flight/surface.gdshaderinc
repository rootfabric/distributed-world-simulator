uniform sampler2D relief : repeat_enable, filter_linear_mipmap;
uniform mat3 frame;
uniform float radius;
uniform float eye;
uniform float base;
uniform vec4 periods;
uniform vec4 amplitudes;
uniform vec3 origin0;
uniform vec3 origin1;
uniform vec3 origin2;
uniform vec3 origin3;
uniform vec2 travel;
uniform vec2 bed_phase;
uniform sampler2D bed : repeat_enable, filter_linear_mipmap_anisotropic;

// Keep the same relief filter throughout the walking area. In particular,
// do not subtract the grain under the viewer from all the surrounding land.
float terrain_spacing(float dist) {
	return max(.15,max(eye*.002,dist*.020));
}

float local_bed(vec2 pos) {
	float range_m = length(vec3(pos,eye));
	if (range_m >= 145.) { return 0.; }
	float lod = log2(max(8.,range_m*.78));
	float h = textureLod(bed, (bed_phase+pos)/16.,lod).b;
	return (h-.5)*.39*smoothstep(12.,40.,range_m)*(1.-smoothstep(48.,145.,range_m));
}

// A texel of the broadest band spans 402 m. Fixed-point texture filtering
// would round the interpolation fraction enough to create visible ledges.
float close_sample(vec2 uv) {
	vec2 coord = uv*1024. - .5;
	ivec2 cell = ivec2(floor(coord));
	ivec2 mask = ivec2(1023);
	vec2 t = fract(coord);
	float a = texelFetch(relief, cell & mask, 0).r;
	float b = texelFetch(relief, (cell + ivec2(1,0)) & mask, 0).r;
	float c = texelFetch(relief, (cell + ivec2(0,1)) & mask, 0).r;
	float d = texelFetch(relief, (cell + ivec2(1)) & mask, 0).r;
	return mix(mix(a,b,t.x),mix(c,d,t.x),t.y);
}

float band(vec3 uv, vec3 w, float footprint) {
	if (footprint < .0008) {
		return dot(w,vec3(close_sample(uv.zy),close_sample(uv.xz),close_sample(uv.yx)));
	}
	float lod = max(0., log2(max(footprint * 1024., 0.001)));
	return dot(w, vec3(textureLod(relief, uv.zy, lod).r,
		textureLod(relief, uv.xz, lod).r, textureLod(relief, uv.yx, lod).r));
}

// Only offsets are single precision. Absolute positions are reduced modulo
// each period in double precision on the CPU before they reach this shader.
float elevation(vec3 offset, vec3 normal, float spacing) {
	vec3 w = normal * normal;
	w = w*w*w;
	w /= dot(w, vec3(1.));
	vec4 f = vec4(spacing)/periods;
	vec4 h = vec4(band(origin0 + offset/periods.x, w, f.x),
		band(origin1 + offset/periods.y, w, f.y),
		band(origin2 + offset/periods.z, w, f.z),
		band(origin3 + offset/periods.w, w, mix(4./1024.,f.w,smoothstep(.19,.5,spacing))));
	return dot(h * (1.-smoothstep(vec4(.02), vec4(.18), f)), amplitudes);
}

// Night fill in the existing terrain and rock passes. A camera light node
// would force a new lit shader variant when descending into range.
float headlamp(float sun_height, float dist, float facing) {
	return (1.-smoothstep(-.15,.1,sun_height))*(1.-smoothstep(2.,19.,dist))
		*(.14+.48*max(0.,facing))/(1.+.036*dist*dist);
}
