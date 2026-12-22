shader_type spatial;
render_mode cull_disabled, unshaded;
uniform int kind;
uniform vec3 tint : source_color;
uniform bool heat;
varying vec3 pos;
varying vec3 slope;

void vertex() {
	pos = VERTEX;
	slope = NORMAL;
}

float grain(vec2 p) {
	return fract(sin(dot(p,vec2(41.37,53.23)))*7919.31);
}

void fragment() {
	vec3 n = normalize(slope);
	vec3 r = reflect(-VIEW, normalize(NORMAL));
	float scratch = grain(floor(pos.xy*vec2(7.0,1280.0)));
	float fine = grain(floor(pos.xy*640.0));
	float band = 0.5+0.5*sin(4.2*pos.y-1.4*pos.x+0.6);
	vec3 base = tint;
	float light = 0.39+0.42*band+0.16*scratch+0.08*fine;
	light *= clamp(0.36+dot(n,normalize(vec3(-0.52,0.5,0.72))),0.12,1.50);
	float sheen = pow(max(0.0,1.0-abs(r.y+0.34*r.x-0.38)),8.0);
	float rim = pow(1.0-max(0.0,n.z),2.0);
	vec3 rgb = base*light*(1.0-0.8*COLOR.g)+vec3(0.42*sheen+rim*0.22);
	rgb += vec3(0.38,0.34,0.30)*smoothstep(0.73,1.0,COLOR.b);
	if (kind == 1) {
		float flute = 0.94+0.06*cos(580.0*pos.x);
		rgb = base*light*flute*(0.91+0.12*fine)+vec3(0.25,0.19,0.09)*COLOR.b;
	} else if (kind == 3) {
		float fleck = grain(floor(pos.xy*112.0));
		float rock = grain(floor(pos.xy*32.0));
		rgb = base*(0.64+0.28*fleck+0.22*rock+0.17*fine)*clamp(0.25+dot(n,normalize(vec3(-0.5,0.65,0.75))),0.12,1.4);
		rgb *= max(0.15,1.0-0.46*COLOR.r-4.0*COLOR.g);
	}
	if (heat) {
		float value = clamp(0.55*COLOR.r+COLOR.g*1.9,0.0,1.0);
		rgb = mix(vec3(0.04,0.14,0.22),vec3(0.05,0.88,0.81),smoothstep(0.0,0.28,value));
		rgb = mix(rgb,vec3(1.0,0.52,0.06),smoothstep(0.28,0.75,value));
		rgb = mix(rgb,vec3(1.0,0.06,0.01),smoothstep(0.75,1.0,value));
	}
	ALBEDO = rgb;
}
