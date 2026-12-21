const float R = 6371000.;
uniform mat3 frame;
uniform vec3 sunward;
uniform float eye;
uniform float base;
uniform sampler2D detail_map : filter_linear_mipmap, repeat_enable;

vec2 coords(vec3 n) {
	return vec2(.5 + atan(-n.z, n.x + 1.e-12)/TAU,
		clamp(acos(clamp(n.y,-1.,1.))/PI,.000123,.999877));
}
vec3 light_color(float cos_sun) {
	return mix(vec3(1.,.44,.21),vec3(1.,.976,.935),smoothstep(.0,.39,cos_sun));
}
