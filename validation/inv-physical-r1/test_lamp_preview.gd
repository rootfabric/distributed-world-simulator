extends SceneTree


func _initialize() -> void:
	var app = preload("res://scripts/app/earth_char1_avatar_app.gd").new()
	var id := "item/grip/lamp/1"
	app._preview_light(id, true, "first")
	assert(app._local_light(id, false))
	app._preview_light(id, false, "second")
	app._on_live2_async_command_result({"operation_id":"first", "status":"SUCCEEDED"})
	assert(not app._local_light(id, true))
	assert(not app._light_preview.has("accepted"))
	app._on_live2_async_command_result({"operation_id":"second", "status":"REJECTED"})
	assert(app._local_light(id, true) and app._light_preview.is_empty())
	app._preview_light(id, false, "third")
	app._on_live2_async_command_result({"operation_id":"third", "status":"SUCCEEDED"})
	assert(not app._local_light(id, true) and not app._light_preview.is_empty())
	assert(not app._local_light(id, false) and app._light_preview.is_empty())
	app._preview_light(id, true, "timeout")
	app._light_preview.until = 0
	assert(not app._local_light(id, false))
	app.free()
	print("INV_LAMP_PREVIEW PASS")
	quit()
