extends MultiMeshInstance3D
## Projection only. A newer lease always wins over a delayed source frame.
const Blocks = preload("earth_loose_bodies.gd")
var rubble := {}
var revision := 0
var generation := 0
var interpolate_until := 0
var poses := {}
var leases := {}


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var box := BoxMesh.new()
	box.size = Blocks.BOX
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	box.material = material
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = box
	multimesh.instance_count = Blocks.COUNT
	multimesh.visible_instance_count = 0


func receive(role: String,packet: Dictionary) -> void:
	if packet.generation != generation:
		generation = packet.generation
		poses.clear()
		leases.clear()
		multimesh.visible_instance_count = 0
		interpolate_until = 0
	var batch := int(packet.get("batch",0))
	if batch<0:
		return
	var data := PackedByteArray() if packet.poses.is_empty() else Marshalls.base64_to_raw(packet.poses)
	if data.size()!=Blocks.STRIDE*int(packet.get("size",packet.count)):
		return
	var now := Time.get_ticks_msec()
	interpolate_until = now+200
	for i in range(0,data.size(),Blocks.STRIDE):
		var id := data.decode_u16(i)
		var epoch := data.decode_u16(i+2)
		if id<batch*Blocks.COUNT or id>=(batch+1)*Blocks.COUNT or epoch < leases.get(id,0):
			continue
		var at := Blocks.decode_pose(data,i)
		var previous := at
		if poses.has(id):
			var old: Dictionary = poses[id]
			previous = old.start.interpolate_with(old.at,clampf((now-old.ms)/80.,0.,1.))
		poses[id] = {"role":role,"start":previous,"at":at,"ms":now,"serial":packet.seq}
		leases[id] = epoch
	for id in range(batch*Blocks.COUNT,(batch+1)*Blocks.COUNT):
		if poses.has(id) and poses[id].role == role and poses[id].serial != packet.seq:
			# Hold one short publication gap while the new owner sends its pose.
			poses[id]["retired"] = true


func fragments(packet: Dictionary) -> void:
	if packet.generation < revision:
		return
	if packet.generation > revision:
		revision = packet.generation
		for item in rubble.values():
			item.node.queue_free()
		rubble.clear()
	var raw := Marshalls.base64_to_raw(packet.blob)
	if raw.size() > 16777216:
		return
	var rows = bytes_to_var(raw)
	if not rows is Array:
		return
	for row in rows:
		var id: int = row[0]
		if not rubble.has(id):
			if row.size()!=5:
				continue
			var node := Node3D.new()
			add_child(node)
			var material := StandardMaterial3D.new()
			material.albedo_color = row[4]
			for shape in row[3]:
				var part := MeshInstance3D.new()
				var box := BoxMesh.new()
				part.transform = shape[0]
				if shape[1] is Vector3:
					box.size = shape[1]
				else:
					# Render a bent hull by its local bounds. The authoritative
					# solver still receives all the original convex points.
					var bounds := AABB(shape[1][0],Vector3.ZERO)
					for point in shape[1]:
						bounds = bounds.expand(point)
					box.size = bounds.size
					part.transform = part.transform.translated_local(bounds.get_center())
				part.mesh = box
				part.material_override = material
				node.add_child(part)
			rubble[id] = {"node":node,"epoch":0}
		if row[1] >= rubble[id].epoch:
			rubble[id].epoch = row[1]
			rubble[id].node.transform = row[2]


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if interpolate_until==0:
		return
	if now>interpolate_until:
		interpolate_until = 0
	if poses.size()>multimesh.instance_count:
		multimesh.instance_count = maxi(multimesh.instance_count*2,poses.size())
	var i := 0
	for id in poses.keys():
		var row: Dictionary = poses[id]
		if row.get("retired",false) and now-row.ms>180:
			poses.erase(id)
			continue
		var at: Transform3D = row.start.interpolate_with(row.at,clampf((now-row.ms)/80.,0.,1.))
		multimesh.set_instance_transform(i,at)
		var color := Color("ff9627") if row.role == "B" else Color("19cbe6")
		multimesh.set_instance_color(i,color.darkened(.25 if id%2 else 0.))
		i += 1
	multimesh.visible_instance_count = i
