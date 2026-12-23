shader_type sky;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/air.gdshaderinc"

uniform mat3 render_to_tangent = mat3(1.0);

uniform sampler2D moon_map : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 moon_disc;
uniform mat3 moon_frame;
uniform vec3 moon_light;
uniform float pixel_angle;

// A pixel footprint around the actual limb keeps a three-pixel Moon
// visible at normal FOV without enlarging it. Use the same face and
// phase as the terrain renderer on the other side of the handoff.
vec3 moon(vec3 ray, vec3 background, float height) {
	float radius = moon_disc.w;
	vec3 axis = moon_disc.xyz;
	float alignment = dot(ray,axis);
	if (radius <= 0. || alignment <= 0.) return background;
	vec3 normal = ray*alignment - axis;
	float d = length(normal);
	float edge = max(pixel_angle*.62,1.e-7);
	if (d >= radius + edge) return background;
	float z = sqrt(max(0.,1.-d*d/(radius*radius)));
	vec3 n = normalize(normal/radius - ray*z);
	float mip = max(0.,log2(float(textureSize(moon_map,0).x)*pixel_angle/(TAU*radius*max(z,.32))));
	vec3 albedo = textureLod(moon_map,coords(moon_frame*n),mip).rgb;
	float daylight = max(0.,dot(n,moon_light));
	float sun = 1.04*daylight/(daylight+.55*z+.04);
	vec3 surface = albedo*(.49+1.10*daylight);
	float air = exp(-max(height,0.)/11500.);
	vec3 contrast = clamp(albedo*(.14+1.47*sun),vec3(0.),vec3(.97));
	vec3 daytime = mix(background,vec3(.96,.98,1.),contrast);
	return mix(background,mix(surface,daytime,air),1.-smoothstep(radius-edge,radius+edge,d));
}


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
			// Outside Earth's atmosphere use the same deep-space sky as
			// the lunar renderer. Neither sun should pop at the handoff.
			float solar = length(ray-moon_light)/.00465;
			float edge_px = pixel_angle/.00465;
			vec3 distant = vec3(1.,.975,.93)*(2.*(1.-smoothstep(1.-edge_px,1.+edge_px,solar))+.11*exp(-solar*.64));
			space = mix(space,distant,smoothstep(75000.,8000000.,h));
		}
		vec3 rim = mix(vec3(.08,.33,.83),vec3(.54,.83,1.),exp(-edge/7700.));
		vec3 col = sky_light(ray,h,sunward.y)+space;
		col = mix(col,rim,limb);
		COLOR = clouds(moon(ray,col,h),ray,1.e9,h);
	}
}
