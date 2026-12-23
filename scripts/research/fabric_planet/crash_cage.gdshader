shader_type spatial;
render_mode cull_disabled;
uniform vec4 paint : source_color;
uniform float glow;
uniform mat3 part_axes;
uniform vec3 part_origin;
uniform vec3 extent;
uniform vec3 shift;
uniform vec3 compression;
uniform vec3 delta[27];
uniform float heat_scale;
uniform bool heat;
#include "blender_clearcoat.gdshaderinc"
uniform bool smooth_body = false;
uniform int finish = 0;
varying float intensity;

vec3 layer(int i,vec3 t) {
	return mix(mix(delta[i],delta[i+1],t.x),mix(delta[i+3],delta[i+4],t.x),t.y);
}

void vertex() {
	vec3 p = part_axes*VERTEX+part_origin;
	vec3 u = clamp(2.0*p/extent+vec3(1.0),vec3(0.0),vec3(2.0));
	vec3 cell = min(floor(u),vec3(1.0));
	int i = int(dot(cell,vec3(1.0,3.0,9.0)));
	vec3 t = u-cell;
	vec3 offset = mix(layer(i,t),layer(i+9,t),t.z);
	vec3 move = offset-shift;
	if (length(compression)>0.0) {
		vec3 axis = normalize(compression);
		move -= compression*(dot(p+move,axis)/dot(extent,abs(axis)));
	}
	VERTEX += transpose(part_axes)*move;
	intensity = clamp(length(offset)*heat_scale,0.0,1.0);
}

void fragment() {
	vec3 n = cross(dFdx(VERTEX),dFdy(VERTEX));
	if (smooth_body && intensity<0.001) {
		NORMAL = dot(NORMAL,VIEW)<0.0 ? -NORMAL : NORMAL;
	} else if (dot(n,n)>1e-15) {
		n = normalize(n);
		NORMAL = dot(n,VIEW)<0.0 ? -n : n;
	}
	vec3 ramp = mix(vec3(0.04,0.20,0.32),vec3(0.03,0.94,0.82),smoothstep(0.0,0.3,intensity));
	ramp = mix(ramp,vec3(1.0,0.69,0.08),smoothstep(0.3,0.6,intensity));
	ramp = mix(ramp,vec3(1.0,0.06,0.01),smoothstep(0.6,0.96,intensity));
	ALBEDO = heat ? ramp : paint.rgb;
	EMISSION = heat ? ramp*0.25 : paint.rgb*glow;
	ROUGHNESS = 0.48;
	METALLIC = 0.18;
	if (!heat && finish != 0) {
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		SPECULAR = 0.0;
		EMISSION = lyra_finish(paint.rgb,NORMAL,VIEW,finish == 2);
	}
}
