shader_type spatial;
render_mode cull_disabled;
uniform int stage = 0;
uniform float spacing = 10.0;
uniform float dip = .158;
varying vec3 pos;
varying vec3 slope;

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec3 d = vec3(1, 0, 0);
	return mix(mix(mix(hash(cell), hash(cell + d), f.x),
		mix(hash(cell + d.yxz), hash(cell + d.xxy), f.x), f.y),
		mix(mix(hash(cell + d.yzx), hash(cell + d.xyx), f.x),
		mix(hash(cell + d.yxx), hash(cell + vec3(1)), f.x), f.y), f.z);
}

void vertex() {
	pos = VERTEX;
	slope = NORMAL;
}

void fragment() {
	float m=noise3(pos*.028);
	float b=noise3(pos*.14);
	float a=noise3(pos*.74);
	float grain=noise3(pos*4.2);
	float fine=noise3(pos*25.);
	float pix = length(fwidth(pos));
	fine=mix(fine,.5,smoothstep(.024,.14,pix));
	grain=mix(grain,.5,smoothstep(.1,.57,pix));
	a=mix(a,.5,smoothstep(.76,2.,pix));
	float macro=noise3(pos*.0019)*.61+noise3(pos*.00053)*.39;
	m=mix(m,macro,smoothstep(2.,18.,pix));
	b=mix(b,noise3(pos*.006),smoothstep(1.,9.,pix));
	float fleck=.38*m+.27*b+.18*a+.12*grain+.05*fine;
	float grade=1.-clamp(slope.y,0.,1.);
	float stone=max(stage >= 6 ? COLOR.r : 0.0,smoothstep(.093,.36,grade+.16*(fleck-.5)));
	float layer=pos.y-.08*pos.x-dip*pos.z+.26*a+.055*grain;
	float bed=sin(layer*5.5)*.55+sin(layer*18.)*.23+sin(layer*1.14)*.22;
	vec3 granite=mix(vec3(.102,.096,.09),vec3(.39,.363,.319),.16+.58*b+.22*a);
	vec3 sandstone=mix(vec3(.18,.117,.08),vec3(.4,.31,.213),fleck);
	vec3 rock=mix(granite,sandstone,(stage >= 6 ? COLOR.b*.83 : 0.0));
	rock*=.61+.24*a+.23*grain+.23*fine+.18*bed;
	float patch=smoothstep(.28,.74,fleck+.07*grain+.1*(noise3(pos*.008)-.5));
	vec3 grass=mix(vec3(.049,.082,.032),vec3(.34,.30,.128),patch);
	grass=mix(grass,vec3(.224,.15,.076),smoothstep(.48,.72,.64*b+.36*m)*.46);
	grass*=.58+.47*grain+.31*fine;
	grass*=mix(1.,clamp(.84+.85*slope.x-.76*slope.z,.42,1.45),smoothstep(.6,5.,pix));
	vec3 paint=mix(grass,rock,stone)*(stage >= 6 ? COLOR.g : 1.0);
	if (stage == 1) {
		float height = (pos.y + 1825.12856) / spacing;
		float contour = abs(fract(height + .5) - .5);
		paint = mix(paint,vec3(.58,.58,.35),.44*(1.0-smoothstep(.0,.003+fwidth(height),contour)));
	}
	if (stage == 2) paint=mix(vec3(.04,.145,.125),vec3(.75,.49,.23),COLOR.r);
	if (stage == 3) paint=mix(vec3(.67,.15,.052),vec3(.028,.37,.41),COLOR.g);
	if (stage == 4) paint=mix(vec3(.06,.10,.13),vec3(.95,.38,.06),COLOR.b);
	if (stage == 5) paint=mix(vec3(.09,.115,.097),vec3(.04,.66,1.),sqrt(max(0.,COLOR.a)));
	if (stage > 1 && stage <= 5) EMISSION = paint*.26;
	if(stage == -1) {
		float far_mix=smoothstep(1300.,10500.,max(abs(pos.x),abs(pos.z)));
		vec3 radial=normalize(pos+vec3(0.,6372825.,0.));
		float rim=pow(1.-max(0.,dot(radial,normalize(CAMERA_POSITION_WORLD-pos))),3.);
		vec3 terrain=COLOR.rgb*COLOR.rgb*.88;
		float relief=noise3(radial*83.)*.45+noise3(radial*179.)*.3+noise3(radial*434.)*.25;
		terrain*=.76+relief*.51;
		terrain+=vec3(.008,.027,.066);
		terrain+=.13*smoothstep(.64,.83,relief)*smoothstep(55000.,720000.,length(pos));
		paint=mix(paint,terrain,far_mix);
		EMISSION=mix(terrain*.16,vec3(.15,.36,.67),rim)*far_mix;
	}
	ALBEDO=paint;
	vec3 side=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
	NORMAL=normalize(mix(NORMAL,side*sign(dot(side,NORMAL)),stone*.65));
	ROUGHNESS=.93;
}
