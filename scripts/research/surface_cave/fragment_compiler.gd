extends RefCounted
## Cut only connected volumes. Store local voxel addresses so collision,
## mass, colour and re-mining all describe the very same fragment.
const M = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")
const DIRS := [Vector3i.DOWN, Vector3i.UP, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]


static func detach(field, report: Dictionary, tiles: Dictionary, openings: Dictionary) -> Dictionary:
	var pool: Dictionary = report.get("failed", {}).duplicate()
	var grains := {}
	if pool.is_empty():
		return grains
	var pieces := []
	while not pool.is_empty():
		var seed: Vector3i = pool.keys()[0]
		var component := [seed]
		var id: String = pool[seed]
		pool.erase(seed)
		var j := 0
		while j < component.size():
			var q: Vector3i = component[j]
			j += 1
			for dir in DIRS:
				var p: Vector3i = q + dir
				if pool.get(p) == id and same_block(p, seed) and field.cracks.get(p, 0.0) == field.cracks.get(q, 0.0):
					component.append(p)
					pool.erase(p)
		if (report.failed.size() == 1 and field.gravity >= 0.01) or (field.gravity >= 0.01 and M.TYPES[id].get("loose", false) and not field.packing.has(seed)):
			for q in component:
				grains[q] = id
			continue
		pieces.append(compile_piece(field, component, id))
		for q in component:
			openings[q] = field.changes.get(q)
			field.changes[q] = field.FINE * 0.5
			field.placed.erase(q)
			field.packing.erase(q)
			field._mark(q, tiles)
	for q in report.failed:
		field.flex.erase(q)
		field.cracks.erase(q)
	report.pieces = pieces.size()
	# A small fraction of released elastic strain becomes kinetic energy.
	# Subtract centre velocity so this internal release adds no net thrust.
	var mean := Vector3.ZERO
	var mass := 0.0
	for piece in pieces:
		mean += piece.pose.origin * piece.mass
		mass += piece.mass
	if mass > 0:
		mean /= mass
	var energy := 0.0
	for piece in pieces:
		var arm: Vector3 = piece.pose.origin - mean
		piece.v = arm.limit_length(1.0)
		piece.spin = Vector3(arm.z, 0, -arm.x).limit_length(1.0) * 1.6
		energy += 0.5 * (piece.mass * piece.v.length_squared() + piece.inertia.dot(piece.spin * piece.spin))
	var drift := Vector3.ZERO
	for piece in pieces:
		drift += piece.v * (piece.mass / mass)
	var scale := minf(1.0, sqrt(0.35 * report.energy / maxf(energy, 1e-9)))
	for i in pieces.size():
		var piece: Dictionary = pieces[i]
		piece.v = (piece.v - drift) * scale
		piece.spin *= scale
		field.blocks["%d/%d" % [field.revision + 1, i]] = piece
	return grains


static func compile_piece(field, sites: Array, id: String) -> Dictionary:
	var cells := {}
	var center := Vector3.ZERO
	var units := 0
	var dense := 0
	var first: Vector3i = sites[0]
	for q in sites:
		var count: int = field.packing.get(q, 1)
		cells[q-first] = count
		center += Vector3(q-first) * count
		units += count
		if field.packing.has(q):
			dense += count
	center *= field.FINE / units
	var inertia := Vector3.ZERO
	var unit_mass := M.mass_kg(id, 1, field.CELL_VOLUME)
	for offset in cells:
		var r: Vector3 = Vector3(offset)*field.FINE - center
		inertia += (Vector3.ONE * (r.length_squared() + field.FINE*field.FINE/6.0) - r*r) * unit_mass * cells[offset]
	return {"id": id, "cells": cells, "center": center, "units": units, "dense": dense,
		"mass": units*unit_mass, "inertia": inertia, "v": Vector3.ZERO, "spin": Vector3.ZERO,
		"pose": Transform3D(Basis.IDENTITY, field.ORIGIN + Vector3(first)*field.FINE + center)}



static func same_block(a: Vector3i, b: Vector3i) -> bool:
	return a.x >> 2 == b.x >> 2 and a.y >> 2 == b.y >> 2 and a.z >> 2 == b.z >> 2
