extends SceneTree
const Explorer = preload("res://scripts/research/surface_cave/explorer.gd")
const Rock = preload("res://scripts/research/surface_cave/rock_body.gd")
const DT := 1.0 / 60.0
var player := Explorer.new()
var failed := false


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, note: String) -> void:
	if not ok:
		failed = true
		printerr("FAILED ", note, " at ", player.position)


func box(at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)
	body.position = at
	root.add_child(body)


func rock(at: Vector3, angle: float) -> void:
	var cells := {}
	for x in 3:
		for y in 2:
			for z in 5:
				cells[Vector3i(x,y,z)] = true
	var piece := {"id": Rock.M.ROCK, "mass": 900, "cells": cells,
		"center": Vector3(0.25, 0.125, 0.5), "inertia": Vector3.ONE * 100,
		"pose": Transform3D(Basis(Vector3.BACK, angle), at), "v": Vector3.ZERO, "spin": Vector3.ZERO}
	var block := Rock.new()
	block.setup("settled", piece, 9.81, null)
	block.freeze = true
	root.add_child(block)


func place(z: float) -> void:
	player.position = Vector3(0, 0.05, z)
	player.reset_motion()
	for i in 12:
		await physics_frame
		player.walk(Vector2.ZERO, DT, 9.81, false, false, true)
	check(player.is_on_floor(), "starting floor")


func check_eye() -> void:
	# Bound the entire plane at 32:9 for every orientation, including pitch.
	var eye := player.eye
	var half_h := eye.near * tan(deg_to_rad(eye.fov) * 0.5)
	var reach := Vector3(half_h * 32.0 / 9.0, half_h, eye.near).length()
	var axis := Vector3.UP * clampf(eye.position.y, 0.34, 1.46)
	check(eye.position.distance_to(axis) + reach < 0.34, "near plane inside capsule")


func _run() -> void:
	box(Vector3(3,-0.1,0), Vector3(20,0.2,28))
	box(Vector3(1.5,0.25,0), Vector3(1,0.5,2))
	rock(Vector3(2.4,0.62,0), 0.08)
	rock(Vector3(3.2,0.56,0), -0.12)
	rock(Vector3(4.0,0.26,0), 0.04)
	box(Vector3(6,1.5,0), Vector3(0.1,3,3))
	box(Vector3(5,1.5,-0.5), Vector3(2,3,0.1))
	box(Vector3(1.5,0.35,4), Vector3(1,0.7,2))
	box(Vector3(1.5,0.25,8), Vector3(1,0.5,2))
	box(Vector3(1.0,2.05,8), Vector3(4,0.1,2))
	root.add_child(player)
	for run in [false, true]:
		await place(0)
		var peak := 0.0
		var camera_rise := 0.0
		var before := player.eye.global_position.y
		for tick in 96:
			await physics_frame
			player.walk(Vector2.RIGHT, DT, 9.81, false, run, true)
			check_eye()
			var eye := player.eye.global_position
			peak = maxf(peak, player.position.y)
			camera_rise = maxf(camera_rise, eye.y-before)
			before = eye.y
		print("run=", run, " position=", player.position, " peak=", peak, " eye rise=", camera_rise)
		check(peak > 0.84 and player.position.x > 5.5 and player.position.x < 5.63, "cross rubble then stop at wall")
		check(camera_rise < 0.19, "smooth ascent")
		for tick in 30:
			await physics_frame
			player.eye.rotation.x = lerpf(-1.53,1.53,tick/29.0)
			player.rotation.y = -PI/2 + sin(tick)*0.25
			player.walk(Vector2(-0.5,-1), DT, 9.81, false, run, true)
			check_eye()
			var eye := player.eye.global_position
			check(eye.x + 0.1 < 5.95 and eye.z - 0.1 > -0.45, "camera clears both walls")
		check(player.position.z < -0.08, "reach inner corner")
		player.rotation = Vector3.ZERO
	for z in [4,8]:
		await place(z)
		for i in 40:
			await physics_frame
			player.walk(Vector2.RIGHT, DT, 9.81, false, true, true)
		check(player.position.x < 0.68 and player.position.y < 0.02, "high ledge or low roof")
	await place(-6)
	for sprint in [false, true]:
		var start := player.position
		for i in 30:
			await physics_frame
			player.walk(Vector2.RIGHT, DT, 9.81, false, sprint, true)
		check(absf(player.position.x - start.x - (3.5 if sprint else 2.3)) < 0.01, "speed")
	await physics_frame
	player.walk(Vector2.ZERO, DT, 9.81, true, false, true)
	check(player.velocity.y > 5 and not player.is_on_floor(), "jump")
	player.velocity = Vector3.RIGHT
	await physics_frame
	player.walk(Vector2.ZERO, DT, 0.0, false, true, true)
	check(is_equal_approx(player.velocity.x, 0.9) and player.floor_snap_length == 0.0, "zero gravity brake")
	if not failed:
		print("CAVE_TRAVERSAL_PASS")
	quit(int(failed))
