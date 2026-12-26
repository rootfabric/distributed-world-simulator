shader_type sky;
#include "res://scripts/research/earth_flight/common.gdshaderinc"
#include "res://scripts/research/earth_flight/air.gdshaderinc"
#include "res://scripts/simulation/celestial/celestial_stars.gdshaderinc"

uniform mat3 render_to_tangent = mat3(1.0);

uniform sampler2D moon_map : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 moon_disc;
uniform float solar_radius = .00465;
uniform mat3 moon_frame;
uniform vec3 moon_sun_dir = vec3(0.,1.,0.);
uniform float pixel_angle;
uniform float star_intensity = 1.0;

// Sphere normal n is reconstructed in ray space; moon_sun_dir is the unit
// vector from Moon to Sun in the same space. Phases come from N.L on the
// textured sphere, never from pre-baked phase textures or CPU phase scaling.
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
	float ndl = clamp(dot(n,moon_sun_dir),-1.,1.);
	float lit = max(0.,ndl);
	float phase_light = pow(lit,.85)*(.85+.35*z)+.022;
	vec3 lit_col = albedo*phase_light*2.2;
	float space_t = smoothstep(25000.,80000.,height);
	float day_wash = smoothstep(-0.02,0.3,sunward.y)*(1.-space_t);
	vec3 col = mix(lit_col,background+lit_col*.35,day_wash*.65);
	return mix(background,col,1.-smoothstep(radius-edge,radius+edge,d));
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
		float limb = exp(-edge/22000.)*smoothstep(0.,.05,-ray.y)*smoothstep(1500.,20000.,h)*smoothstep(-.16,.17,light);
		float disc = length(ray-sunward);
		vec3 space = vec3(1.,.96,.87)*(1.-smoothstep(solar_radius-.0007,solar_radius+.0007,disc)+.035*exp(-disc*36.));
		if (moon_disc.w > 0.) {
			// Outside Earth's atmosphere use the same deep-space sky as
			// the lunar renderer. Neither sun should pop at the handoff.
			float solar = length(ray-sunward)/solar_radius;
			float edge_px = pixel_angle/solar_radius;
			vec3 distant = vec3(1.,.975,.93)*(2.*(1.-smoothstep(1.-edge_px,1.+edge_px,solar))+.11*exp(-solar*.64));
			space = mix(space,distant,smoothstep(75000.,8000000.,h));
		}
		vec3 rim = mix(vec3(.08,.33,.83),vec3(.54,.83,1.),exp(-edge/7700.));
		vec3 col = sky_light(ray,h,sunward.y)+space;
		float night_stars = 1.-smoothstep(-0.19,-0.04,sunward.y);
		float star_vis = max(night_stars,smoothstep(30000.,100000.,h))*smoothstep(-0.005,0.025,ray.y);
		if (star_vis * star_intensity > 0.001) {
			float pangle = max(pixel_angle,0.0002);
			float horizon_ext = mix(0.35,1.,clamp(abs(ray.y)*1.6,0.,1.));
			vec3 star_col = celestial_stars(ray, pangle);
			col += star_col * star_vis * horizon_ext * star_intensity;
		}
		col = mix(col,rim,limb);
		COLOR = clouds(moon(ray,col,h),ray,1.e9,h);
	}
}
