shader_type spatial;
render_mode cull_disabled;
uniform bool natural = true;
uniform bool drainage = false;
uniform float seed_shift;
varying float elevation;
varying float aspect;
uniform float blend = 1.0;
uniform vec4 edge_blend = vec4(1.);
uniform vec3 anchor;
uniform vec3 phase;
varying vec3 pos;
varying vec3 radial;
varying float bare;
varying float grade;

float hash3(vec3 p) {
	p=fract(mod(p,64.)*.1031);
	p+=dot(p,p.yzx+33.33);
	return fract((p.x+p.y)*p.z);
}
float noise3(vec3 p) {
	vec3 s=floor(p);
	vec3 f=fract(p);
	f=f*f*(3.-2.*f);
	vec3 d=vec3(1.,0.,0.);
	return mix(mix(mix(hash3(s),hash3(s+d),f.x),mix(hash3(s+d.yxz),hash3(s+d.xxy),f.x),f.y),
		mix(mix(hash3(s+d.yzx),hash3(s+d.xyx),f.x),mix(hash3(s+d.yxx),hash3(s+vec3(1.)),f.x),f.y),f.z);
}
void vertex(){
	vec4 limits=mix(edge_blend,vec4(1.),smoothstep(vec4(0.),vec4(.32),vec4(UV,1.-UV)));
	float weight=min(blend,min(min(limits.x,limits.y),min(limits.z,limits.w)));
	VERTEX += CUSTOM0.xyz*(1.-weight);
	NORMAL=normalize(mix(CUSTOM1.xyz,NORMAL,weight));
	COLOR=mix(CUSTOM2,COLOR,weight);
	pos=VERTEX+phase;
	vec3 up=normalize(VERTEX+anchor);
	radial=mat3(MODEL_MATRIX)*up;
	aspect=dot(mat3(MODEL_MATRIX)*(NORMAL-up),normalize(vec3(-.7,0.,.9)));
	// Local altitude without subtracting two radii in GPU single precision.
	float rise=dot(VERTEX,normalize(anchor));
	elevation=rise+(dot(VERTEX,VERTEX)-rise*rise)/12742000.;
	grade=1.-clamp(dot(NORMAL,up),0.,1.);
	bare=mix(CUSTOM1.w,CUSTOM0.w,weight);
}
// Irregular beds follow the planet, with broad changes of dip and
// colour. Noise inputs wrap at the same 4096 m as the tile phase.
float joints(vec3 p){
	vec3 cell=floor(p), f=fract(p);
	float first=8.,second=8.;
	for(int z=-1;z<=1;++z){
		for(int y=-1;y<=1;++y){
			for(int x=-1;x<=1;++x){
				vec3 id=vec3(float(x),float(y),float(z));
				vec3 a=fract(mod(cell+id,64.)*vec3(.1031,.1030,.0973));
				a+=dot(a,a.yxz+33.33);
				vec3 r=fract((a.xxy+a.yzz)*a.zyx);
				vec3 delta=id+.12+.76*r-f;
				float d=dot(delta,delta);
				second=min(second,max(d,first));
				first=min(first,d);
			}
		}
	}
	return sqrt(second)-sqrt(first);
}
vec3 outcrop(vec3 p,float broad,float block,float grain,float dust,float pix) {
	vec3 offset=vec3(11.,23.,37.)*seed_shift;
	float bend=noise3(p/32.+offset);
	float h=elevation+6.5*bend+1.75*block+.24*grain;
	float bed=noise3(vec3(h*.31,2.*broad,1.6*bend)+offset);
	float lens=noise3(vec3(h*.87,bend*3.,block*1.7)+offset.yzx);
	float strata=mix(bed,.5,smoothstep(1.5,7.,pix));
	float flake=mix(lens,.5,smoothstep(.5,2.,pix));
	vec3 rock=mix(vec3(.105,.108,.109),vec3(.40,.337,.259),
		smoothstep(.17,.85,strata*.67+broad*.33));
	rock*=.63+.33*grain+.29*dust+.21*flake;
	// Fade sub-decimetre grains before they shimmer during descent.
	float grit=.5;
	if(pix<.12){
		grit=mix(noise3(p*17.+offset),.5,smoothstep(.024,.12,pix));
		float fleck=mix(noise3(p*51.+offset),.5,smoothstep(.008,.042,pix));
		rock*=1.+.46*(grit-.5)+.37*(fleck-.5);
	}
	float parting=abs(flake-.37);
	float film=(1.-smoothstep(.013,.05+.08*pix,parting))*
		smoothstep(.36,.7,block)*(1.-smoothstep(.12,1.1,pix));
	// Voronoi bisectors produce interrupted planar joints, not contours.
	vec3 q=(p+offset+.032*(grit-.5)+vec3(.15*grain,.12*dust,.15*grain))/8.;
	float split=1.;
	if(pix<.55) split=joints(vec3(q.x+q.z,q.y*2.+q.x,q.z-q.x));
	float width=clamp(pix*.15,.005,.048);
	float fade=(1.-smoothstep(.09,.55,pix))*smoothstep(.33,.72,block+.20*grain)*smoothstep(.03,.17,grade);
	float opening=smoothstep(.18,.8,.55*dust+.45*grain);
	float crack=(1.-smoothstep(.001,.002+.011*opening+width,split))*fade*(.41+.75*opening);
	float chip=smoothstep(.012,.026,split)*(1.-smoothstep(.032,.065,split))*fade;
	return rock*(1.-.54*crack-.22*film+.15*chip);
}
void fragment(){
	float dist=length(VERTEX);
	vec3 world_to_eye=normalize((INV_VIEW_MATRIX*vec4(-VERTEX,0.)).xyz);
	float rim=pow(clamp(1.-dot(normalize(radial),world_to_eye),0.,1.),3.);
	vec3 color=COLOR.rgb;
	float near=1.-smoothstep(17000.,130000.,dist);
	float wet=1.-smoothstep(.25,.68,COLOR.a);
	float stone=0.;
	vec3 sphere=normalize(pos+anchor-phase);
	float haze=noise3(sphere*74.)*.45+noise3(sphere*157.)*.34+noise3(sphere*319.)*.21;
	color*=.71+.48*haze;
	if(near>0.){
		float broad=noise3(pos/64.);
		float a=noise3(pos/8.);
		float b=noise3(pos);
		float c=noise3(pos*5.);
		float pix=length(fwidth(pos));
		c=mix(c,.5,smoothstep(.08,.48,pix));
		b=mix(b,.5,smoothstep(.6,3.,pix));
		a=mix(a,.5,smoothstep(5.,20.,pix));
		float variation=.46*broad+.28*a+.17*b+.09*c;
		stone=max(bare,smoothstep(.092,.32,grade+.18*(variation-.5)));
		vec3 mineral;
		if(natural){
			mineral=outcrop(pos,broad,a,b,c,pix);
			stone=max(bare,smoothstep(.059,.24,grade+.14*(variation-.5)));
		}else{
			float bed=dot(pos,vec3(1.,.5,-.25))*6.2831853+.6*b;
			mineral=mix(vec3(.18,.154,.128),vec3(.39,.34,.295),variation);
			mineral*=.57+.31*a+.23*b+.17*c+.095*sin(bed);
		}
		vec3 grass=mix(vec3(.076,.115,.044),vec3(.33,.30,.129),smoothstep(.25,.78,variation));
		grass*=.58+.32*b+.25*c+.22*a;
		grass=mix(grass,color*.52,smoothstep(.55,.84,color.b));
		if(drainage){
			float cover_noise=noise3(pos/16.+vec3(9,1,6));
			float meadow=smoothstep(.23,.77,.44*broad+.28*cover_noise+.18*a+.1*b);
			float sunlit=smoothstep(-.21,.30,aspect);
			vec3 cover=mix(vec3(.114,.206,.133),vec3(.40,.336,.209),
				smoothstep(.19,.96,.59*meadow+.50*sunlit));
			grass=mix(cover,color,.40)*(.75+.17*cover_noise+.25*a+.20*b+.10*c);
			grass*=mix(.89,1.22,sunlit);
			stone*=mix(1.,.12,smoothstep(200.,950.,dist))+.65*smoothstep(.13,.42,grade);
			stone=clamp(stone,0.,1.);
		}
		vec3 local=mix(grass,mineral,stone);
		color=mix(color,local,near*(1.-wet)*.87);
	}
	vec3 side=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
	// Resolve sharp facets nearby. At range the regular preview triangles
	// otherwise show up as rows of alternating light and shadow.
	float facets=mix(natural?.48:.58,.18,smoothstep(130.,440.,dist));
	NORMAL=normalize(mix(NORMAL,sign(dot(side,NORMAL))*side,facets*stone));
	ALBEDO=color;
	ROUGHNESS=mix(.92,.47,wet);
	EMISSION=mix(vec3(.012,.021,.047),vec3(.16,.34,.59),rim)*smoothstep(85000.,650000.,dist);
}
