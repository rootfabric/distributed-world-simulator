extends MultiMeshInstance3D
## Server A's viewers only need a drawing. B packs at most 384 box transforms.
## The instance buffer is already in MultiMesh order. No panel construction,
## contact generation or replay of old poses on a distant client.
const MAX_BOXES := 384
const STRIDE := 12


static func encode(rows: Dictionary) -> String:
	var data := PackedFloat32Array()
	for key in rows:
		var row: Array = rows[key]
		var pose: Transform3D = row[0]
		var boxes: Array = row[2][1]
		if boxes.is_empty():
			continue
		# Keep openings on the standing building. Detached pieces get one
		# oriented envelope so the cost cannot track their fracture depth.
		if key.begins_with("p"):
			var merged: AABB = boxes[0]
			for i in range(1,boxes.size()):
				merged = merged.merge(boxes[i])
			boxes = [merged]
		for box: AABB in boxes:
			var t := Transform3D(pose.basis*Basis.from_scale(box.size),pose*box.get_center())
			var b := t.basis
			data.append_array(PackedFloat32Array([b.x.x,b.y.x,b.z.x,t.origin.x,
				b.x.y,b.y.y,b.z.y,t.origin.y,b.x.z,b.y.z,b.z.z,t.origin.z]))
			if data.size()==MAX_BOXES*STRIDE:
				return Marshalls.raw_to_base64(data.to_byte_array())
	return Marshalls.raw_to_base64(data.to_byte_array())


func setup(material_id: String) -> void:
	var box := BoxMesh.new()
	var surface := StandardMaterial3D.new()
	surface.albedo_color = {"stone":Color("b09379"),"concrete":Color("c1c2be"),"steel":Color("487db0")}[material_id]
	box.material = surface
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = box
	multimesh.instance_count = MAX_BOXES
	multimesh.visible_instance_count = 0


func draw(blob: String) -> bool:
	if blob.length()>MAX_BOXES*STRIDE*4*4/3:
		return false
	var bytes := Marshalls.base64_to_raw(blob)
	if bytes.size()%(STRIDE*4)!=0 or (bytes.is_empty() and not blob.is_empty()):
		return false
	var data := bytes.to_float32_array()
	for v in data:
		if not is_finite(v):
			return false
	var count := data.size()/STRIDE
	data.resize(MAX_BOXES*STRIDE)
	multimesh.buffer = data
	multimesh.visible_instance_count = count
	return true
