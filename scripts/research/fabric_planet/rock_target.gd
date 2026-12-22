extends Node3D
const Volume = preload("rock_volume.gd")
const Surface = preload("rock_surface.gd")
const Chips = preload("rock_chips.gd")
const WORK := [170.0,980.0,3700.0]
var rock := Volume.new()
var surface: Surface
var chips: Chips
var anchor := StaticBody3D.new()
var collision := CollisionShape3D.new()
var view := MeshInstance3D.new()
var last_kg := 0.0
var last_count := 0
var rebuilds := 0
var elapsed := 0
var compile_us := 0


func _ready() -> void:
	var start := Time.get_ticks_usec()
	rock.bake()
	add_child(anchor)
	anchor.add_child(collision)
	anchor.add_child(view)
	reset()
	compile_us = Time.get_ticks_usec()-start


func reset() -> void:
	if chips:
		chips.free()
	chips = Chips.new()
	chips.rock = rock
	add_child(chips)
	rock.reset()
	last_kg = 0.0
	last_count = 0
	rebuilds = 0
	elapsed = 0
	_rebuild(true)


func _rebuild(geometry: bool) -> void:
	surface = Surface.new()
	surface.build(rock,range(rock.cells.size()))
	if not surface.points:
		view.mesh = null
		collision.shape = null
		return
	view.mesh = surface.mesh()
	if geometry:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(surface.points)
		collision.shape = shape


func hit(from: Vector3, direction: Vector3, tool: int) -> Dictionary:
	var start := Time.get_ticks_usec()
	var contact := surface.cast(from,direction)
	if not contact:
		return {}
	var n: Vector3 = contact.normal
	var point: Vector3 = contact.point
	var work: float = WORK[tool]*clampf(-direction.normalized().dot(n),0.22,1.0)
	var before := rock.volume
	var groups := rock.strike(contact.id,point,n,0.76*work)
	last_count = groups.size()
	last_kg = (before-rock.volume)*Volume.RHO
	_rebuild(not groups.is_empty())
	if groups:
		rebuilds += 1
		# Only wake nearby settled stones whose support may have changed.
		for i in range(chips.parked.size()-1,-1,-1):
			var g: Dictionary = chips.parked[i]
			for group in groups:
				var wake := false
				for id in group:
					if g.body.position.distance_to(rock.cells[id].center)<0.94*Volume.SCALE:
						wake = true
						break
				if wake:
					chips.unpark(i)
					break
		var tangent := n.cross(Vector3(0.1,1,0.1)).normalized()
		for i in groups.size():
			var outward := n+Vector3.UP*0.47+tangent*sin(4.2*i)*0.52
			chips.detach(groups[i],outward,0.032*work/groups.size())
	contact.progress = rock.scars.get(contact.id,0.0)/rock.cells[contact.id].limit
	elapsed = Time.get_ticks_usec()-start
	return contact


func busy() -> bool:
	return chips.active.size()>0


func step(_dt: float) -> void:
	chips.tick()
