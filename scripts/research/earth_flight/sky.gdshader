shader_type sky;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/air.gdshaderinc"

uniform mat3 render_to_tangent = mat3(1.0);

void sky() {
	COLOR = vec3(0.);
	if (!AT_CUBEMAP_PASS) {
		vec3 ray = render_to_tangent * EYEDIR;
		float h = base+eye;
		float r = R+h;
		float t = max(0.,-r*ray.y);
		vec3 closest = vec3(0.,r,0.) + t*ray;
		float edge = max(0.,length(closest)-R);
		float light = dot(normalize(closest),sunward);
		float limb = exp(-edge/14900.)*smoothstep(0.,.075,-ray.y)*smoothstep(-.16,.17,light);
		float disc = length(ray-sunward);
		vec3 space = vec3(1.,.96,.87)*(1.-smoothstep(.0040,.0054,disc)+.035*exp(-disc*36.));
		vec3 rim = mix(vec3(.08,.33,.83),vec3(.54,.83,1.),exp(-edge/7700.));
		vec3 col = sky_light(ray,h,sunward.y)+space;
		col = mix(col,rim,limb);
		COLOR = clouds(col,ray,1.e9,h);
	}
}
