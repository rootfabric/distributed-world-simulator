shader_type spatial;
uniform bool stone;
varying vec3 pos;
void vertex() {
	pos = VERTEX;
}
float noise_at(vec2 cell) {
	vec3 p = fract(cell.xyx*vec3(.1031,.1030,.0973));
	p += dot(p,p.yzx+33.33);
	return fract((p.x+p.y)*p.z);
}
void fragment() {
	vec2 uv = pos.xy+vec2(0.,pos.z);
	float grain = noise_at(floor(uv*410.))-.5;
	float fleck = noise_at(floor(uv*68.))-.5;
	float brush = noise_at(floor(uv*vec2(6.,900.)))-.5;
	float finish = stone ? .20*grain+.17*fleck : .06*grain+.12*brush;
	ALBEDO = COLOR.rgb*(1.+finish);
	ROUGHNESS = stone ? .94 : .36;
	METALLIC = stone ? 0. : .25;
}
