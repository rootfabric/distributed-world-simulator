uniform sampler2D weather : filter_linear_mipmap, repeat_enable;
uniform float cloud_amount = 1.0;

vec3 sky_light(vec3 ray, float height, float light) {
	float mu = max(0.,dot(ray,sunward));
	float thick = exp(-max(height,0.)/9200.);
	float horizon = pow(1.-clamp(abs(ray.y),0.,1.),4.);
	vec3 day = mix(vec3(.185,.43,.735),vec3(.765,.855,.93),horizon);
	vec3 sunset = mix(vec3(.12,.20,.39),vec3(.92,.43,.20),horizon*(.45+.55*mu));
	vec3 col = mix(sunset,day,smoothstep(-.025,.32,light));
	col += vec3(1.,.86,.62)*(.16*pow(mu,9.)+.28*pow(mu,128.));
	return mix(vec3(.033,.064,.12)+vec3(.044,.054,.07)*horizon,col,smoothstep(-.17,.05,light))*thick;
}

// Approximate a spherical volume by integrating along a clipped ray segment.
// The fine noise lives in Earth coordinates, including while crossing the deck.
vec3 clouds(vec3 background, vec3 ray, float limit, float height) {
	float r = R+height;
	float t = -r*ray.y;
	float top = t*t+(6500.-height)*(R+6500.+r);
	if (top <= 0.) return background;
	float entry = max(0.,t-sqrt(top));
	float exit_t = min(limit,t+sqrt(top));
	float bottom = t*t+(2700.-height)*(R+2700.+r);
	if (bottom>0.) {
		if (height<2700.) entry = max(entry,t+sqrt(bottom));
		else if (t>0.) exit_t = min(exit_t,t-sqrt(bottom));
	}
	if (exit_t<=entry) return background;
	float mid = (entry+exit_t)*.5;
	vec3 point = normalize(vec3(0.,r,0.)+ray*mid);
	float light = dot(point,sunward);
	float lod = max(0.,log2(mid/3000000.));
	vec3 normal = frame*point;
	float cover = textureLod(weather,coords(normal),lod).r;
	float opacity = smoothstep(.028,.89,cover);
	float self = .84+.16*cover;
	if (mid<195000.) {
		float sum = 0.;
		float shade = 0.;
		float stride = (exit_t-entry)*.125;
		for (int i=0;i<8;i++) {
			vec3 p = vec3(0.,r,0.) + ray*(entry+(float(i)+.5)*stride);
			float z = clamp((length(p)-R-2700.)/3800.,0.,1.);
			vec3 g = frame*p;
			float density = textureLod(weather,coords(normalize(g)),0.).r;
			vec2 u = (g.xz + g.y*vec2(.47,-.65))/48000.;
			float billow = textureLod(detail_map,u,0.).r*.12 + textureLod(detail_map,u*4.,.5).r*.051;
			float sample_d = smoothstep(.15,.67,density+billow-.38*abs(2.*z-1.))*min(1.,5.*min(z,1.-z));
			float portion = (1.-sum)*(1.-exp(-stride*.00118*sample_d));
			shade += portion*(.54+.55*z);
			sum += portion;
		}
		float fade = smoothstep(80000.,195000.,mid);
		self = mix(shade/max(.001,sum),self,fade);
		opacity = mix(sum,opacity,fade);
	}
	vec3 lit = mix(vec3(.42,.54,.68),light_color(light),self);
	lit *= .11+.99*smoothstep(-.095,.22,light);
	lit += vec3(.14,.16,.19)*pow(max(0.,dot(sunward,ray)),8.)*smoothstep(-.15,.2,light);
	float fog = (1.-exp(-entry/65000.))*exp(-max(height-6500.,0.)/18000.);
	return mix(background,lit,clamp(opacity*cloud_amount,0.,1.)*(1.-fog));
}

vec3 air(vec3 color, vec3 ray, float range_m, float light, float incidence) {
	float height = base+eye;
	float density = exp(-max(0.,height)/9600.);
	float day = smoothstep(-.15,.14,light);
	float haze = 1.-exp(-range_m/19600.);
	float grazing = pow(1.-clamp(incidence,0.,1.),3.4);
	vec3 high = mix(vec3(.086,.26,.54),vec3(.4,.73,1.),grazing)*day;
	vec3 mixed = mix(color,high,haze*(.119+.78*grazing)*(1.-density));
	mixed = mix(mixed,sky_light(ray,0.,light),haze*density);
	return clouds(mixed,ray,range_m,height);
}
