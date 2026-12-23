uniform mat3 part_axes;
uniform vec3 part_origin;
uniform vec3 extent;
uniform vec3 shift;
uniform vec3 compression;
uniform vec3 delta[27];
uniform float heat_scale;
uniform bool heat;
varying float intensity;

vec3 layer(int i,vec3 t) {
	return mix(mix(delta[i],delta[i+1],t.x),mix(delta[i+3],delta[i+4],t.x),t.y);
}

vec4 bent_vertex(vec3 vertex_position) {
	vec3 p = part_axes*vertex_position+part_origin;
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
	vertex_position += transpose(part_axes)*move;
	return vec4(vertex_position,clamp(length(offset)*heat_scale,0.0,1.0));
}
