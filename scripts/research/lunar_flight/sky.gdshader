shader_type sky;
#include "res://scripts/simulation/celestial/celestial_stars.gdshaderinc"

uniform sampler2D earth : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D clouds : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 sun_dir;
uniform vec3 earth_sun_dir = vec3(1.,0.,0.);
uniform vec3 earth_dir;
uniform vec3 north;
uniform float earth_radius;
uniform float sun_radius;
uniform float pixel_angle;
uniform float star_intensity = 1.0;
uniform float longitude;

uniform mat3 render_to_tangent = mat3(1.);
void sky() {
	vec3 ray = render_to_tangent * EYEDIR;
	COLOR = vec3(0.);
	if (!AT_CUBEMAP_PASS) {
		COLOR = celestial_stars(ray, max(pixel_angle, 0.0002)) * (0.85 * star_intensity);
		float solar = length(ray-sun_dir)/sun_radius;
		float edge = pixel_angle/sun_radius;
		float disc = 1. - smoothstep(1.-edge,1.+edge,solar);
		COLOR += vec3(1.,.975,.93)*(disc*2. + .11*exp(-solar*.64));

		float separation = length(ray-earth_dir);
		if (separation < earth_radius+pixel_angle) {
			// Front intersection with a unit sphere; offset is relative to
			// the disc centre so precision holds for a sub-degree radius.
			vec3 v = (ray*dot(ray,earth_dir) - earth_dir)/earth_radius;
			float r2 = dot(v,v);
			float z = sqrt(max(0.,1.-r2));
			vec3 n = normalize(v - ray*z);
			vec3 east = normalize(cross(north,-earth_dir));
			vec3 up = cross(-earth_dir,east);
			vec2 uv = vec2(.5 + longitude + atan(dot(n,east),dot(n,-earth_dir))/TAU,
				acos(clamp(dot(n,up),-1.,1.))/PI);
			float mip = max(0.,log2(2048.*pixel_angle/(TAU*earth_radius*max(z,.25))));
			vec3 land = textureLod(earth,uv,mip).rgb;
			float cover = textureLod(clouds,uv,mip).r;
			float daylight = max(0.,dot(n,earth_sun_dir));
			vec3 blue = vec3(.04,.22,.55);
			vec3 surface = mix(land,vec3(.95),smoothstep(0.,.66,cover));
			vec3 air = blue*(.04 + .60*pow(1.-z,2.4));
			vec3 lit = (surface + air) * (vec3(.033) + 1.65*sqrt(daylight));
			float alpha = 1. - smoothstep(earth_radius-pixel_angle,earth_radius+pixel_angle,separation);
			COLOR = mix(COLOR,lit,alpha);
		}
	}
}
