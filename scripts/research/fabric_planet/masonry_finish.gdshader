shader_type spatial;
render_mode cull_disabled;
varying vec3 local;
varying vec3 face;
void vertex(){
	local = VERTEX;
	face = NORMAL;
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
	vec2 size=vec2(0.75,0.375);
	vec2 grid=clamp(local.xy,vec2(0.0001),vec2(5.9999,2.9999))/size;
	grid.x+=0.5*mod(floor(grid.y),2.);
	vec2 p=local.xy+vec2(0.3,0.84)*local.z;
	vec2 dist=(0.5-abs(fract(grid)-0.5))*size;
	if(abs(face.x)>0.9){dist.x=0.5;}
	if(abs(face.y)>0.9){dist.y=0.5;}
	float d=min(dist.x,dist.y)+(noise(p*80.)-0.5)*0.004;
	float grain=noise(p*98.);
	float color=hash2(floor(grid)+3.);
	float edge=smoothstep(0.004,0.012,d);
	float bevel=(1.-smoothstep(0.010,0.021,d))*sign(fract(grid.y)-0.5);
	float tint=0.73+0.24*color+0.09*noise(p*9.)+0.17*(grain-0.5)+0.12*bevel;
	vec3 concrete=mix(vec3(0.47,0.46,0.43),vec3(0.41,0.45,0.47),color);
	concrete*=1.-0.40*smoothstep(0.83,0.97,grain);
	vec3 mortar=vec3(0.10,0.105,0.11)*(0.6+noise(p*65.));
	ALBEDO=mix(mortar,concrete*tint,edge)*mix(0.55,1.,smoothstep(0.,0.30,local.z));
	ROUGHNESS=0.95;
}
