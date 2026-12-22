shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform vec3 origin;
uniform vec3 pigment : source_color = vec3(1.0);
uniform bool scan = false;
varying vec3 pos;
float hash3(vec3 p) {
	p = fract(p * vec3(0.1031,0.11369,0.13787));
	p += dot(p,p.yzx+19.19);
	return fract((p.x+p.y)*p.z);
}
float noise3(vec3 p) {
	vec3 i=floor(p);
	vec3 f=fract(p);
	f=f*f*(3.0-2.0*f);
	vec3 d=vec3(0.0,1.0,0.0);
	return mix(mix(mix(hash3(i),hash3(i+d.yxx),f.x),mix(hash3(i+d.xyx),hash3(i+d.yyx),f.x),f.y),
		mix(mix(hash3(i+d.xxy),hash3(i+d.yxy),f.x),mix(hash3(i+d.xyy),hash3(i+d.yyy),f.x),f.y),f.z);
}
void vertex(){
	pos=(VERTEX+origin)/0.52;
}
void fragment(){
	float cloud = noise3(pos*2.45);
	float grains = noise3(pos*10.0);
	float fleck = noise3(pos*43.0);
	float grit = noise3(pos*118.0);
	float scale = pos.y+0.31*pos.x+0.16*pos.z+0.17*cloud+0.032*grains;
	float vein = abs(fract(scale*1.42)-0.5);
	float fissure = abs(fract((pos.x-0.49*pos.y+pos.z*0.62)*1.12+cloud*0.28+grains*0.05)-0.5);
	float layer = 0.5+0.5*sin(43.0*scale+1.4*grains);
	vec3 base = mix(vec3(0.19,0.235,0.275),vec3(0.51,0.48,0.43),smoothstep(0.14,0.91,cloud));
	base=mix(base,vec3(0.72,0.50,0.30),0.49*COLOR.r);
	base*=0.46+0.65*grains+0.18*layer+0.25*fleck;
	base*=0.65+0.55*grit+0.19*fleck;
	base=mix(base,vec3(0.86,0.80,0.64),0.48*(1.0-smoothstep(0.005,0.021,vein)));
	base*=0.59+0.41*smoothstep(0.0,0.012,fissure);
	base*=mix(0.58+0.42*smoothstep(0.0,0.54,pos.y),1.0,COLOR.r);
	float crack=1.0-smoothstep(0.003,0.012+0.021*COLOR.g,COLOR.b);
	base*=1.0-0.9*crack*smoothstep(0.0,0.3,COLOR.g);
	if(scan){base=mix(base,vec3(0.13,0.95,0.8),0.90*crack);}
	ALBEDO=base*pigment;
	ROUGHNESS=0.93;
	SPECULAR=0.19;
}
