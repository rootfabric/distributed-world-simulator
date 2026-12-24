extends MultiMeshInstance3D
## Projection only. A newer lease always wins over a delayed source frame.
const Blocks = preload("earth_loose_bodies.gd")
var rubble := {}
var revision := 0
var generation := 0
# Keep the visible prefix dense. A page only updates its own slots, even
# when thousands of other boxes are waiting for their next projection.
var slots: Array[int] = []
var pending := {}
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
		slots.clear()
		pending.clear()
	var batch := int(packet.get("batch",0))
	if batch<0:
		return
	var data := PackedByteArray() if packet.poses.is_empty() else Marshalls.base64_to_raw(packet.poses)
	if data.size()!=Blocks.STRIDE*int(packet.get("entries",packet.get("size",packet.count))):
		return
	var now := Time.get_ticks_msec()
	for i in range(0,data.size(),Blocks.STRIDE):
		var id := data.decode_u16(i)
		var epoch := data.decode_u16(i+2)
		if id<batch*Blocks.COUNT or id>=(batch+1)*Blocks.COUNT or epoch < leases.get(id,0):
			continue
		var at := Blocks.decode_pose(data,i)
		var previous := at
		var slot := slots.size()
		var recolor := true
		if poses.has(id):
			var old: Dictionary = poses[id]
			slot = old.slot
			recolor = old.recolor or old.role!=role
			previous = old.at if now-old.ms>=80 else old.start.interpolate_with(old.at,(now-old.ms)/80.)
		else:
			slots.append(id)
		poses[id] = {"role":role,"start":previous,"at":at,"ms":now,"serial":packet.seq,
			"slot":slot,"recolor":recolor}
		pending[id] = true
		leases[id] = epoch
	if not packet.get("complete",true):
		return
	for id in range(batch*Blocks.COUNT,(batch+1)*Blocks.COUNT):
		if poses.has(id) and poses[id].role == role and poses[id].serial != packet.seq:
			# Hold one short publication gap while the new owner sends its pose.
			poses[id]["retired"] = true
			pending[id] = true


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


func _write(id: int,row: Dictionary,now: int) -> void:
	var elapsed := now-int(row.ms)
	var at: Transform3D = row.at
	if elapsed<80 and row.start!=row.at:
		at = row.start.interpolate_with(row.at,elapsed/80.)
	elif not row.has("retired"):
		pending.erase(id)
	multimesh.set_instance_transform(row.slot,at)
	if row.recolor:
		var color := Color("ff9627") if row.role=="B" else Color("19cbe6")
		multimesh.set_instance_color(row.slot,color.darkened(.25 if id%2 else 0.))
		row.recolor = false


func _process(_delta: float) -> void:
	if pending.is_empty():
		return
	var now := Time.get_ticks_msec()
	if slots.size()>multimesh.instance_count:
		multimesh.instance_count = maxi(multimesh.instance_count*2,slots.size())
		for id in slots:
			poses[id].recolor = true
			pending[id] = true
	for id in pending.keys():
		var row: Dictionary = poses[id]
		if row.has("retired") and now-row.ms>180:
			poses.erase(id)
			pending.erase(id)
			var last: int = slots.pop_back()
			if last!=id:
				slots[row.slot] = last
				poses[last].slot = row.slot
				poses[last].recolor = true
				_write(last,poses[last],now)
		else:
			_write(id,row,now)
	multimesh.visible_instance_count = slots.size()
