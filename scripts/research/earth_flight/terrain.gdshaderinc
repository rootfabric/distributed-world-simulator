uniform sampler2D dem : filter_linear_mipmap, repeat_enable;
uniform sampler2D alps : filter_linear_mipmap, repeat_enable;
uniform mat3 patch_frame;
uniform vec3 patch_origin;
uniform vec2 center_uv;
uniform vec2 cell;
uniform vec2 fraction;
uniform vec2 pad_radii;
uniform float pad_height;
uniform vec3 pad_delta;

// At 4.9 km per texel a hardware filter's 8-bit weights can leave
// metre-high steps. Interpolate in the camera's fractional cell instead.
float bilinear(sampler2D field, vec2 texel, ivec2 origin, ivec2 mask) {
	ivec2 a = origin+ivec2(floor(texel));
	vec2 f = fract(texel);
	float x = mix(texelFetch(field,a & mask,0).r,texelFetch(field,(a+ivec2(1,0)) & mask,0).r,f.x);
	float y = mix(texelFetch(field,(a+ivec2(0,1)) & mask,0).r,texelFetch(field,(a+ivec2(1,1)) & mask,0).r,f.x);
	return mix(x,y,f.y);
}
uniform vec3 periods;
uniform vec3 center0;
uniform vec3 center1;
uniform vec3 center2;

float octave(vec3 p,vec3 w,float lod) {
	return dot(w,vec3(textureLod(detail_map,p.zy,lod).r,
		textureLod(detail_map,p.xz,lod).r,textureLod(detail_map,p.yx,lod).r));
}

uniform int relief_mode;
uniform mat3 relief_center;
uniform vec3 relief_period;

uniform sampler2D joint_map : filter_linear_mipmap, repeat_enable;
uniform mat3 joint_center;
uniform vec3 joint_period;
uniform vec3 joint_rise;

float rock_exposure(float h, float regional, vec2 patch_uv, float fold) {
	float mountain = smoothstep(650.,2350.,h);
	float spur = smoothstep(180.,960.,h)*smoothstep(.16,1.12,abs(fold));
	float strength = .035+.66*mountain+.28*spur;
	if (regional>0.) {
		vec2 dx = vec2(1./1024.,0.);
		vec2 dy = dx.yx;
		vec2 delta = vec2(textureLod(alps,patch_uv+dx,0.).r-textureLod(alps,patch_uv-dx,0.).r,
			textureLod(alps,patch_uv+dy,0.).r-textureLod(alps,patch_uv-dy,0.).r);
		float grade = length(delta)/(98000./1024.);
		strength = mix(strength,.04+.96*smoothstep(.12,.62,grade),regional);
	}
	return strength*smoothstep(12.,80.,h);
}

float joint_height(vec3 offset, vec3 w, float spacing) {
	float rise = 0.;
	for (int i=0; i<3; i++) {
		// Low-pass before the sampling step exceeds half a typical block.
		float footprint = spacing * 512. / joint_period[i];
		if (footprint >= 22.) break;
		float lod = max(0.,log2(footprint));
		vec3 p = joint_center[i] + offset / joint_period[i];
		vec3 faces = vec3(textureLod(joint_map,p.zy,lod).r,
			textureLod(joint_map,p.xz,lod).r,textureLod(joint_map,p.yx,lod).r);
		rise += joint_rise[i] * dot(faces,w) * (1.-smoothstep(7.,22.,footprint));
	}
	return rise;
}

