shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/terrain.gdshaderinc"
#include "res://scripts/research/earth_flight/air.gdshaderinc"
uniform sampler2D earth_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D earth_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fields_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 phase;
uniform float climate_snow = 0.;
uniform sampler2D dig_mask : filter_nearest, repeat_disable;
uniform bool dig_active = false;
uniform bool dig_tile = false;
uniform ivec3 chart_tile;
uniform vec3 hill_min;
uniform vec3 hill_max;
uniform vec3 chart_eye;
varying float cut_depth;
varying vec3 surface_reflectance;
varying vec3 projected_sun;
uniform mat3 chart_frame;
varying vec3 chart_position;
varying vec3 ground;
varying vec3 planet;
varying vec3 smooth_normal;
varying float bed;
varying float sunlit;

// World-locked lattice levels (surface.gd). Positions are gnomonic metres in a
// fixed tangent chart, never relative to the camera, so the camera moves over a
// stationary mesh instead of sliding the mesh under itself.
uniform vec3 lattice_v0;
uniform vec3 lattice_e;
uniform vec3 lattice_n;
uniform vec3 lattice_cb;
uniform vec3 lattice_eb;
uniform vec3 lattice_nb;
uniform vec2 lattice_fine;
uniform vec2 lattice_win_center;
uniform bool lattice_on = false;
const float LATTICE_CELL = .25;
const float LATTICE_LEVELS = 12.;
const float LATTICE_CELLS = 132.;
const float LATTICE_COARSE = 2048.;
const float GRID_HALF = 33792.;
varying float lattice_vertex;

// Opt-in Earth MVP flight preview. A zero scale leaves the standard world intact.
uniform sampler2D planet_heights : filter_linear, repeat_disable;
uniform bool planet_material = false;
uniform vec4 planet_region = vec4(0.);

uniform vec4 planet_origin;
uniform vec2 planet_uv;
uniform vec2 planet_tile;

float flight_height(vec3 dir, vec3 offset, float original) {
	if (planet_region.w <= 0.) return original;
	int axis = int(abs(planet_region.x)) - 1;
	vec3 v = axis == 0 ? dir.xyz : (axis == 1 ? dir.yzx : dir.zxy);
	if (v.x * sign(planet_region.x) < 0.5) return original;
	float major = max(abs(v.x),max(abs(v.y),abs(v.z)));
	vec2 uv = v.yz / major;
	if (major > abs(v.x)) {
		if (abs(v.y) >= abs(v.z)) uv.x = sign(v.y)*(2.-abs(v.x)/major);
		else uv.y = sign(v.z)*(2.-abs(v.x)/major);
	}
	vec2 page = (uv + 1.) * (0.5 * planet_region.w) - planet_region.yz;
	if (planet_origin.w == planet_region.x && major == abs(v.x) && length(offset)<1200.) {
		vec3 delta = axis == 0 ? offset.xyz : (axis == 1 ? offset.yzx : offset.zxy);
		float dm = delta.x * sign(planet_region.x);
		page = planet_origin.xy + (planet_tile-planet_region.yz)
			+ (delta.yz-planet_uv*dm)*(.5*planet_region.w/(planet_origin.z+dm));
	}
	vec2 edge = abs(page - 3.5);
	float blend = 1. - smoothstep(2.8, 3.48, max(edge.x,edge.y));
	if (blend <= 0.) return original;
	vec2 sample_data = textureLod(planet_heights,(page * 32. + .5) / 225.,0.).rg;
	return original + blend * sample_data.r * (1.-smoothstep(350.,550.,eye));
}

