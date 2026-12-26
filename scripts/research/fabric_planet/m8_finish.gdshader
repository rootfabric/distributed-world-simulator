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
	vec2 p=world.xy+world.z*vec2(0.13,0.9);
	float tint=0.9+0.1*noise(p*5.0)+0.1*(noise(p*88.0)-0.5);
	vec2 joint=abs(mod(world.xy+0.75,vec2(1.5))-0.75);
	tint-=0.11*(1.0-smoothstep(0.004,0.014,min(joint.x,joint.y)));
	vec2 hole=mod(world.xy,vec2(0.75))-vec2(0.375);
	tint-=0.47*(1.0-smoothstep(0.016,0.032,length(hole)));
	ALBEDO=vec3(0.78,0.72,0.60)*tint*mix(0.62,1.0,smoothstep(0.03,0.30,world.z));
	ROUGHNESS=0.93;
}