// EarthRelief.profile in body-fixed coordinates. Filter unresolved layers
// before fading out the entire local field at orbital mesh spacing.
float landform(vec3 offset, vec3 w, float h, float regional, vec2 patch_uv, float spacing) {
	vec3 mip = max(vec3(0.),log2(512.*spacing/relief_period));
	float rolling = octave(relief_center[0]+offset/relief_period.x,w,mip.x);
	float fold = octave(relief_center[1]+offset/relief_period.y,w,mip.y);
	float warp = octave(relief_center[2]+offset/relief_period.z,w,mip.z);
	float hills = smoothstep(110.,930.,h);
	float mountains = smoothstep(900.,2200.,h);
	float exposure = smoothstep(.08,.85,hills)*smoothstep(-.45,.65,rolling+.35*mountains);
	float fault = 1.-smoothstep(.01,.21,abs(fold+.19*rolling));
	float split = 1.-smoothstep(.01,.18,abs(warp+.065*fold));
	float rise = exposure*max(0.,12.+3.*fold+warp-5.*fault-2.*split);
	float joint = .78*fold+.16*warp+.008*rise-.12*split-.2*fault;
	float cap = rise*smoothstep(-.32,.42,joint);
	float spurs = (1.-regional)*hills*(1.-.72*mountains);
	float land = (2.+29.*hills-13.*mountains+82.*spurs)*rolling+(1.+4.*hills+14.*spurs)*fold;
	if (relief_mode==2) {
		float valley = abs(rolling+.24*fold);
		float spur = abs(fold+.16*warp);
		float channel = 1.-smoothstep(0.,.43,valley);
		float tributary = (1.-smoothstep(0.,.31,spur))*(1.-smoothstep(.24,1.2,valley));
		land -= (1.3+15.*hills+23.*spurs)*max(channel,.55*tributary);
	}
	float blocks = 0.;
	if (spacing < 20. && h>12.) {
		blocks = rock_exposure(h,regional,patch_uv,fold)*joint_height(offset,w,spacing);
	}
	return blocks+(land+cap)*smoothstep(3.,75.,h)*(1.-smoothstep(90.,480.,spacing));
}

// Stable first-order UVs close to the eye. Blend to spherical coordinates
// with shortest-path longitude differences across the antimeridian.
float elevation(vec3 offset,vec3 n,float step_m) {
	vec2 uv = coords(n);
	vec3 q = frame[1];
	float c = length(q.xz);
	float local = (1.-smoothstep(400.,3200.,length(offset)))*smoothstep(.005,.03,c);
	vec3 east = vec3(q.z,0.,-q.x)/max(.001,c);
	vec2 delta = vec2(dot(offset,east)/(TAU*max(.001,c)),dot(offset,cross(east,q))/PI)/R;
	float h = textureLod(dem,uv,max(0.,log2(step_m/4900.))).r;
	if (local>0.) {
		float precise_h = bilinear(dem,fraction+delta*vec2(8192.,4096.),ivec2(cell),ivec2(8191,4095));
		h = mix(h,precise_h,local);
	}
	vec3 a = patch_origin + patch_frame*offset;
	vec2 xy = a.xz/49000.;
	float regional = step(0.,a.y)*(1.-smoothstep(.36,.495,max(abs(xy.x),abs(xy.y))));
	if (regional > 0.) {
		float patch_height = textureLod(alps,xy+.5,max(0.,log2(step_m/48.))).r;
		if (local>0.) patch_height = mix(patch_height,bilinear(alps,xy*1024.+511.5,ivec2(0),ivec2(1023)),local);
		h = mix(h,patch_height,regional);
	}
	if (h > -15. && step_m < 4000.) {
		vec3 w = n*n;
		w *= w;
		w /= dot(w,vec3(1.));
		vec3 mip = max(vec3(0.),log2(512.*step_m/periods));
		float rough = octave(center0+offset/periods.x,w,mip.x)
			*(17.+110.*smoothstep(180.,2400.,h))*(1.-regional);
		if (step_m<160.) rough += octave(center1+offset/periods.y,w,mip.y)*3.1;
		if (step_m<8.) rough += octave(center2+offset/periods.z,w,mip.z)*.12;
		if (relief_mode>0 && h>3. && step_m<480.) rough += landform(offset,w,h,regional,xy+.5,step_m);
		h += rough*smoothstep(-15.,60.,h);
	}
	if (pad_radii.y > 0.) {
		float edge = smoothstep(pad_radii.x,pad_radii.y,length(pad_delta+offset));
		h = mix(pad_height,h,edge);
	}
	return h;
}