void vertex() {
	cut_depth = 0.;
	if (!dig_tile) {
		// One body-fixed height field feeds both meshes. Lattice levels carry
		// VERTEX = (i, 2+level, j); the radial disc covers only the far field.
		// Both snap their layout to the chart, so neither depends on eye height.
		float dist;
		float spacing;
		vec3 arc;
		vec3 up;
		lattice_vertex = VERTEX.y > 1.5 ? 1. : 0.;
		if (VERTEX.y > 1.5) {
			// Levels above zero draw a square ring (surface.gd picks its index
			// buffer for the current window parity): its inner hole is exactly the
			// finer level's outer square, so levels never overlap and never gap.
			float level = VERTEX.y-2.;
			float c = LATTICE_CELL*exp2(level);
			vec2 ij = VERTEX.xz;
			// lattice_fine is quantised to float32 on the CPU before choosing both
			// this division and the index hole. 2*c is a power of two, so the
			// division and multiplication are exact: GPU origin == CPU origin.
			vec2 origin = floor(lattice_fine/(2.*c))*(2.*c);
			vec2 cell_pos = origin+c*ij;
			// The outer half morphs toward the next coarser level. The zone is
			// measured from the camera in cell units and stops short of both rims:
			// every vertex from 60 cells on (origin distance >= 62, the whole
			// margin) lands exactly on the coarser lattice, and the inner rim
			// (camera distance <= 35) stays unmorphed. A camera distance keeps the
			// morph continuous: no pops when the window snaps.
			float ring = max(abs(cell_pos.x-lattice_fine.x),abs(cell_pos.y-lattice_fine.y))/c;
			float morph = level < LATTICE_LEVELS-1.5 ? smoothstep(LATTICE_CELLS*.25+3.,LATTICE_CELLS*.5-6.,ring) : 0.;
			vec2 p = origin+c*mix(ij,floor(ij*.5)*2.,morph);
			// Direction in the local frame, computed linearly from lattice_v0 (the
			// chart direction of lattice_coarse) plus the small offsets. This is
			// exact on the whole sphere, not only where the chart plane is parallel
			// to the camera tangent plane.
			vec3 v = lattice_v0+lattice_e*(p.x/R)+lattice_n*(p.y/R);
			float vn = length(v);
			up = v/vn;
			arc = vec3(up.x,-dot(v.xz,v.xz)/((v.y+vn)*vn),up.z);
			dist = length(p-lattice_fine);
			// Godot encodes NORMAL as a unit direction. Reconstruct the footprint
			// from the mesh index instead. Only the fully collapsed rim changes.
			float edge = max(abs(ij.x),abs(ij.y));
			spacing = c*(1.+clamp((edge-LATTICE_CELLS*.5+2.)*.5,0.,1.));
		} else {
			// At a cube corner radial gnomonic scale reaches 1/3. Start inside even there. Without
			// it (far side of the chart) the disc still covers the nadir.
			float t = VERTEX.y;
			dist = lattice_on ? GRID_HALF*.30*exp(log(1.63*R/(GRID_HALF*.30))*t) : exp(log(1.+1.63*R)*t)-1.;
			float angle = dist/R;
			float s = sin(angle*.5);
			arc = vec3(VERTEX.x*sin(angle),-2.*s*s,VERTEX.z*sin(angle));
			up = arc+vec3(0.,1.,0.);
			spacing = max(.003,(dist+1.)*.012);
		}
		vec3 offset = frame*(arc*R);
		planet = frame*up;
		bed = flight_height(planet,offset, elevation(offset,planet,spacing));
		float h = max(0.,bed);
		ground = arc*R+up*h-vec3(0.,base+eye,0.);
		smooth_normal = up;
		if (dist<180000. && bed>0.) {
			float ds = max(.26,spacing*.84);
			vec3 dx = frame[0]*ds;
			vec3 dz = frame[2]*ds;
			vec3 xp = normalize(planet+dx/R);
			vec3 xm = normalize(planet-dx/R);
			vec3 zp = normalize(planet+dz/R);
			vec3 zm = normalize(planet-dz/R);
			float a = flight_height(xp,offset+dx,elevation(offset+dx,xp,spacing)) - flight_height(xm,offset-dx,elevation(offset-dx,xm,spacing));
			float b = flight_height(zp,offset+dz,elevation(offset+dz,zp,spacing)) - flight_height(zm,offset-dz,elevation(offset-dz,zm,spacing));
			smooth_normal = normalize(up-vec3(a,0.,b)/(2.*ds));
		}
		sunlit = 1.;
		if (dist < 40000. && bed > 0. && sunward.y>0.) {
			vec3 along = frame*vec3(sunward.x,0.,sunward.z);
			float reach = max(5.,spacing*2.);
			for (int i=0; i<7; i++) {
				float ridge = elevation(offset+along*reach,planet,max(spacing,reach*.035));
				sunlit = min(sunlit,smoothstep(-.045,.025,sunward.y+(bed-ridge)/reach));
				reach *= 3.4;
			}
			sunlit = mix(sunlit,1.,smoothstep(16000.,40000.,dist));
		}
		// The terrain node is centred on the eye. The double-precision
		// camera transform must not introduce another float translation.
		if (!IN_SHADOW_PASS) MODELVIEW_MATRIX[3] = vec4(0.,0.,0.,1.);
		VERTEX = ground;
		NORMAL = up;
		chart_position = chart_eye + chart_frame * ground;
	} else {
		lattice_vertex = 0.;
		// CUSTOM0.xyz is the integral cube address. Reduce it before applying
		// the local vertex offset, including on the opposite side of Earth.
		chart_position = 2.*(CUSTOM0.xyz - vec3(chart_tile)) + VERTEX;
		cut_depth = CUSTOM0.w;
		ground = transpose(chart_frame) * (chart_position - chart_eye);
		vec3 radial = ground + vec3(0., R + base + eye, 0.);
		planet = frame * normalize(radial);
		smooth_normal = transpose(chart_frame) * NORMAL;
		bed = base;
		sunlit = 1.;
		if (cut_depth < .3) {
			vec3 offset = frame * vec3(ground.x, 0., ground.z);
			bed = elevation(offset,planet,max(.003,length(ground)*.012));
		}
	}
}

