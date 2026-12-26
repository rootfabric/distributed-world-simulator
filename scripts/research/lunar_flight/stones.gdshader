shader_type spatial;
render_mode cull_disabled, unshaded;
uniform vec3 sunward;
#include "res://scripts/research/lunar_flight/surface.gdshaderinc"
uniform mat3 render_to_tangent = mat3(1.);
uniform bool pad_active;
uniform vec3 pad_eye;
uniform mat3 pad_frame;
#include "res://scripts/research/lunar_flight/voxel_mask.gdshaderinc"
uniform float span;
uniform mat3 rock_map;
uniform mat3 rock_basis;
uniform vec2 rock_phase;
uniform float rock_weight;
uniform sampler2D stone_map : repeat_enable, filter_linear_mipmap_anisotropic;
varying float tint;
varying vec3 local_pos;
varying vec3 coarse;
varying float embedded;

void vertex() {
	vec2 cell = (fract(INSTANCE_CUSTOM.xy - travel/span + .5)-.5)*span;
	vec3 tangent = rock_map * vec3(cell.x,0.,cell.y);
	// Second-order radial correction along the dropped axis.
	vec2 pos = tangent.xz - rock_map[1].xz * (dot(tangent,tangent)/(2.*radius*rock_map[1].y));
	float fade = rock_weight*(1.-smoothstep(.325,.49,length(vec3(pos,eye))/span));
	if (fade > 0.) {
		vec2 site = (rock_phase + cell)/16.;
		float deposit = textureLod(bed,site,4.).a;
		float scale = mix(.72,1.28,smoothstep(.37,.63,deposit + .19*(INSTANCE_CUSTOM.z-.5)));
		float size_m = length(MODEL_MATRIX[0].xyz)*scale;
		vec3 shift = vec3(pos.x,0.,pos.y);
		float dist = length(pos);
		float spacing = terrain_spacing(dist);
		vec3 up = normalize(vec3(pos.x,radius,pos.y));
		vec3 delta = frame * vec3(pos.x,-dot(pos,pos)/(2.*radius),pos.y);
		float h = elevation(delta, frame*up,spacing);
		shift.xz *= 1.+h/radius;
		shift.y = h-base-eye-dot(pos,pos)/(2.*radius);
		if (pad_active) {
			vec3 anchor = pad_eye + pad_frame * shift;
			float grade = 1.-smoothstep(77.,155.,length(anchor.xz));
			anchor.y *= 1.-grade;
			shift = transpose(pad_frame)*(anchor-pad_eye);
			// Keep the landing zone and editable voxels clear of decorative rocks.
			vec2 edge = abs(anchor.xz - vec2(-25.,-15.)) - vec2(38.,28.);
			fade *= smoothstep(0.,5.,max(edge.x,edge.y));
		}
		if (dig_active && in_cut(chart_eye+pad_frame*shift,.18+size_m)) fade = 0.;
		mat3 local_model = render_to_tangent * mat3(MODEL_MATRIX);
		// Vary the fracture plane, tilt and burial separately on each fragment.
		vec3 rock = VERTEX;
		vec2 seed = INSTANCE_CUSTOM.zw;
		vec3 abs_pos = abs(rock);
		// Subrounded block interrupted by uneven planes and weathered ridges.
		rock *= mix(1.,1./max(max(abs_pos.x,abs_pos.z),abs_pos.y),.44);
		rock *= .83 + .13*seed.y;
		rock -= vec3(.74,.57,-.36)*max(0.,dot(rock,vec3(.74,.57,-.36))-.46-seed.x*.34);
		vec3 plane = normalize(vec3(INSTANCE_CUSTOM.z-.5,.58,INSTANCE_CUSTOM.w-.5));
		rock -= plane*max(0.,dot(rock,plane)-(.43+.32*INSTANCE_CUSTOM.w));
		rock.x += rock.y*(INSTANCE_CUSTOM.w-.5)*.6;
		rock *= 1.+.078*sin(dot(rock,vec3(4.,7.,2.))+seed.x*51.)
			+.05*cos(dot(rock,vec3(7.,-2.,6.))+seed.y*19.);
		float chip = textureLod(stone_map,rock.xy*.49+rock.z*.18+seed,3.).b;
		rock *= 1.+(chip-.5)*.25;
		vec3 piece = local_model * rock * scale * fade;
		piece.y -= size_m * fade * (.048 + .17*INSTANCE_CUSTOM.z);
		local_pos = piece + vec3(INSTANCE_CUSTOM.z, INSTANCE_CUSTOM.w, INSTANCE_CUSTOM.x)*6.;
		coarse = normalize(transpose(inverse(local_model))*NORMAL);
		embedded = smoothstep(-.09,.25,piece.y/max(.001,size_m));
		VERTEX = inverse(local_model) * (rock_basis*piece + shift);
		tint = .33 + .24*INSTANCE_CUSTOM.w;
	} else {
		VERTEX = vec3(0.);
	}
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	if (dot(facet,VIEW)<0.) { facet = -facet; }
	vec3 face = transpose(rock_basis)*render_to_tangent * mat3(INV_VIEW_MATRIX)*facet;
	vec3 n = normalize(mix(face,normalize(coarse),.72));
	vec3 weights = n*n;
	weights *= weights;
	weights /= dot(weights,vec3(1.));
	vec3 uv = local_pos/.52;
	vec4 a = texture(stone_map,uv.zy);
	vec4 b = texture(stone_map,uv.xz);
	vec4 c = texture(stone_map,uv.xy);
	vec3 slopes = weights.x*vec3(0.,a.g-.5,a.r-.5)
		+ weights.y*vec3(b.r-.5,0.,b.g-.5) + weights.z*vec3(c.r-.5,c.g-.5,0.);
	float fleck = dot(weights,vec3(a.a,b.a,c.a))-.5;
	float strata = texture(bed,vec2(local_pos.x + local_pos.z,local_pos.y*2.6)/1.45).a;
	float flake = texture(stone_map,uv.xy*.31 + uv.z*vec2(.12,-.25)).a;
	n = normalize(n-slopes*1.88);
	n = rock_basis*n;
	float diffuse = max(0.,dot(n,sunward));
	float power = (.103 + 1.48*sqrt(diffuse)) * mix(.43,1.,embedded);
	power *= smoothstep(-.25,.1,sunward.y)*.94+.06;
	power += headlamp(sunward.y,length(VERTEX),dot(n,render_to_tangent*mat3(INV_VIEW_MATRIX)*VIEW));
	vec3 color = mix(vec3(.98,.96,.93),vec3(.94,.95,1.),embedded*.58);
	ALBEDO = color * mix(tint,.34,(1.-embedded)*.62)*power*clamp(.44+strata*.52+flake*.66+fleck*1.37,.32,1.64);
}
