shader_type sky;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/air.gdshaderinc"

uniform mat3 render_to_tangent = mat3(1.0);

uniform sampler2D moon_map : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 moon_disc;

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
		if (moon_disc.w > 0.) {
			vec3 axis = moon_disc.xyz;
			vec3 limb_offset = (ray - axis) / moon_disc.w;
			float d = length(limb_offset);
			if (d < 1.) {
				vec3 n = normalize(limb_offset - axis*sqrt(max(0.,1.-d*d)));
				vec3 east = normalize(cross(axis,abs(axis.x)<.95 ? vec3(1.,0.,0.) : vec3(0.,0.,1.)));
				vec3 p = vec3(-dot(n,axis),dot(n,cross(east,axis)),dot(n,east));
				vec3 albedo = textureLod(moon_map,coords(p),5.).rgb;
				space += albedo * (.13 + 1.25*max(0.,dot(n,sunward))) * (1.-smoothstep(.90,1.,d));
			}
		}
		vec3 rim = mix(vec3(.08,.33,.83),vec3(.54,.83,1.),exp(-edge/7700.));
		vec3 col = sky_light(ray,h,sunward.y)+space;
		col = mix(col,rim,limb);
		COLOR = clouds(col,ray,1.e9,h);
	}
}