// See EarthDigView._upload_cuts. Only the original surface inside a stroke
// is removed. The replacement surface extends beyond the opening on every
// side, so precision and raster coverage at a cube boundary cannot reveal sky.
vec4 dig_record(int index) {
	return texelFetch(dig_mask,ivec2(index & 255, index >> 8),0);
}

bool in_cut(vec3 point, float margin) {
	ivec3 delta = ivec3(floor(point*.5));
	ivec3 tile = chart_tile + delta;
	vec3 local = point - 2.*vec3(delta);
	ivec2 header = ivec2(dig_record(0).xy);
	int slot = ((tile.x * 73856093) ^ (tile.y * 19349663) ^ (tile.z * 83492791)) & header.x;
	for (int i=0; i<header.y; i++) {
		vec4 entry = dig_record(1+slot);
		if (entry.w == 0.) break;
		if (all(equal(ivec3(entry.xyz),tile))) {
			int address = int(entry.w);
			for (int j=address; j<textureSize(dig_mask,0).y*256; j++) {
				vec4 cut = dig_record(j);
				vec3 v = local - cut.xyz;
				float reach = abs(cut.w) + margin;
				if (dot(v,v) < reach*reach) return true;
				if (cut.w < 0.) break;
			}
			break;
		}
		slot = (slot+1) & header.x;
	}
	return false;
}

vec3 detail_sample(vec3 point, vec3 w) {
	return texture(detail_map, point.zy).rgb * w.x
		+ texture(detail_map, point.xz).rgb * w.y
		+ texture(detail_map, point.xy).rgb * w.z;
}

vec3 triplanar(sampler2D field, vec3 point, vec3 w) {
	return texture(field, point.zy).rgb * w.x
		+ texture(field, point.xz).rgb * w.y
		+ texture(field, point.xy).rgb * w.z;
}

