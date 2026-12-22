extends Node3D
## Observer-frame visuals only. Contact and damage are resolved by M3.
const Probe = preload("earth_probe.gd")
var flying := {}


func _sphere(at: Vector3, diameter: float, color: Color) -> MeshInstance3D:
	var ball := MeshInstance3D.new()
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = color
	ball.mesh = SphereMesh.new()
	ball.material_override = paint
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ball.scale = Vector3.ONE*diameter
	ball.position = at
	add_child(ball)
	return ball


func receive(packet: Dictionary, gun) -> void:
	var a: Array = packet.at
	var at := Vector3(a[0],a[1],a[2])
	var id := int(packet.id)
	if packet.kind == "launch":
		var v: Array = packet.ray
		var dir := Vector3(v[0],v[1],v[2])
		var muzzle := at
		if is_instance_valid(gun) and gun.is_visible_in_tree():
			gun.kick = 1.0
			muzzle = to_local(gun.muzzle.global_position)
		var mode := int(packet.mode)
		flying[id] = {"ball":_sphere(muzzle,Probe.diameter(mode),Color("ffbd4f")),
			"at":at,"dir":dir,"muzzle":muzzle,"traveled":0.0,"speed":Probe.TestRange.SPEED[mode]}
	elif packet.kind == "impact":
		if flying.has(id):
			flying[id].ball.queue_free()
			flying.erase(id)
		if packet.target != "miss":
			var flash := _sphere(at,0.26,Color("ffe987"))
			var fade := flash.create_tween()
			fade.tween_property(flash,"scale",Vector3.ONE*0.01,0.16)
			fade.tween_callback(flash.queue_free)


func _process(delta: float) -> void:
	for id in flying.keys():
		var shot: Dictionary = flying[id]
		shot.traveled += delta*shot.speed
		var target: Vector3 = shot.at+shot.dir*shot.traveled
		shot.ball.position = shot.muzzle.lerp(target,minf(1.0,shot.traveled/1.6))
		if shot.traveled > Probe.REACH:
			shot.ball.queue_free()
			flying.erase(id)
