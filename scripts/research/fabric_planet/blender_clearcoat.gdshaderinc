// Analytic sky and horizon reflection, independent of the range's light probes.
vec3 lyra_finish(vec3 pigment, vec3 n, vec3 view, bool glass) {
	n = normalize(n);
	if (dot(n,view)<0.0) n = -n;
	vec3 r = reflect(-view,n);
	float sky = smoothstep(-0.15,0.75,r.y);
	float edge = pow(1.0-clamp(dot(n,view),0.0,1.0),3.0);
	float soft = exp(-pow(abs(r.y-0.51+0.17*r.x)*5.0,2.0));
	float strip = exp(-pow(abs(r.y-0.55+0.17*r.x)*28.0,2.0));
	float horizon = smoothstep(-0.07,0.09,r.y);
	float sun = clamp(dot(n,normalize(vec3(-0.52,0.81,0.37))),0.0,1.0);
	if (glass) {
		return vec3(0.006,0.012,0.023) + vec3(0.13,0.235,0.33) *
			(0.17*horizon+0.31*sky+edge+0.13*soft+0.04*strip);
	}
	vec3 body = pigment * (0.29+sun*0.58+sky*0.32+0.21*horizon+0.15*soft);
	return body + vec3(0.64,0.81,0.95)*(0.026*sky+0.099*soft+0.19*strip+0.34*edge);
}
