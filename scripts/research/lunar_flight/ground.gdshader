shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
#include "res://scripts/research/lunar_flight/surface.gdshaderinc"

uniform sampler2D map_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D grain : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dust : filter_linear_mipmap_anisotropic, repeat_enable;
#include "res://scripts/research/lunar_flight/voxel_mask.gdshaderinc"
uniform bool dig_tile = false;
varying vec3 chart_position;
varying float excavation_depth;
varying vec3 planet;
uniform bool pad_active = false;
uniform vec3 pad_eye;
uniform mat3 pad_frame;
uniform vec3 patch_min;
uniform vec3 patch_max;
varying vec3 ground;
varying vec3 slope;
varying float direct;
uniform vec3 sunward;
uniform vec3 regional_phase;
uniform vec3 plane_weights;
uniform mat3 grid_map;
uniform mat3 grid_basis;
uniform vec4 scatter_y;

uniform sampler2D grit_map : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D contact_map : repeat_enable, filter_linear_mipmap;
uniform vec4 spans;
uniform vec4 scatter_x;
uniform vec4 scatter_z;
uniform float half_grid;
uniform float cell_size;
uniform vec2 grid_phase[20];

// Collapse odd global indices onto their even neighbours at the perimeter.
// The coarse grid starts on exactly those even vertices, also across zero.
vec2 grid_point(vec3 point) {
	vec2 phase = grid_phase[int(point.y)];
	vec2 q = point.xz - fract(phase);
	vec2 odd = mod(point.xz + floor(phase), 2.);
	float edge = max(abs(q.x),abs(q.y));
	float blend = smoothstep(half_grid*.70,half_grid-1.,edge);
	return (q - odd*blend) * (cell_size*exp2(point.y));
}

void vertex() {
	excavation_depth = 0.;
	if (dig_tile) {
		chart_position = (CUSTOM0.xyz-vec3(chart_tile))*2. + VERTEX;
		ground = transpose(pad_frame)*(chart_position-chart_eye);
		planet = frame*normalize(ground+vec3(0.,radius+base+eye,0.));
		slope = transpose(pad_frame)*NORMAL;
		excavation_depth = CUSTOM0.w;
		direct = 1.;
	} else {
	vec2 cell = grid_point(VERTEX);
	vec3 tangent = grid_map * vec3(cell.x,0.,cell.y);
	vec2 exact = tangent.xz - grid_map[1].xz * (dot(tangent,tangent)/(2.*radius*grid_map[1].y));
	// Use the reference sphere near the viewer, preserving the orbital extent.
	vec2 distant_cell = (grid_basis*vec3(cell.x,0.,cell.y)).xz;
	vec2 pos = mix(exact,distant_cell,smoothstep(256.,4096.,length(cell)));
	float dist = length(pos);
	float angle = dist/radius;
	vec2 direction = pos/max(dist,.000001);
	float s = sin(angle*.5);
	// cos(angle)-1 would lose the curvature of the first few hundred metres.
	vec3 arc = vec3(direction.x * sin(angle), -2.*s*s, direction.y * sin(angle));
	if (dist < 8192.) {
		arc.xz = (pos/radius)*(1.-angle*angle/6.);
	}
	vec3 up = arc + vec3(0.,1.,0.);
	vec3 offset = frame * (arc*radius);
	planet = frame * up;
	float spacing = terrain_spacing(dist);
	float h = elevation(offset, planet, spacing);
	vec3 east = normalize(cross(abs(up.z)<.95 ? vec3(0.,0.,1.) : vec3(1.,0.,0.), up));
	vec3 south = cross(up, east);
	float step_m = max(.19, spacing);
	float dx = elevation(offset + frame*east*step_m, planet, spacing) - h;
	float dz = elevation(offset + frame*south*step_m, planet, spacing) - h;
	slope = normalize(up - (dx*east+dz*south)/step_m);
	// Sample intervening ridges at progressively larger distances.
	direct = 1.;
	if (dist < 35000. && dot(up,sunward) > 0.) {
		float rise = dot(up,sunward);
		vec3 along = frame * (sunward - up*rise);
		float reach = max(1.4, spacing*2.);
		for (int i=0; i<5; ++i) {
			float ridge = elevation(offset+along*reach, planet, spacing);
			direct = min(direct, smoothstep(-.035, .006, rise+(h-ridge)/reach));
			reach *= 3.4;
		}
		direct = mix(direct, 1., smoothstep(16000.,35000.,dist));
	}
	ground = arc*radius + up*h - vec3(0., base + eye, 0.);
	// The walking surface has no observer-dependent regolith displacement.
	if (pad_active) {
		vec3 pad_point = pad_eye + pad_frame * ground;
		float level_weight = (1. - smoothstep(77.,155.,length(pad_point.xz))) * (1. - smoothstep(500.,5000.,abs(pad_point.y)));
		pad_point.y *= 1.-level_weight;
		ground = transpose(pad_frame) * (pad_point-pad_eye);
		slope = mix(slope,transpose(pad_frame)[1],level_weight);
	}
	VERTEX = ground;
	NORMAL = slope;
	chart_position = chart_eye + pad_frame*ground;
	}
}

