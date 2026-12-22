shader_type spatial;
varying vec2 p;
float hash(vec2 q){
	vec3 s=fract(q.xyx*vec3(.1031,.1030,.0973));
	s+=dot(s,s.yzx+33.33);
	return fract((s.x+s.y)*s.z);
}
float n(vec2 s){
	vec2 i=floor(s), a=fract(s);
	a=a*a*(3.0-2.0*a);
	return mix(mix(hash(i),hash(i+vec2(1,0)),a.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1)),a.x),a.y);
}
void vertex(){p=VERTEX.xz;}
void fragment(){
	float t=n(p*1.7)+0.41*n(p*6.0)+0.24*n(p*17.0);
	float g=0.36*n(p*66.0)+0.38*n(p*140.0)+0.26*n(p*320.0);
	vec3 dirt=mix(vec3(0.27,0.23,0.185),vec3(0.52,0.43,0.35),smoothstep(0.15,1.46,t));
	dirt=mix(dirt,vec3(0.29,0.28,0.16),smoothstep(0.97,1.5,t)*smoothstep(1.3,3.0,length(p)));
	ALBEDO=dirt*(0.42+0.95*g)*(0.47+0.53*smoothstep(0.43,1.2,length(p*vec2(0.81,1.0))));
	ROUGHNESS=1.0;
}
