shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/terrain.gdshaderinc"

uniform float growth;
uniform sampler2D forest_land : source_color, filter_linear_mipmap;
uniform float plane_scale = 1.;
uniform mat3 tangent_to_world;
uniform vec2 travel;
uniform vec4 chart_to_local = vec4(1.,0.,0.,1.);
uniform float span;
uniform int kind;
varying vec3 color;
varying float broadleaf;
varying vec3 local;
varying float distance_m;

void vertex() {
	broadleaf = step(.43,INSTANCE_CUSTOM.w);
	vec2 p = (fract(INSTANCE_CUSTOM.xy-travel/span+.5)-.5)*span;
	p = chart_to_local.xy*p.x + chart_to_local.zw*p.y;
	vec3 offset = frame*vec3(p.x,0.,p.y);
	vec3 n = normalize(frame[1]+offset/R);
	float h = elevation(offset,n,kind==3 ? max(.5,length(p)*.012) : .2);
	float fade = 1.-smoothstep(kind==0?.13:.32,.49,length(vec3(p,eye))/span);
	fade *= plane_scale;
	if (kind==3) {
		float grove = textureLod(detail_map,INSTANCE_CUSTOM.xy*13.,1.).r;
		fade *= mix(smoothstep(145.,285.,length(p)),1.,smoothstep(650.,950.,eye)) * (1.43+.52*fract(INSTANCE_CUSTOM.w*3.17));
		fade *= smoothstep(-.68,.1,grove);
		h -= dot(p,p)/(2.*R);
	}
	float forest = 1.-smoothstep(1730.,2180.,h+INSTANCE_CUSTOM.z*195.);
	if (kind==3) {
		// Sample the hillside itself. The biome under a moving camera may
		// be a bare summit even when the opposite valley supports forest.
		vec3 land = textureLod(forest_land,coords(n),0.).rgb;
		float arid = smoothstep(.035,.12,land.r-land.b)*smoothstep(.36,.62,land.r);
		float ice = smoothstep(.52,.83,min(land.r,min(land.g,land.b)));
		float latitude = abs(n.y);
		float line = mix(4300.,3000.,smoothstep(.35,.77,latitude));
		line *= 1.-smoothstep(.79,.96,latitude);
		float habitat = (1.-arid)*(1.-ice)*smoothstep(4.,18.,h);
		habitat *= 1.-smoothstep(line-540.,line+80.,h+INSTANCE_CUSTOM.z*140.);
		fade *= smoothstep(INSTANCE_CUSTOM.z,INSTANCE_CUSTOM.z+.065,habitat*(.49+.45*smoothstep(.54,.68,latitude)*(1.-smoothstep(.81,.9,latitude))));
	} else if (kind!=2) {
		float density = pad_radii.y > 0. ? smoothstep(INSTANCE_CUSTOM.z,INSTANCE_CUSTOM.z+.04,growth) : growth;
		fade *= forest*smoothstep(3.,9.,h)*density;
	}
	if (kind==1) fade *= INSTANCE_CUSTOM.w;
	if (kind==2) fade *= smoothstep(.15,1.2,h);
	// Keep the graded test range and its excavations clear of scatter.
	if (pad_radii.y > 0.) fade *= smoothstep(pad_radii.y,pad_radii.y+40.,length(pad_delta+offset));
	vec3 shape = VERTEX;
	if (kind==3) shape.xz *= 1.12+broadleaf*1.15;
	vec3 v = (MODEL_MATRIX*vec4(shape,0.)).xyz;
	if (kind==0) v.x += .12*max(0.,v.y)*sin(TIME*1.7+p.x*.8+p.y*.34);
	if (kind==2) v *= .8+.4*fract(sin(dot(VERTEX,vec3(41.,32.,13.)))*77.);
	local = VERTEX;
	distance_m = length(p);
	vec3 relative = vec3(p.x,h-base-eye,p.y)+v*fade;
	if (pad_radii.y > 0.) {
		// MVP parents this layer to a rotating camera-relative frame.
		// The surface origin is the eye. Project the displacement directly:
		// adding a planet-sized translation first discards sub-metre motion.
		vec3 delta = tangent_to_world*vec3(p.x,h-base-eye,p.y) + v*fade;
		vec3 view = mat3(VIEW_MATRIX)*delta;
		if (IN_SHADOW_PASS) view += MODELVIEW_MATRIX[3].xyz;
		POSITION = PROJECTION_MATRIX * vec4(view,1.);
	} else {
		POSITION = PROJECTION_MATRIX*VIEW_MATRIX*vec4(relative,1.);
	}
	float day = smoothstep(-.13,.14,sunward.y);
	vec3 albedo = vec3(.52,.48,.425);
	if (kind==0) albedo = mix(vec3(.155,.245,.064),vec3(.445,.475,.229),smoothstep(-.02,.18,v.y));
	if (kind==1 || kind==3) {
		albedo = mix(vec3(.08,.162,.105),vec3(.205,.296,.18),smoothstep(-1.,1.,dot(normalize(v.xz+vec2(.01)),sunward.xz)));
		if (UV.x>1.5) albedo = vec3(.28,.186,.13);
		albedo *= .62+.48*fract(v.y*.73+.6*length(v.xz));
	}
	if (kind==3) {
		albedo = mix(vec3(.105,.24,.18),vec3(.22,.36,.115),broadleaf);
		albedo *= (1.28-.48*UV.x)*(.87+.36*INSTANCE_CUSTOM.z);
	}
	if (kind==0 && INSTANCE_CUSTOM.b<.045 && UV.x>1.5) albedo = vec3(.99,.78,.37);
	color = albedo*(.73+.37*INSTANCE_CUSTOM.w)*(.055+day);
	NORMAL = vec3(0.,1.,0.);
}
void fragment() {
	vec3 pigment = color;
	if ((kind==1 || kind==3) && UV.x<1.5) {
		vec2 p = (local.xz+local.y*vec2(.34,.65))*.18;
		float tuft = texture(detail_map,p*2.).r+.57*texture(detail_map,p*7.).r;
		tuft += .24*sin(UV.x*96.+abs(UV.y-.5)*35.);
		float width = abs(UV.y-.5)*2.;
		if (kind==3) {
			vec2 crown = vec2(width,UV.x-.48);
			if (length(crown) > mix(.74,.42,broadleaf)+.065*tuft && width>.035) discard;
		}
		if (tuft < -1.28 + width*1.08 - smoothstep(36.,156.,distance_m)) discard;
		pigment *= clamp(1.+tuft*.23,.6,1.38);
	}
	if (kind==2) {
		vec2 p = (local.xz+local.y*.66)*.23;
		pigment *= .85+.16*texture(detail_map,p).r+.09*texture(detail_map,p*4.).r;
		pigment *= .66+.48*dot(normalize(local),sunward);
	}
	ALBEDO = pigment;
	EMISSION = pigment*.76;
}
void light() {
	DIFFUSE_LIGHT += ALBEDO*ATTENUATION*.58;
}