// Estimate short shadows from the actual sampled relief, independent of albedo.
float micro_shadow(vec2 uv, vec3 light_dir, float h, float lod) {
	float shade = 1.;
	float step_size = exp2(lod) * 1.7;
	for (int i=0; i<4; i++) {
		float other = textureLod(bed,uv + light_dir.xz*step_size/1024.,lod).b;
		float clearance = light_dir.y + 30.*(h-other)/step_size;
		shade = min(shade, smoothstep(-.12,.055,clearance));
		step_size *= 2.25;
	}
	return shade;
}

float rock_contact(vec2 point, float d, vec4 phase_x, vec4 phase_z) {
	vec4 fade = 1.-smoothstep(vec4(.325),vec4(.49),vec4(d)/spans);
	vec4 u = phase_x + point.x/spans;
	vec4 v = phase_z + point.y/spans;
	vec4 mask = vec4(texture(contact_map,vec2(u.x,v.x)).r,
		texture(contact_map,vec2(u.y,v.y)).g, texture(contact_map,vec2(u.z,v.z)).b,
		texture(contact_map,vec2(u.w,v.w)).a);
	return 1.-.31*min(1.,dot(mask,fade*fade));
}

void regolith(vec2 district, vec2 st, vec2 light, vec3 lunar, float d,
		out vec3 result, out vec2 detail, out float noise_value) {

	vec2 relief_detail = (texture(dust, district/128.).xy-.5)*.68
		+ (texture(dust, district/2048.).xy-.5)*.52;
	float regional = 1.-smoothstep(16000., 70000., d);
	float mottling = (texture(grain,district/128.).r-.5) + (texture(grain,district/2048.).r-.5);
	vec3 basalt = mix(vec3(.216,.210,.199), lunar*.83, .27);
	vec3 tone = mix(basalt, lunar*1.02, smoothstep(2200.,155000.,d));
	tone *= mix(1.,clamp(.96+mottling*.44,.62,1.4),regional);
	tone *= 1. + .23 * (1.-smoothstep(12000.,49000.,d));
	vec2 bump = relief_detail*regional;
	// Keep the foothills textured as individual stones become subpixel.
	float foothills = smoothstep(58.,340.,d)*(1.-smoothstep(5500.,24000.,d));
	if (foothills > 0.) {
		// Break up the repetition of crater silhouettes across neighbouring tiles.
		vec2 warp = textureLod(grit_map,district/4096.,3.).rg-.5;
		vec4 rubble = texture(bed,(district + warp*58.)/256.);
		vec4 rims = texture(grit_map,district.yx/1024.);
		vec2 grad = (rubble.rg-.5)*1.48 + (rims.gr-.5)*1.07;
		bump -= grad*(1.-smoothstep(5500.,24000.,d));
		tone *= mix(1.,1.26 + .52*(rubble.a+rims.a-1.),foothills);
	}
	float local = 1.-smoothstep(58.,340.,d);

	float footprint = max(length(dFdx(st)),length(dFdy(st)));
	if (local > 0.) {
		// Periods and rotations fit the 128 m phase wrap exactly.
		mat2 turn = mat2(vec2(.8,.6),vec2(-.6,.8));
		vec2 uv = st/16.;
		vec4 layer = texture(bed,uv);
		vec4 chips = texture(grit_map,turn*st/3.2 + vec2(.07,.43));
		vec4 silt = texture(grit_map,st.yx/.5);
		vec4 fragments = texture(grit_map,st/64.);
		vec4 powder = texture(bed,turn*st/.16);
		float near = 1.-smoothstep(8.,62.,d);
		float close = 1.-smoothstep(2.,12.,d);
		vec2 grad = (layer.rg-.5)*1.45 + (fragments.rg-.5)*.67;
		grad += near * (transpose(turn)*(chips.rg-.5)*1.28 + (silt.gr-.5)*.80);
		grad += close * transpose(turn)*(powder.rg-.5)*.48;
		bump = mix(bump,relief_detail*.27-grad,local);
		float dust_tone = (layer.a-.5)*.47 + (fragments.a-.5)*.38
			+ near*((chips.a-.5)*.84+(silt.a-.5)*1.13) + close*(powder.a-.5)*1.15;
		float lod = max(0.,log2(max(.001, footprint*48.)));
		float h = textureLod(bed,uv,lod).b;
		vec3 incident = vec3(light.x, dot(normalize(slope),sunward),light.y);
		float lit = micro_shadow(uv,incident,h,lod);
		// Small rough grains shade their downslope sides in grazing light.
		vec2 ray = turn*incident.xz;
		float grit_lod = max(0.,log2(max(.001,footprint*260.)));
		vec2 detail_uv = turn*st/3.2 + vec2(.07,.43);
		float delta = textureLod(grit_map,detail_uv + ray*exp2(grit_lod)*.002,grit_lod).b
			- textureLod(grit_map,detail_uv,grit_lod).b;
		float shade = smoothstep(-.16,.14,incident.y-15.*delta/exp2(grit_lod));
		lit *= mix(1.,shade,near*.61);

		float phase = max(0.,dot(-normalize(ground),sunward));
		float scatter = 1.32 + .21*pow(phase,8.) + .21*pow(phase,80.);
		tone *= mix(1., clamp(1.01+dust_tone*.54,.55,1.39) * scatter * mix(.23,1.,lit), local);
	}
	result = tone;
	detail = bump;
	noise_value = mottling;
}

