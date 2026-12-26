shader_type spatial;
render_mode cull_disabled;
uniform bool preview_box = false;
uniform float deck_scale = 1.0;
varying vec3 world;
void vertex(){
	#include "tower_coordinates.gdshaderinc"
}
float hash2(vec2 p){
	return fract(52.982*fract(dot(p,vec2(0.06711056,0.00583715))));
}
float noise(vec2 p){
	vec2 i=floor(p);
	vec2 f=smoothstep(vec2(0.),vec2(1.),fract(p));
	return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),
		mix(hash2(i+vec2(0,1)),hash2(i+vec2(1,1)),f.x),f.y);
}
void fragment(){
	vec2 p = world.xy;
	float course = floor(p.y*3.0);
	p.x += hash2(vec2(course,1.0))*1.6;
	vec2 coord = p*vec2(1.42,3.0);
	vec2 edge = abs(fract(coord)-0.5);
	float grout = smoothstep(0.45,0.49,max(edge.x,edge.y));
	float tone = 0.72+0.24*hash2(floor(coord))+0.22*noise(p*24.0)+0.13*noise(p*120.);
	ALBEDO = vec3(.66,.45,.29)*tone*(1.0-grout*.6)*mix(.54,1.,smoothstep(.0,.30,world.z));
	ROUGHNESS = .94;
}