vec3 excavation(vec3 turf, vec3 point, vec3 normal, vec4 material) {
	vec3 w = normal * normal;
	w *= w;
	w /= dot(w, vec3(1.));
	vec3 grit = triplanar(gravel, point * (320./512.), w);
	vec3 cliff = triplanar(rock, point * (192./512.), w);
	// Matter stores linear albedo and a treatment code in alpha (0 soil, .5 rock).
	vec3 tint = material.rgb;
	if (OUTPUT_IS_SRGB) tint = pow(tint, vec3(1. / 2.2));
	float strata = .91 + .09*sin(TAU*dot(point.xy,vec2(450.,2363.)/512.)+2.32*grit.r);
	vec3 earth = tint * (.38 + 1.38 * grit.r);
	vec3 stone = mix(tint * (.42 + 1.4 * cliff.r), cliff, .46) * strata;
	vec3 cut = mix(earth, stone, smoothstep(.08, .44, material.a));
	float exposed = smoothstep(.005, .065 + .075 * grit.r, cut_depth);
	cut *= .72 + .28 * exp(-cut_depth * .93);
	return mix(turf, cut, exposed);
}

vec3 ocean(vec3 ray,vec3 up,float d,vec2 p,float light,float time) {
	float shallow = exp(min(0.,bed)/75.);
	vec3 water = mix(vec3(.023,.09,.166),vec3(.045,.50,.54),shallow);
	float facing = clamp(-dot(up,ray),0.,1.);
	vec3 normal = up;
	if (d<36000.) {
		float lod = log2(1.+d*.012);
		vec2 a = p/128.;
		vec2 b = p/32.;
		vec2 ripple = vec2(textureLod(detail_map,a+vec2(.003,.008)*time,lod).r,
			textureLod(detail_map,b-vec2(.011,.014)*time,lod).r);
		ripple += .5*vec2(textureLod(detail_map,b*5.+time*.043,lod).r,
			textureLod(detail_map,a*16.-time*.031,lod).r);
		normal = normalize(up+vec3(ripple.x,0.,ripple.y)*.093*(1.-smoothstep(400.,32000.,d)));
		float foam = smoothstep(-2.,.1,bed+.64*ripple.x+.44*sin(bed*4.+time*1.8+ripple.y));
		water = mix(water,vec3(.8,.94,.93),foam);
	}
	vec3 reflected = reflect(ray,normal);
	float sparkle = max(0.,dot(reflected,sunward));
	vec3 sky_col = sky_light(reflected,0.,light);
	float fresnel = .068+.74*pow(1.-facing,4.);
	vec3 col = mix(water*(.075+.95*sqrt(max(light,0.))),sky_col,fresnel);
	return col+light_color(light)*(1.24*pow(sparkle,480.)+.34*pow(sparkle,40.))*smoothstep(-.05,.1,light);
}

