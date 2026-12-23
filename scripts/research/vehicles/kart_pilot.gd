extends CharacterBody3D
## Driver root stays at the feet on foot and follows the seat frame when mounted.
const P = preload("kart_shapes.gd")
const INK := "182938"
const SUIT := "166373"
const IVORY := "fff1cf"
const SUN := "f48329"
var collider := CollisionShape3D.new()
var hips := Node3D.new()
var helmet := Node3D.new()
var limbs := []
var phase := 0.0


func _ready() -> void:
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.8
	capsule.radius = .28
	collider.shape = capsule
	collider.position.y = .90
	add_child(collider)
	add_child(hips)
	hips.position.y = .91
	P.oval(hips,Vector3.ZERO,Vector3(.32,.27,.41),INK)
	P.rod(hips,Vector3.UP*.02,Vector3.UP*.43,.17,SUIT).scale.z = 1.16
	P.oval(hips,Vector3.UP*.41,Vector3(.34,.26,.5),SUIT)
	P.rod(hips,Vector3.UP*.01,Vector3.UP*.084,.174,INK).scale.z = 1.2
	P.box(hips,Vector3(-.172,.32,0),Vector3(.015,.08,.35),IVORY)
	P.rod(hips,Vector3.UP*.47,Vector3.UP*.59,.104,INK)
	hips.add_child(helmet)
	helmet.position.y = .689
	P.oval(helmet,Vector3.ZERO,Vector3(.386,.396,.372),IVORY)
	P.oval(helmet,Vector3(.087,.014,0),Vector3(.284,.217,.355),"142639")
	P.oval(helmet,Vector3(.11,.055,0),Vector3(.246,.054,.326),"456d7c")
	P.oval(helmet,Vector3(.078,-.09,0),Vector3(.286,.111,.326),IVORY)
	P.oval(helmet,Vector3.ZERO,Vector3(.393,.401,.069),SUN)
	for side in [-1,1]:
		P.rod(helmet,Vector3(0,0,.175*side),Vector3(0,0,.197*side),.052,INK)
		var parts := []
		for i in 4:
			parts.append(P.rod(hips,Vector3.ZERO,Vector3.UP,[.076,.067,.096,.078][i],SUIT if i<2 else INK))
		for i in 4:
			var diameter: float = [.16,.142,.176,.14][i]
			parts.append(P.oval(hips,Vector3.ZERO,Vector3.ONE*diameter,[SUIT,INK,INK,INK][i]))
		parts.append(P.oval(hips,Vector3.ZERO,Vector3(.268,.144,.151),"222e39"))
		parts.append(P.rod(hips,Vector3.ZERO,Vector3.UP,.072,IVORY))
		limbs.append(parts)
	pose(null,0)


func _bone(mesh: MeshInstance3D,a: Vector3,b: Vector3) -> void:
	mesh.transform = Transform3D(Basis(Quaternion(Vector3.UP,a.direction_to(b))).scaled_local(
		Vector3(1,a.distance_to(b),1)),a.lerp(b,.5))


func pose(car: Node3D,travel: float) -> void:
	phase += travel*5.2
	hips.position.y = 0 if car else .91+(.022*absf(sin(phase)) if travel>0 else 0.0)
	for i in 2:
		var side := 2*i-1
		var swing := side*sin(phase) if travel>0 else 0.0
		var shoulder := Vector3(0,.422,.223*side)
		var hand := Vector3(.07-.245*swing,-.068+.036*absf(swing),.288*side)
		var hip := Vector3(0,0,.112*side)
		var knee := hip+Vector3(.065+.151*swing,-.398,0)
		var foot := hip+Vector3(.29*swing,-.81+.09*maxf(0,side*cos(phase)) if travel>0 else -.81,0)
		if car:
			hand = hips.to_local(car.grips[i].global_position)
			knee = Vector3(.375,.074,.165*side)
			foot = Vector3(.61,-.182,.169*side)
		# Two-link reach with an outward/downward elbow pole.
		var axis := shoulder.direction_to(hand)
		var pole := Vector3(-.45,-1,.56*side).slide(axis).normalized()
		var elbow := shoulder.lerp(hand,.5)+pole*sqrt(maxf(0,.325*.325-shoulder.distance_squared_to(hand)*.25))
		var p: Array = limbs[i]
		_bone(p[0],shoulder,elbow)
		_bone(p[1],elbow,hand)
		_bone(p[2],hip,knee)
		_bone(p[3],knee,foot)
		p[4].position = shoulder
		p[5].position = elbow
		p[6].position = knee
		p[7].position = hand
		p[8].position = foot+Vector3(.058,-.025,0)
		_bone(p[9],elbow.lerp(hand,.52),elbow.lerp(hand,.68))


func walk(direction: Vector3,dt: float) -> void:
	velocity = direction*3.5
	velocity.y = -1
	if direction.length_squared()>.001:
		rotation.y = lerp_angle(rotation.y,atan2(-direction.z,direction.x),minf(1,15*dt))
	move_and_slide()
	pose(null,get_position_delta().slide(Vector3.UP).length())