void fragment() {
	vec3 pad_point = chart_position+vec3(chart_tile)*2.;
	bool on_pad = pad_active && all(greaterThan(pad_point,patch_min)) && all(lessThan(pad_point,patch_max));
	bool replaced = dig_active && length(ground)<85. && in_cut(chart_position,dig_tile ? .32 : .085);
	if (dig_tile) {
		// Overlap by less than one coarse cell so rasterization at a grazing
		// angle cannot expose the sky through a subpixel gap.
		bool rim = pad_active && all(greaterThan(pad_point,patch_min-.09)) && all(lessThan(pad_point,patch_max+.09));
		if (!rim && !replaced) discard;
	} else if (on_pad || replaced) discard;
	vec3 p = normalize(planet);
	vec2 atlas = vec2(.5 + atan(-p.z, p.x)/TAU, acos(clamp(p.y,-1.,1.))/PI);
	vec2 ax = dFdx(atlas); vec2 ay = dFdy(atlas);
	ax.x -= round(ax.x);
	ay.x -= round(ay.x);
	vec3 lunar = textureGrad(map_tex, atlas, ax, ay).rgb;
	float d = length(ground);
	// Recover the offset from the nadir without subtracting two float32
	// Moon-sized coordinates. Reduce the absolute origin only on the CPU.
	vec3 ray = ground + vec3(0.,radius+base+eye,0.);
	vec3 unit = ray/max(.001,length(ray));
	vec3 offset = frame * (radius*vec3(unit.x,-dot(unit.xz,unit.xz)/max(.0001,1.+unit.y),unit.z));
	vec3 district = regional_phase + offset;
	vec3 st = bed_phase + offset;
	if (dig_tile && abs(slope.y) < .78) {
		float side = 1.-smoothstep(.18,.78,abs(slope.y));
		float vertical = pad_active ? pad_point.y : -excavation_depth;
		vec2 face = normalize(slope.xz);
		st += side*vertical*(frame*vec3(face.x,0.,face.y));
	}
	vec3 light = frame * sunward;
	vec3 tone = vec3(0.);
	vec3 bump = vec3(0.);
	float mottling = 0.;
	vec3 color;
	vec2 detail;
	float value;
	float contact_distance = sqrt(dot(offset,offset)+eye*eye);
	if (plane_weights.x > 0.) {
		regolith(-district.zy,-st.zy,-light.zy,lunar,d,color,detail,value);
		if (!pad_active && !replaced && d < 340.) color *= rock_contact(-offset.zy,contact_distance,-scatter_z,-scatter_y);
		tone += plane_weights.x*color;
		bump += plane_weights.x*vec3(0.,-detail.y,-detail.x);
		mottling += plane_weights.x*value;
	}
	if (plane_weights.y > 0.) {
		regolith(district.xz,st.xz,light.xz,lunar,d,color,detail,value);
		if (!pad_active && !replaced && d < 340.) color *= rock_contact(offset.xz,contact_distance,scatter_x,scatter_z);
		tone += plane_weights.y*color;
		bump += plane_weights.y*vec3(detail.x,0.,detail.y);
		mottling += plane_weights.y*value;
	}
	if (plane_weights.z > 0.) {
		regolith(vec2(district.x,-district.y),vec2(st.x,-st.y),vec2(light.x,-light.y),lunar,d,color,detail,value);
		if (!pad_active && !replaced && d < 340.) color *= rock_contact(vec2(offset.x,-offset.y),contact_distance,scatter_x,-scatter_y);
		tone += plane_weights.z*color;
		bump += plane_weights.z*vec3(detail.x,-detail.y,0.);
		mottling += plane_weights.z*value;
	}
	vec3 n = normalize(slope + transpose(frame)*bump);
	if (dig_tile) {
		// Both passes shade the same position in the same tangent frame.
		// Only exposed subsurface rock acquires a different mineral colour.
		float exposed = smoothstep(.12,.64,excavation_depth);
		float grey = dot(COLOR.rgb,vec3(.3,.55,.15));
		tone *= mix(vec3(1.),clamp(mix(vec3(grey),COLOR.rgb,.24)*2.35,vec3(.53),vec3(.96)),exposed);
		float gap = abs(fract(dot(pad_point,vec3(2.7,.65,-.28))+.41*mottling)-.5);
		tone *= 1.-.93*smoothstep(.01,.18,UV2.x)*(1.-smoothstep(.008,.016+.064*UV2.x,gap));
	}
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(dig_tile ? pad_frame*n : n,0.)).xyz);
	// Preserve contrast on distant sunlit ridges without lifting the night side.
	float distant = smoothstep(30.,360.,d) * (1.-smoothstep(20000.,120000.,d));
	float incidence = max(0.,dot(n,sunward));
	float exposure = mix(1.055,1.20,distant) - .055*smoothstep(30000.,120000.,d);
	float shoulder = 1. + distant*.19*(1.-incidence);
	ALBEDO = tone * exposure * shoulder * mix(.12,1.,direct);
	EMISSION = vec3(.021,.020,.019) * smoothstep(-.08,.22,dot(sunward,normalize(transpose(frame)*p)))
		* (1.-smoothstep(90.,2800.,d));
	EMISSION += tone * vec3(2.5,2.65,2.85) * headlamp(sunward.y,d,dot(n,-normalize(ground)));
	if (dig_tile) EMISSION += tone*.14*smoothstep(.16,1.,excavation_depth);
	ROUGHNESS = 1.;
}