void fragment() {
	// The lattice owns its square. The disc keeps a one-metre underlap inside
	// the rim so the hand-over can never open a seam.
	if (!dig_tile && lattice_on && lattice_vertex < .5) {
		// Discard the disc inside the lattice's actual outer square (centred at
		// lattice_win_center, not at the chart origin), with an 8 m underlap so
		// neither a hairline gap nor a floating-point rounding seam can open.
		vec3 pn = normalize(planet);
		float den = max(dot(pn,lattice_cb),1e-4);
		vec2 g = vec2(dot(pn,lattice_eb),dot(pn,lattice_nb))/den*R;
		vec2 d = abs(g-lattice_win_center);
		if (max(d.x,d.y) < GRID_HALF-8.) discard;
	}
	float d = max(.0001,length(ground));
	float turf_coverage = 0.;
	vec3 site = chart_position + vec3(chart_tile)*2.;
	bool patch_surface = all(greaterThan(site,hill_min)) && all(lessThan(site,hill_max));
	if (dig_active && d < 512.) {
		if (dig_tile) {
			if (!patch_surface && !in_cut(chart_position,.29)) discard;
		} else {
			// The curved planet and the local net differ by a fraction of a
			// pixel at grazing angles. Keep one quarter-cell of turf underlap.
			bool inside = all(greaterThan(site,hill_min+.0625)) && all(lessThan(site,hill_max-.0625));
			if (inside || in_cut(chart_position,.085)) discard;
		}
	} else if (dig_tile) discard;
	vec3 ray = ground/d;
	vec3 n = normalize(planet);
	vec3 up = transpose(frame)*n;
	float light = dot(up,sunward);
	float incidence = clamp(-dot(ray,up),0.,1.);
	vec2 uv = coords(n);
	float mip = max(0.,log2(d/2400000.));
	vec3 satellite = textureLod(earth_day,uv,mip).rgb;
	vec3 city = textureLod(earth_night,uv,mip).rgb;
	vec3 normal = normalize(smooth_normal);
	// Use field normals for the snow line. Triangle derivatives would
	// imprint the camera-centred tessellation on exposed ridges.
	// Reconstruct body-fixed metres locally. Avoid mod in the fragment
	// path so implicit texture derivatives remain continuous across wraps.
	vec3 surface_m = phase + frame * (ground + vec3(0.,base+eye,0.));
	vec3 weights = n*n;
	weights *= weights;
	weights /= dot(weights,vec3(1.));
	float close = 1.-smoothstep(12000.,125000.,d);
	float cloud = textureLod(weather,coords(normalize(n+frame*sunward*.001)),mip).r;
	vec3 color = satellite;
	float slope = clamp(dot(normal,up),0.,1.);
	if (close>0. && bed > -12.) {
		float temp = abs(n.y);
		float dry = smoothstep(.032,.103,satellite.r-satellite.b)*smoothstep(.35,.6,satellite.r);
		float mottling = detail_sample(surface_m/8192.,weights).r;
		float broad = detail_sample(surface_m/1024.,weights).r;
		float crag = 1.-smoothstep(.59,.86,slope+.047*broad);
		float line = 4870.-4350.*pow(temp,2.3)+mottling*95.+broad*41.;
		float snow = smoothstep(-375.,110.,bed-line-1950.*(1.-slope));
		crag = max(crag,smoothstep(1760.,2480.,bed+160.*mottling+70.*broad));
		snow = max(snow,smoothstep(.89,.98,temp)*smoothstep(.42,.8,satellite.b));
		// The observer sample is local. Fade into the distant satellite map.
		snow = max(snow,climate_snow*smoothstep(0.,3.,bed)*smoothstep(.4,.8,slope)*(1.-smoothstep(500.,2500.,d)));
		vec3 turf = triplanar(meadow,surface_m/8.,weights).rgb;
		vec3 hillside = triplanar(fields_tex,surface_m/128.,weights).rgb;
		vec3 soil = triplanar(gravel,surface_m/16.,weights).rgb;
		vec3 stone = triplanar(rock,surface_m/32.,weights);
		if (relief_mode > 0) {
			// Project onto the exposed face instead of smearing one UV
			// direction up a cliff. Both periods divide the phase wrap.
			vec3 body_normal = frame*normal;
			vec3 w = body_normal*body_normal;
			w *= w;
			w /= dot(w,vec3(1.));
			vec3 face = surface_m;
			float bend = detail_sample(surface_m/256.,weights).r;
			face += n*(1.8*bend + 3.2*broad);
			vec3 blocks = triplanar(rock,face/32.,w);
			vec3 chips = triplanar(rock,face.zyx/8.,w.zyx);
			stone = mix(blocks,chips,.22+.28*smoothstep(-.8,.9,bend));
			// Wind scours steep faces. Keep snow on shelves and break its
			// edge with the same mineral texture that shows through it.
			vec3 grit = triplanar(rock,face/2.,w);
			float grain_luma = dot(grit,vec3(.3,.5,.2));
			float near_face = 1.-smoothstep(55.,270.,d);
			stone = mix(stone,grit,.35*near_face);
			stone = stone*vec3(1.38,1.4,1.42)+vec3(.038,.039,.042);
			float ledge = slope + .22*(grain_luma-.24) + .042*bend;
			snow *= smoothstep(.62,.84,ledge);
			snow *= 1. - near_face*.22*(1.-smoothstep(.03,.27,grain_luma));
		}
		vec3 green = mix(vec3(.092,.164,.116),vec3(.465,.49,.265),smoothstep(-1.75,1.65,mottling+.47*broad));
		green *= mix(vec3(1.),hillside*2.24,.34);
		green = mix(green,turf*vec3(.92,1.03,.96),.75*(1.-smoothstep(7.,80.,d)));
		vec3 sand = vec3(.93,.735,.504)*(.83+.41*soil.r+.045*mottling);
		if (planet_material) {
			// Stable metre-scale litter, turf and gravel over satellite land cover.
			float patches = detail_sample(surface_m/32.,weights).r;
			float grit = detail_sample(surface_m/4.,weights).r;
			float shade = smoothstep(-.35,.38, satellite.g-satellite.r + .48*broad + .3*mottling);
			float litter = smoothstep(-.25,.32,patches+.24*grit+.35*shade-.22);
			vec3 humus = mix(vec3(.23,.15,.082),vec3(.087,.128,.052),shade);
			humus *= .60 + .85*soil.r + .18*grit;
			float scree = smoothstep(.08,.39,1.-slope+.075*patches+.052*grit);
			vec3 cover = mix(green,humus,litter*.79);
			cover = mix(cover,soil*vec3(.78,.71,.59),scree);
			float near_ground = 1.-smoothstep(145.,1150.,d);
			green = mix(green,cover,near_ground);
			sand *= 1. + near_ground*(.065*patches + .06*grit);
		}
		color = mix(green,sand,max(dry,1.-smoothstep(2.,13.,bed+broad*2.)));
		color = mix(color,stone*vec3(.97,1.,1.055)*(.88+.13*broad),crag);
		color = mix(color,vec3(.82,.88,.93)*(.92+.14*soil.r),snow);
		float flecks = detail_sample(surface_m/128.,weights).r;
		float forest_tint = smoothstep(-.54,.54,broad+.8*mottling)*(1.-max(max(snow,crag),dry));
		float grove = smoothstep(40.,310.,d)*(1.-smoothstep(1760.,2130.,bed))*forest_tint;
		color = mix(color,vec3(.082,.165,.107)*(.91+.21*flecks),grove*.8);
		color *= clamp(.99+.062*flecks+.034*detail_sample(surface_m/32.,weights).r,.65,1.22);
		vec2 dune = fract((surface_m.xz + surface_m.y*vec2(1.,-1.))/128.);
		float drift = sin(TAU*dot(dune,vec2(41.,61.)));
		float sand_ripples = sin(TAU*dot(dune,vec2(1080.,244.))+2.*flecks+drift);
		color *= 1.+dry*.062*sand_ripples*(1.-smoothstep(2.,10.,d));
		color = mix(satellite,color,close);
	}
	if (dig_tile) {
		vec3 stone_position = chart_position + 2.*vec3(chart_tile & ivec3(255));
		// A roof above an open entrance does not expose a vertical slice of
		// subsoil across the lawn. Blend only the level, unexcavated floor.
		float floor_weight = smoothstep(.76,.98,(chart_frame*normal).y)
			* (1.-smoothstep(.015,.14,abs(site.y)));
		float mouth = -site.z - 10. + .32*sin(1.3*site.x) + .18*sin(3.7*site.x+site.z);
		turf_coverage = patch_surface ? floor_weight*(1.-smoothstep(.3,4.2,mouth)) : 0.;
		color = mix(excavation(color, stone_position, chart_frame * normal, COLOR),color,turf_coverage);
		if (patch_surface && site.y > 0.) {
			vec3 w = abs(chart_frame*normal);
			w /= max(.001,w.x+w.y+w.z);
			vec3 hard = triplanar(rock,site*.27,w);
			float face = smoothstep(.08,.76,1.-abs((chart_frame*normal).y));
			color = mix(color,hard*vec3(.92,.86,.77),.68*face*(1.-smoothstep(.15,.6,cut_depth)));
			if (COLOR.a > .75) color = mix(color, COLOR.rgb*(.65 + hard.r),.65);
		}
	}
	float diffuse = mix(max(0.,light),max(0.,dot(normal,sunward)),close);
	float day = smoothstep(-.1,.12,light);
	vec3 sun = light_color(light);
	float shadow = (1.-.48*smoothstep(.1,.85,cloud))*sunlit;
	vec3 light_factor = mix(vec3(.18,.23,.34),vec3(.035),day)+vec3(.32,.39,.52)*day + sun*(.87*sqrt(diffuse)*shadow*day);
	surface_reflectance = color;
	color *= light_factor;
	color += vec3(.016,.028,.058)*(1.-day)*close;
	if (d>15000.) {
		float glint = pow(max(0.,dot(reflect(ray,up),sunward)),29.);
		float ocean_mask = smoothstep(.02,.15,satellite.b-satellite.r);
		vec3 blue = vec3(.023,.071,.137)+satellite*vec3(.31,.52,.57);
		blue = blue*light_factor+vec3(.68,.63,.57)*glint*day;
		color = mix(color,blue,ocean_mask*smoothstep(15000.,180000.,d));
	}
	color += city*vec3(1.1,.88,.67)*(1.-day)*smoothstep(12000.,90000.,d);
	float sea = 1.-smoothstep(-max(.7,d*.00085),max(.7,d*.00085),bed);
	sea *= 1.-smoothstep(33000.,240000.,d);
	// The water colour belongs to the exposed sea level, never the walls.
	if (dig_tile) sea *= 1.-smoothstep(.005,.1,cut_depth);
	if (sea>0.) color = mix(color,ocean(ray,up,d,surface_m.xz+surface_m.y*vec2(1.,-1.),light,TIME),sea);
	if (dig_tile) {
		// Soft local fill in shafts and galleries, fading with distance.
		float fill = .18+.50*max(0.,dot(normal,-ray));
		color += vec3(.27,.23,.19)*fill*(1.-turf_coverage)*smoothstep(.08,1.2,cut_depth)/(1.+d*d*.09);
	}
	color = air(color,ray,d,light,incidence);
	// Only the nearby part receives projected vegetation shadows.
	float local_light = (1.-smoothstep(52.,100.,d))*day*.63*(1.-sea);
	projected_sun = color*local_light;
	ALBEDO = vec3(1.);
	EMISSION = color*(1.-local_light);
	if (dig_tile && UV2.x > .01) {
		vec3 crack_pos = chart_position + vec3(chart_tile)*2.;
		float line = abs(fract(crack_pos.x*2.1 + crack_pos.z*.35 + sin(crack_pos.z*16.+crack_pos.y*9.)*.075 + sin(crack_pos.y*55.+crack_pos.z*23.)*.04)-.5);
		float damage = mix(.08,1.,smoothstep(.005,.012+UV2.x*.095,line));
		projected_sun *= damage;
		surface_reflectance *= damage;
	}
	NORMAL = normalize((VIEW_MATRIX*MODEL_MATRIX*vec4(dig_tile ? chart_frame * normal : normal,0.)).xyz);
}
void light() {
	// The sky is prelit. Local lamps illuminate bare soil even at night.
	if (LIGHT_IS_DIRECTIONAL) {
		// Preserve the original albedo modulation for directional shadows.
		DIFFUSE_LIGHT += projected_sun * projected_sun * ATTENUATION;
	} else {
		// Compress the close-range hotspot without flattening soil texture.
		vec3 beam = LIGHT_COLOR * ATTENUATION * max(dot(NORMAL,LIGHT),0.) / PI;
		float peak = max(beam.r,max(beam.g,beam.b));
		DIFFUSE_LIGHT += surface_reflectance * beam / (1. + peak * .85);
	}
}
