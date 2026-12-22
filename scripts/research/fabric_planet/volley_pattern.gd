extends RefCounted
## Stable target assignments shared by the range and loopback clients.
static func aim(slot: int,count: int,pattern: String) -> Vector3:
	var p := Vector2(1.4,1.45)
	match pattern:
		"near":
			p += Vector2(slot%4-1.5,slot/4-(ceili(count/4.0)-1)*0.5)*0.060
		"spread":
			p += Vector2((slot%4-1.5)*0.64,(slot/4-(ceili(count/4.0)-1)*0.5)*0.55)
	return Vector3(p.x,p.y,0.30)
