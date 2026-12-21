shader_type spatial;
render_mode cull_disabled;
uniform vec4 base : source_color;
uniform bool stone;
uniform bool local_plate = false;
varying vec3 world;
void vertex(){
	world = local_plate ? VERTEX : (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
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
	float tint=0.87+0.14*noise(p*4.0)+0.16*(noise(p*71.0)-0.5);
	if(stone){
		float seam=sin(14.*p.y+5.*noise(p*1.4)+2.*p.x);
		tint+=0.24*(noise(p*9.)-0.5)-0.19*smoothstep(0.8,1.,seam);
	}else{
		vec2 hole=mod(world.xy+vec2(0.36,0.08),vec2(1.2,1.0))-vec2(0.6,0.5);
		tint-=0.32*(1.0-smoothstep(0.015,0.029,length(hole)));
	}
	ALBEDO=base.rgb*tint*mix(0.47,1.0,smoothstep(0.03,0.30,world.z));
	ROUGHNESS=0.93;
}
