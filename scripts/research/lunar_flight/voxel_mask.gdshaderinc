uniform sampler2D dig_mask : filter_nearest, repeat_disable;
uniform bool dig_active = false;
uniform ivec3 chart_tile;
uniform vec3 chart_eye;

vec4 dig_record(int index) {
	return texelFetch(dig_mask,ivec2(index & 255, index >> 8),0);
}

bool in_cut(vec3 point, float margin) {
	ivec3 delta = ivec3(floor(point*.5));
	ivec3 tile = chart_tile + delta;
	vec3 local = point - 2.*vec3(delta);
	ivec2 header = ivec2(dig_record(0).xy);
	int slot = ((tile.x * 73856093) ^ (tile.y * 19349663) ^ (tile.z * 83492791)) & header.x;
	for (int i=0; i<header.y; i++) {
		vec4 entry = dig_record(1+slot);
		if (entry.w == 0.) break;
		if (all(equal(ivec3(entry.xyz),tile))) {
			int address = int(entry.w);
			for (int j=address; j<textureSize(dig_mask,0).y*256; j++) {
				vec4 cut = dig_record(j);
				vec3 v = local - cut.xyz;
				float reach = abs(cut.w) + margin;
				if (dot(v,v) < reach*reach) return true;
				if (cut.w < 0.) break;
			}
			break;
		}
		slot = (slot+1) & header.x;
	}
	return false;
}
