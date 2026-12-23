shader_type spatial;
render_mode cull_disabled, unshaded, blend_mix, shadows_disabled;

#include "blender_cage.gdshaderinc"

uniform bool bent = false;
uniform int count = 0;
uniform vec4 marks[4];
uniform vec3 axes[4];
varying vec3 rest;

void vertex() {
	rest = VERTEX;
	intensity = 0.0;
	if (bent) {
		vec4 q = bent_vertex(VERTEX);
		VERTEX = q.xyz;
		intensity = q.w;
	}
}

float rand1(float x) {
	return fract(sin(x*67.231)*1742.43);
}

// Compute splinters in the original tangent plane. Only fragments of the
// surviving surface can show a mark, including after the cage moves.
float fracture(vec3 p, vec3 axis, float radius, float seed, float pixel) {
	vec3 u = normalize(cross(axis, abs(axis.y)<0.9 ? vec3(0,1,0) : vec3(1,0,0)));
	vec2 q = vec2(dot(p,u),dot(p,cross(axis,u)));
	float d = length(q);
	float r = d / radius;
	float angle = atan(q.y,q.x+0.000001) + seed;
	float sector = angle*1.59154943;
	float spoke = floor(sector+0.5);
	float h = rand1(mod(spoke,10.0)+seed);
	float lateral = (sector-spoke)*d*0.6283185;
	float trail = 0.004*sin(24.0*r+h*13.0)+0.002*sin(68.0*r+h*29.0);
	float trunk = abs(lateral+trail);
	float spur = abs(lateral-trail+(r-0.30)*0.075);
	float width = 0.0013+pixel*0.45;
	float line = (1.0-smoothstep(0.0,width,trunk))*(1.0-smoothstep(0.39+h*0.4,0.58+h*0.42,r));
	line = max(line,(1.0-smoothstep(0.0,width,spur))*smoothstep(0.29,0.34,r)*(1.0-smoothstep(0.43,0.68,r)));
	float ring = abs(d-radius*(0.16+0.025*sin(angle*7.0)+0.014*sin(angle*16.0)));
	return max(line,max(1.0-smoothstep(0.004,0.014,d),0.70*(1.0-smoothstep(0.0,width,ring))));
}

void fragment() {
	vec3 n = normalize(NORMAL);
	float edge = pow(1.0-clamp(abs(dot(n,VIEW)),0.0,1.0),3.0);
	float sky = smoothstep(-0.28,0.87,reflect(-VIEW,n).y);
	float damage = 0.0;
	float pixel = min(0.014,length(fwidth(rest)));
	for (int i=0; i<count; i++) {
		vec3 delta_p = rest-marks[i].xyz;
		if (length(delta_p)<marks[i].w) {
			damage = max(damage,fracture(delta_p,axes[i],marks[i].w,float(i)*1.79+0.72,pixel));
		}
	}
	vec3 base = vec3(0.019,0.069,0.103) + vec3(0.18,0.30,0.39)*(0.47*sky+edge);
	ALBEDO = mix(heat ? vec3(0.08+intensity,0.31,0.47) : base,vec3(0.78,0.97,1.0),damage);
	ALPHA = mix(0.29+0.12*sky+0.43*edge,0.98,damage);
}
