shader_type sky;
#include "res://scripts/simulation/celestial/celestial_stars.gdshaderinc"
uniform mat3 to_root;
uniform mat3 earth_fixed;
uniform mat3 moon_fixed;
uniform mat3 sun_fixed;
uniform vec4 earth;
uniform vec4 moon;
uniform vec4 sun;
uniform vec3 earth_light;
uniform vec3 moon_light;
uniform float pixel_angle;
uniform float solar_phase;
uniform sampler2D earth_map : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D moon_map : source_color, filter_linear_mipmap, repeat_enable;

float grain(vec3 p) {
	vec3 f = fract(p);
	f = f*f*(3.-2.*f);
	vec3 cell = floor(p);
	vec4 v = mix(vec4(
		celestial_star_hash3(cell).x,
		celestial_star_hash3(cell+vec3(1.,0.,0.)).x,
		celestial_star_hash3(cell+vec3(0.,1.,0.)).x,
		celestial_star_hash3(cell+vec3(1.,1.,0.)).x),
		vec4(celestial_star_hash3(cell+vec3(0.,0.,1.)).x,
		celestial_star_hash3(cell+vec3(1.,0.,1.)).x,
		celestial_star_hash3(cell+vec3(0.,1.,1.)).x,
		celestial_star_hash3(cell+vec3(1.,1.,1.)).x),f.z);
	return mix(mix(v.x,v.y,f.x),mix(v.z,v.w,f.x),f.y);
}

vec3 star_surface(vec3 ray, vec3 bg) {
	float facing = dot(ray,sun.xyz);
	if (facing <= 0.) return bg;
	vec3 plane = ray*facing-sun.xyz;
	float d = length(plane)/sun.w;
	float edge = max(pixel_angle/sun.w,0.00001);
	if (d > 2.8+edge) return bg;
	vec3 axis = sun_fixed*plane/max(length(plane),1.e-8);
	float streams = grain(axis*14.+solar_phase)+.4*grain(axis*51.-solar_phase);
	float height = max(0.,d-1.);
	vec3 halo = vec3(1.,.36,.08)*(.23*exp(-height*5.)*streams + .75*exp(-height*74.));
	if (d > 1.+edge) return bg+halo;
	float mu = sqrt(max(0.,1.-d*d));
	vec3 n = sun_fixed*(plane/sun.w-ray*mu);
	float footprint = edge * max(.00001, 1.-sun.w);
	float cells = mix(grain(n*54.+solar_phase),.5,smoothstep(.006,.025,footprint));
	cells += .47*mix(grain(n*240.-solar_phase),.5,smoothstep(.001,.006,footprint));
	cells += .25*mix(grain(n*900.),.5,smoothstep(.0003,.001,footprint));
	float spot = smoothstep(.13,.27,grain(n*8.)+.1*grain(n*37.));
	vec3 photosphere = mix(vec3(1.,.22,.018),vec3(1.55,1.23,.74),clamp(cells*.68,0.,1.));
	photosphere *= (.49+.69*mu)*(.34+.66*spot);
	if (footprint < .0008) {
		vec3 patch = n * 970. + .19*solar_phase;
		patch += .22*vec3(grain(patch*2.),grain(patch*2.+7.1),grain(patch*2.+19.3));
		float filament = grain(patch*4.+grain(patch*2.)*1.7);
		float grains = grain(patch*1.7+filament*.6);
		float fine = grain(patch*19.+2.*filament);
		float edge_heat = smoothstep(.15,.8,grains*.5+filament*.3+fine*.2);
		vec3 convection = mix(vec3(.32,.038,.004),vec3(1.5,1.02,.43),edge_heat);
		photosphere = mix(photosphere,convection*(.65+.48*mu)*(.45+.55*spot),.85*(1.-smoothstep(.0001,.0008,footprint)));
	}
	photosphere = mix(photosphere,vec3(1.7,1.58,1.32),smoothstep(.04,.45,edge));
	return mix(bg+halo,photosphere,1.-smoothstep(1.-edge,1.+edge,d));
}

vec3 globe(vec3 ray, vec3 bg, vec4 body, mat3 fixed_frame, vec3 light_dir, sampler2D albedo, bool air) {
	float facing = dot(ray,body.xyz);
	if (facing <= 0.) return bg;
	vec3 plane = ray*facing-body.xyz;
	float d = length(plane)/body.w;
	float edge = max(pixel_angle/body.w,.00001);
	if (d > 1.04+edge) return bg;
	float z = sqrt(max(0.,1.-d*d));
	vec3 n = plane/body.w-ray*z;
	vec3 p = fixed_frame*n;
	vec2 uv = vec2(.5+atan(-p.z,p.x+1.e-12)/TAU,acos(clamp(p.y,-1.,1.))/PI);
	float mip = max(0.,log2(float(textureSize(albedo,0).x)*edge/(TAU*max(z,.25))));
	float lit = max(0.,dot(n,light_dir));
	vec3 color = textureLod(albedo,uv,mip).rgb*(.018+lit*1.65);
	if (air) {
		vec3 rim = vec3(.16,.47,1.)*smoothstep(-.2,.3,dot(n,light_dir));
		color += rim*pow(1.-z,3.);
		bg += rim*exp(-max(d-1.,0.)*140.);
	}
	return mix(bg,color,1.-smoothstep(1.-edge,1.+edge,d));
}

void sky(){
	vec3 ray = normalize(to_root*EYEDIR);
	COLOR = vec3(0.);
	if (!AT_CUBEMAP_PASS) {
		vec3 c = star_surface(ray,celestial_stars(ray,max(pixel_angle,.0002)));
		if (earth.w/6371000. < moon.w/1737400.) {
			c = globe(ray,c,earth,earth_fixed,earth_light,earth_map,true);
			c = globe(ray,c,moon,moon_fixed,moon_light,moon_map,false);
		} else {
			c = globe(ray,c,moon,moon_fixed,moon_light,moon_map,false);
			c = globe(ray,c,earth,earth_fixed,earth_light,earth_map,true);
		}
		COLOR = c;
	}
}
