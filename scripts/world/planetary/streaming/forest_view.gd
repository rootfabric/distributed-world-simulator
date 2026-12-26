extends Node3D
## The same atlas and species rows as EarthGrove.STAND.
const STAND = preload("res://assets/earth/treegen/stand.res")
const Worker = preload("surface_worker.gd")
var pages := {}
var scope := ""
var last := Vector3.ZERO
var dirty := false
var drawn := 0


func reset(version: String) -> void:
	if version == scope:
		return
	for layer in pages.values():
		layer.queue_free()
	pages.clear()
	drawn = 0
	scope = version


func receive(msg: Dictionary, replica) -> void:
	reset(msg.scope)
	var key := Vector4i(msg.crowns.x,msg.crowns.y,msg.crowns.z,Worker.GROVE)
	if pages.has(key):
		return
	var ids: PackedInt32Array = msg.ids
	var rows: PackedFloat32Array = msg.poses
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = STAND
	batch.instance_count = ids.size()/3
	var lookup := {}
	for i in batch.instance_count:
		var id := Vector2i(ids[i*3],ids[i*3+1])
		lookup[id] = [batch,i]
		var j := i*12
		var pose := Transform3D(Basis(_vec(rows,j),_vec(rows,j+3),_vec(rows,j+6)),_vec(rows,j+9))
		if replica.replaced.has(id):
			pose = Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),Vector3.ZERO)
		batch.set_instance_transform(i,pose)
		batch.set_instance_custom_data(i,Color(ids[i*3+2],0,0,0))
	var layer := MultiMeshInstance3D.new()
	layer.position = msg.origin
	layer.multimesh = batch
	layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layer.set_meta("trunks",lookup)
	layer.visible = false
	add_child(layer)
	pages[key] = layer
	dirty = true


static func _vec(rows: PackedFloat32Array, j: int) -> Vector3:
	return Vector3(rows[j],rows[j+1],rows[j+2])


func project(eye: Vector3, replica) -> void:
	if not dirty and last.distance_squared_to(eye) < 100:
		return
	last = eye
	dirty = false
	drawn = 0
	var up := eye.normalized()
	for key in pages.keys():
		var layer: MultiMeshInstance3D = pages[key]
		if up.distance_to(layer.position.normalized())*eye.length() > 3500:
			pages.erase(key)
			layer.queue_free()
			continue
		var holder = replica.active.get(key,replica.trailing.get(key))
		var dist := eye.distance_to(layer.position)
		var detailed: bool = holder != null and replica.visible and dist < 300
		if holder != null:
			holder.visible = detailed
		layer.visible = not detailed and dist < 3000
		if layer.visible:
			drawn += layer.multimesh.instance_count
