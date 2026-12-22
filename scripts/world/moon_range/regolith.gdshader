shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
uniform sampler2D bed : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D grit : repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 pos;
varying vec3 slope;

void vertex() {
	// Reconstruct the same metric coordinates across every two-metre tile.
	pos = VERTEX + CUSTOM0.xyz * 2.;
	slope = NORMAL;
}

void fragment() {
	vec3 n = normalize(slope);
	vec3 w = pow(abs(n),vec3(4.));
	w /= max(.001,w.x+w.y+w.z);
	vec4 a = texture(bed,pos.zy/16.);
	vec4 b = texture(bed,pos.xz/16.);
	vec4 c = texture(bed,pos.xy/16.);
	vec4 layer = a*w.x+b*w.y+c*w.z;
	mat2 turn = mat2(vec2(.8,.6),vec2(-.6,.8));
	vec4 chips = texture(grit,turn*pos.xz/3.2 + vec2(.07,.43))*w.y
		+ texture(grit,pos.zy/3.2)*w.x + texture(grit,pos.xy/3.2)*w.z;
	vec4 powder = texture(grit,pos.zx/.5 + .16*(layer.rg-.5))*w.y + texture(grit,pos.yz/.5)*w.x
		+ texture(grit,pos.yx/.5)*w.z;
	vec3 bump = vec3(0.,a.g-.5,a.r-.5)*w.x + vec3(b.r-.5,0.,b.g-.5)*w.y
		+ vec3(c.r-.5,c.g-.5,0.)*w.z;
	vec2 grain = (chips.rg-.5)*.93 + (powder.gr-.5)*.72;
	bump += vec3(grain.x,grain.y,grain.x)*.6;
	float tone = clamp(.98+.32*(layer.a-.5)+.45*(chips.a-.5)+.55*(powder.a-.5),.54,1.36);
	float mineral = dot(COLOR.rgb,vec3(.3,.6,.1));
	float fracture = abs(fract(dot(pos,vec3(2.7,.65,-.28))+.36*chips.a)-.5);
	float crack = (1.-smoothstep(.008,.016+.064*UV2.x,fracture))*smoothstep(.0,.2,UV2.x);
	vec3 albedo = vec3(.99,.98,.96) * (.093 + mineral*.88) * tone * (1.-.86*crack);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(normalize(n-bump),0.)).xyz);
	ALBEDO = albedo;
	// Match sunlit regolith at the apron and fade into the exposed rock.
	vec2 rim = min(pos.xz - vec2(-54.,-36.),vec2(-8.,-6.) - pos.xz);
	float edge = (1.-smoothstep(.5,4.,min(rim.x,rim.y))) * smoothstep(.8,.98,n.y);
	ALBEDO = mix(albedo,vec3(.62,.60,.57)*tone,edge);
	EMISSION = albedo * mix(.065,.28,smoothstep(10.,14.,-pos.z));
	ROUGHNESS = .96;
}
