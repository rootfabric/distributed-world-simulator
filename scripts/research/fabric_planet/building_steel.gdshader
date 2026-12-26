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
	vec2 uv = world.xy;
	vec2 edge = abs(mod(uv+0.375,0.75)-0.375);
	float seam = 1.-smoothstep(0.002,0.018,min(edge.x,edge.y));
	float rivet = 1.-smoothstep(0.012,0.025,length(edge-vec2(.062)));
	float panel = .85+0.10*noise(uv*vec2(9.,190.))+.09*hash2(floor(uv/.75));
	float dent = clamp((.30-world.z)*4.0,0.,1.);
	ALBEDO = mix(vec3(.34,.57,.76),vec3(.11,.21,.28),dent)*panel*(1.-seam*.62)+.42*rivet;
	ROUGHNESS = .42+dent*.31;
	METALLIC = .38;
}
