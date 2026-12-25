extends Node3D
## Renders and collides the stand's voxel tiles grouped into 32 m blocks to keep
## node/draw-call counts low. Visible meshes are the SurfaceNet output (FastNet),
## clipped by cut_sdf near the natural ground so they meet ground.gdshader cleanly.
## Collision uses the exact same voxel faces plus ground quads for uncut tiles.

const SHADER_VOX = preload("res://scripts/research/caves/cave_voxel.gdshader")
const SHADER_PATCH = preload("res://scripts/research/caves/ground_patch.gdshader")
const SHADER_CAP = preload("res://scripts/research/caves/cut_cap.gdshader")

const BLOCK_M := 32.0
const TILES_PER_BLOCK := 16

var cave_mat := ShaderMaterial.new()
var patch_mat := ShaderMaterial.new()
var cap_mat := ShaderMaterial.new()
var cap_node := MeshInstance3D.new()
var cap_tex: ImageTexture = null
var _last_cap_key := ""
var blocks_root := Node3D.new()
var static_body := StaticBody3D.new()
var patch_node := MeshInstance3D.new()
var _mesh_nodes := {}
var _col_shapes := {}
var _ground_rect := Rect2(-160.0, -160.0, 320.0, 320.0)
var _volume = null
var _ground_quad_cache := {}
var _ground_cache_sig := ""


func _ready() -> void:
	blocks_root.name = "VoxelBlocks"
	add_child(blocks_root)
	static_body.name = "VoxelCollision"
	static_body.collision_layer = 1
	static_body.collision_mask = 0
	blocks_root.add_child(static_body)
	patch_node.name = "LocalGroundPatch"
	patch_node.material_override = patch_mat
	patch_node.visible = false
	add_child(patch_node)
	cap_node.name = "CutSectionCap"
	cap_node.material_override = cap_mat
	cap_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	cap_node.visible = false
	add_child(cap_node)


func _init() -> void:
	cave_mat.shader = SHADER_VOX
	patch_mat.shader = SHADER_PATCH
	cap_mat.shader = SHADER_CAP
	var rock_t: Texture2D = load("res://assets/earth_flight/rock_face_03.jpg")
	var grit_t: Texture2D = load("res://assets/earth_flight/rocky_terrain_02.jpg")
	for m: ShaderMaterial in [cave_mat, patch_mat]:
		m.set_shader_parameter("rock_tex", rock_t)
		m.set_shader_parameter("grit_tex", grit_t)


func set_style(spec: Dictionary) -> void:
	var c: Color = spec.get("wall_tint", Color(0.55, 0.51, 0.45))
	cave_mat.set_shader_parameter("rock_tint", Vector3(c.r, c.g, c.b))
	cave_mat.set_shader_parameter("strata_strength", float(spec.get("strata", 0.8)))
	cave_mat.set_shader_parameter("rock_roughness", float(spec.get("rough_visual", 0.8)))
	cave_mat.set_shader_parameter("ice_mode", 1.0 if str(spec.get("id", "")) == "glacier_moulin" or (c.b > 0.75 and c.r < 0.5) else 0.0)
	cave_mat.set_shader_parameter("wet_mode", 0.75 if float(spec.get("strata", 0.0)) < 0.5 and c.r < 0.42 and c.b > 0.35 else 0.0)


func update_clip_plane_uniforms(plane: Vector4) -> void:
	for m: ShaderMaterial in [cave_mat, patch_mat]:
		m.set_shader_parameter("clip_plane", plane)


func set_cutaway(clip_enabled: bool, plane: Vector4, show_local_patch: bool, volume = null, cut_mode: int = 0, bake_cap := true) -> void:
	for m: ShaderMaterial in [cave_mat, patch_mat]:
		m.set_shader_parameter("clip_enabled", clip_enabled)
		m.set_shader_parameter("clip_plane", plane)
	cave_mat.set_shader_parameter("cutaway_fill", 0.10 if clip_enabled else 0.03)
	patch_node.visible = show_local_patch
	if not clip_enabled:
		cap_node.visible = false
	elif bake_cap and volume != null and cut_mode != 0:
		rebuild_cut_cap(volume, plane, cut_mode)
	cap_node.visible = clip_enabled and cap_tex != null and cut_mode != 0


static func block_of_tile(key: Vector3i) -> Vector3i:
	return Vector3i(
		int(floor(float(key.x) / TILES_PER_BLOCK)),
		int(floor(float(key.y) / TILES_PER_BLOCK)),
		int(floor(float(key.z) / TILES_PER_BLOCK)))


func set_ground_rect_direct(r: Rect2) -> void:
	_ground_rect = r


func set_region(aabb: AABB, ground_margin := 70.0) -> void:
	_ground_rect = Rect2(aabb.position.x - ground_margin, aabb.position.z - ground_margin,
		aabb.size.x + ground_margin * 2.0, aabb.size.z + ground_margin * 2.0)


func rebuild_ground_patch(volume) -> void:
	# 2 m grid natural surface patch over ground region (+ margin), local y = field.surface_y.
	var r := _ground_rect
	var step := 2.0
	var nx := int(ceil(r.size.x / step)) + 1
	var nz := int(ceil(r.size.y / step)) + 1
	if nx * nz > 90000:
		step = 4.0
		nx = int(ceil(r.size.x / step)) + 1
		nz = int(ceil(r.size.y / step)) + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()
	verts.resize(nx * nz)
	norms.resize(nx * nz)
	uvs.resize(nx * nz)
	cols.resize(nx * nz)
	for iz in range(nz):
		var z := r.position.y + float(iz) * step
		for ix in range(nx):
			var x := r.position.x + float(ix) * step
			var y: float = volume.field.surface_y(x, z)
			verts[iz * nx + ix] = Vector3(x, y, z)
			uvs[iz * nx + ix] = Vector2(2.0, -10.0)
			cols[iz * nx + ix] = Color(1, 1, 1, 1)
	# Normals from already-sampled neighbor vertices (no extra height queries).
	for iz in range(nz):
		for ix in range(nx):
			var lx: float = verts[iz * nx + maxi(0, ix - 1)].x
			var rx: float = verts[iz * nx + mini(nx - 1, ix + 1)].x
			var yl: float = verts[iz * nx + maxi(0, ix - 1)].y
			var yr: float = verts[iz * nx + mini(nx - 1, ix + 1)].y
			var yd: float = verts[maxi(0, iz - 1) * nx + ix].y
			var yu: float = verts[mini(nz - 1, iz + 1) * nx + ix].y
			norms[iz * nx + ix] = Vector3(yl - yr, maxf(0.1, rx - lx), yd - yu).normalized()
	for iz in range(nz - 1):
		for ix in range(nx - 1):
			var a := iz * nx + ix
			var b := a + 1
			var c := a + nx
			var d := c + 1
			indices.append_array(PackedInt32Array([a, c, b, b, c, d]))
	# Solid perimeter skirt so cutaway ground reads as a solid block with rock sides.
	var min_edge_y := INF
	var border_top := PackedInt32Array()
	for ix in range(nx):
		border_top.append(ix)
		border_top.append((nz - 1) * nx + ix)
	for iz in range(nz):
		border_top.append(iz * nx)
		border_top.append(iz * nx + nx - 1)
	for bi in border_top:
		min_edge_y = minf(min_edge_y, verts[bi].y)
	var floor_y := min_edge_y - 14.0
	# Build 4 independent side strips (closed quads along each border).
	var edges_list := []
	var edge_norms := [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT]
	var e0 := PackedInt32Array()
	for ix in range(nx): e0.append(ix)
	var e1 := PackedInt32Array()
	for iz in range(nz): e1.append(iz * nx + (nx - 1))
	var e2 := PackedInt32Array()
	for ix in range(nx - 1, -1, -1): e2.append((nz - 1) * nx + ix)
	var e3 := PackedInt32Array()
	for iz in range(nz - 1, -1, -1): e3.append(iz * nx)
	edges_list = [e0, e1, e2, e3]
	for edge_i in range(edges_list.size()):
		var edge: PackedInt32Array = edges_list[edge_i]
		var en: Vector3 = edge_norms[edge_i]
		var base_v := verts.size()
		for bi in edge:
			var tp: Vector3 = verts[bi]
			verts.append(tp)
			verts.append(Vector3(tp.x, floor_y, tp.z))
			norms.append(en)
			norms.append(en)
			uvs.append(Vector2(2.0, 0.0))
			uvs.append(Vector2(2.0, 0.0))
			cols.append(Color(1, 1, 1, 1))
			cols.append(Color(1, 1, 1, 1))
		for k in range(edge.size() - 1):
			var ta := base_v + k * 2
			var ba := ta + 1
			var tb := ta + 2
			var bb := ta + 3
			indices.append_array(PackedInt32Array([ta, ba, tb, tb, ba, bb, ta, tb, ba, tb, bb, ba]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	patch_node.mesh = mesh


func sync_from_volume(volume, full_rebuild: bool, changed_tiles: Dictionary) -> void:
	_volume = volume
	var affected := {}
	if full_rebuild:
		# All 32 m blocks overlapping ground rect + all blocks in current tiles/cuts.
		var bx0 := int(floor(_ground_rect.position.x / BLOCK_M))
		var bz0 := int(floor(_ground_rect.position.y / BLOCK_M))
		var bx1 := int(floor(_ground_rect.end.x / BLOCK_M))
		var bz1 := int(floor(_ground_rect.end.y / BLOCK_M))
		for bz in range(bz0, bz1 + 1):
			for bx in range(bx0, bx1 + 1):
				for by in range(-16, 6):
					affected[Vector3i(bx, by, bz)] = true
		# Narrow Y range per block from actual tiles afterwards.
		for tkey: Vector3i in volume.tiles:
			affected[block_of_tile(tkey)] = true
		for tkey: Vector3i in volume.field.cuts:
			affected[block_of_tile(tkey)] = true
	else:
		for tkey: Vector3i in changed_tiles:
			affected[block_of_tile(tkey)] = true

	# Build reverse index block -> tile keys once for speed on full sync.
	var block_tiles := {}
	if full_rebuild:
		for tkey: Vector3i in volume.tiles:
			var bk := block_of_tile(tkey)
			if not block_tiles.has(bk):
				block_tiles[bk] = []
			block_tiles[bk].append(tkey)
		for tkey: Vector3i in volume.field.cuts:
			var bk := block_of_tile(tkey)
			if not block_tiles.has(bk):
				block_tiles[bk] = []
				if not block_tiles[bk].has(tkey):
					block_tiles[bk].append(tkey)
		# Re-collect keys into compact per-block candidate arrays (small count per block).
		var uniq := {}
		for bk in block_tiles:
			var seen := {}
			for tk in block_tiles[bk]:
				seen[tk] = true
			block_tiles[bk] = seen.keys()

	# Filter affected blocks on full sync to only those that have geometry/cuts or were previously built.
	if full_rebuild:
		var filtered := {}
		for bk in block_tiles:
			filtered[bk] = true
		for bk in _mesh_nodes.keys():
			filtered[bk] = true
		for bk in _col_shapes.keys():
			# Only keep ground-only collision for blocks overlapping _ground_rect.
			var origin := Vector3(bk) * BLOCK_M
			if _rect_overlaps_block(Vector2(origin.x, origin.z)):
				filtered[bk] = true
		# Ground-only collision across _ground_rect surface band (only y bands near ground).
		var gx0 := int(floor(_ground_rect.position.x / BLOCK_M))
		var gz0 := int(floor(_ground_rect.position.y / BLOCK_M))
		var gx1 := int(floor(_ground_rect.end.x / BLOCK_M))
		var gz1 := int(floor(_ground_rect.end.y / BLOCK_M))
		for bz in range(gz0, gz1 + 1):
			for bx in range(gx0, gx1 + 1):
				# Two vertical 32 m bands bracket any plausible local ground elevation band.
				var approx_y: float = volume.field.surface_y((bx + 0.5) * BLOCK_M, (bz + 0.5) * BLOCK_M)
				var by := int(floor(approx_y / BLOCK_M))
				for dy in [-1, 0, 1]:
					filtered[Vector3i(bx, by + dy, bz)] = true
		affected = filtered

	for bk: Vector3i in affected:
		_update_block(volume, bk, block_tiles.get(bk, null))


func _rect_overlaps_block(xz: Vector2) -> bool:
	var r := Rect2(xz, Vector2(BLOCK_M, BLOCK_M))
	return r.intersects(_ground_rect)


func _tiles_in_block(volume, bk: Vector3i, precomputed) -> Array:
	if precomputed != null:
		return precomputed
	var out := []
	for tkey: Vector3i in volume.tiles:
		if block_of_tile(tkey) == bk:
			out.append(tkey)
	return out


func _ground_quad_for(volume, tx: int, tz: int, b_origin: Vector3) -> PackedVector3Array:
	# Cache 2 m ground quads by world column; invalidate automatically if height grid changes.
	var field = volume.field
	var sig := "%d_%d_%d_%d_%.4f_%.4f" % [field.grid_w, field.grid_h, int(field.grid_x0 * 10), int(field.grid_z0 * 10), field.grid_step, field.grid.size() * 0.0001]
	if sig != _ground_cache_sig:
		_ground_cache_sig = sig
		_ground_quad_cache.clear()
	var ck := Vector2i(tx, tz)
	if _ground_quad_cache.has(ck):
		var cached: PackedVector3Array = _ground_quad_cache[ck]
		# Shift cached world-space vertices into this block's local origin.
		var out_c := PackedVector3Array()
		out_c.resize(6)
		for i in range(6):
			out_c[i] = cached[i] - b_origin
		return out_c
	var wx := float(tx) * 2.0
	var wz := float(tz) * 2.0
	var gy00: float = field.surface_y(wx, wz)
	var gy10: float = field.surface_y(wx + 2.0, wz)
	var gy01: float = field.surface_y(wx, wz + 2.0)
	var gy11: float = field.surface_y(wx + 2.0, wz + 2.0)
	var p00 := Vector3(wx, gy00, wz)
	var p10 := Vector3(wx + 2.0, gy10, wz)
	var p01 := Vector3(wx, gy01, wz + 2.0)
	var p11 := Vector3(wx + 2.0, gy11, wz + 2.0)
	var world_quad := PackedVector3Array([p00, p01, p10, p10, p01, p11])
	_ground_quad_cache[ck] = world_quad
	var out_w := PackedVector3Array()
	out_w.resize(6)
	for i in range(6):
		out_w[i] = world_quad[i] - b_origin
	return out_w


func _update_block(volume, bk: Vector3i, precomputed) -> void:
	var b_origin := Vector3(bk) * BLOCK_M
	var tkeys := _tiles_in_block(volume, bk, precomputed)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var faces := PackedVector3Array()
	var replaced_xz := {}

	# Sort tile keys for deterministic block mesh build.
	tkeys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.x != b.x: return a.x < b.x
		if a.y != b.y: return a.y < b.y
		return a.z < b.z)

	for tkey: Vector3i in tkeys:
		if not volume.tiles.has(tkey):
			continue
		var data: Dictionary = volume.tiles[tkey]
		if data.is_empty():
			continue
		var t_off := Vector3(tkey) * 2.0 - b_origin
		if volume.field.cuts.has(tkey):
			replaced_xz[Vector2i(tkey.x, tkey.z)] = true
		if not data.indices.is_empty():
			var tv: PackedVector3Array = data.vertices
			var tn: PackedVector3Array = data.normals
			var tc: PackedColorArray = data.colors
			var td: PackedFloat32Array = data.depth
			var ti: PackedInt32Array = data.indices
			var stamps: PackedVector4Array = volume.field.cuts.get(tkey, PackedVector4Array())
			var vbase := verts.size()
			verts.resize(vbase + tv.size())
			norms.resize(vbase + tn.size())
			cols.resize(vbase + tc.size())
			uvs.resize(vbase + tv.size())
			for i in range(tv.size()):
				verts[vbase + i] = t_off + tv[i]
				norms[vbase + i] = tn[i] if i < tn.size() else Vector3.UP
				cols[vbase + i] = tc[i] if i < tc.size() else Color(0.26, 0.2, 0.16, 0.5)
				var depth_val := td[i] if i < td.size() else 3.0
				# Deep underground cave walls never overlap ground.gdshader -> skip cut_sdf loop.
				var cut_sdf := -5.0
				if depth_val <= 2.8 and not stamps.is_empty():
					var wp := Vector3(tkey) * 2.0 + tv[i]
					var best_d := INF
					for s: Vector4 in stamps:
						var dx := wp.x - s.x
						var dy := wp.y - s.y
						var dz := wp.z - s.z
						var d2 := dx * dx + dy * dy + dz * dz
						if d2 < best_d:
							best_d = d2
					cut_sdf = sqrt(best_d) - 1.0
				uvs[vbase + i] = Vector2(depth_val, cut_sdf)
			for idx: int in ti:
				indices.append(vbase + idx)
				faces.append(t_off + tv[idx])

	# Ground-only collision quads on 2 m grid where tile is not replaced by cuts mesh.
	var bx0_t := int(round(b_origin.x / 2.0))
	var bz0_t := int(round(b_origin.z / 2.0))
	var local_rect := Rect2(Vector2(b_origin.x, b_origin.z), Vector2(BLOCK_M, BLOCK_M))
	if local_rect.intersects(_ground_rect):
		for tz in range(bz0_t, bz0_t + TILES_PER_BLOCK):
			for tx in range(bx0_t, bx0_t + TILES_PER_BLOCK):
				if replaced_xz.has(Vector2i(tx, tz)):
					continue
				# Quick 1-sample band check before computing 4-corner quad.
				var mid_y: float = volume.field.surface_y(float(tx) * 2.0 + 1.0, float(tz) * 2.0 + 1.0)
				if mid_y < b_origin.y - 8.0 or mid_y > b_origin.y + BLOCK_M + 8.0:
					continue
				faces.append_array(_ground_quad_for(volume, tx, tz, b_origin))

	# Visible mesh update.
	if not indices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_COLOR] = cols
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if not _mesh_nodes.has(bk):
			var mi := MeshInstance3D.new()
			mi.material_override = cave_mat
			mi.position = b_origin
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			blocks_root.add_child(mi)
			_mesh_nodes[bk] = mi
		var mi: MeshInstance3D = _mesh_nodes[bk]
		mi.mesh = mesh
		mi.visible = true
	elif _mesh_nodes.has(bk):
		var mi: MeshInstance3D = _mesh_nodes[bk]
		mi.visible = false

	# Collision shape update (one per block inside static body).
	if faces.size() >= 3:
		var cshape: CollisionShape3D
		if _col_shapes.has(bk):
			cshape = _col_shapes[bk]
		else:
			cshape = CollisionShape3D.new()
			cshape.position = b_origin
			static_body.add_child(cshape)
			_col_shapes[bk] = cshape
		cshape.position = b_origin
		var conc := ConcavePolygonShape3D.new()
		conc.backface_collision = true
		conc.set_faces(faces)
		cshape.shape = conc
		cshape.disabled = false
	elif _col_shapes.has(bk):
		var cshape: CollisionShape3D = _col_shapes[bk]
		cshape.disabled = true
		cshape.shape = null


# Bake an exact cross-section image of field.distance() on the cut plane.
# Solid rock/soil is opaque with geological strata and dark cavity outlines;
# carved air is transparent so the actual voxel cave interior shows through.
func rebuild_cut_cap(volume, plane: Vector4, mode: int) -> void:
	if volume == null:
		return
	var cache_key := "%d|%.3f|%.3f|%.3f|%.3f|%d" % [mode, plane.x, plane.y, plane.z, plane.w, int(volume.active_cuts)]
	if cache_key == _last_cap_key and cap_tex != null and cap_node.mesh != null:
		cap_node.visible = true
		return
	_last_cap_key = cache_key
	var field = volume.field
	# Bounds of interest: local region around existing cut stamps (fallback ground rect).
	var b: AABB = volume_bounds_from_cuts(field)
	if b.size.length_squared() < 1.0:
		b = AABB(Vector3(_ground_rect.position.x, -30, _ground_rect.position.y), Vector3(_ground_rect.size.x, 60, _ground_rect.size.y))

	var u_ax := Vector3.RIGHT
	var v_ax := Vector3.UP
	var origin := Vector3.ZERO # world-space anchor of u=0, v=0 on plane
	var u_min := -50.0
	var u_max := 50.0
	var v_min := -40.0
	var v_max := 40.0
	var y_slice := 0.0

	if mode == 2:
		# Horizontal slice at plane.w.
		y_slice = plane.w - 0.04
		origin = Vector3(b.get_center().x, y_slice, b.get_center().z)
		u_ax = Vector3.RIGHT
		v_ax = Vector3.BACK
		var hw := b.size.x * 0.5 + 6.0
		var hh := b.size.z * 0.5 + 6.0
		u_min = -hw
		u_max = hw
		v_min = -hh
		v_max = hh
	else:
		# Vertical plane with horizontal normal n = (plane.x, 0, plane.z).
		var n := Vector3(plane.x, 0.0, plane.z)
		if n.length_squared() < 1e-8:
			n = Vector3.FORWARD
		n = n.normalized()
		u_ax = Vector3(-n.z, 0.0, n.x).normalized() # horizontal along plane
		v_ax = Vector3.UP
		var center_xz := Vector3(b.get_center().x, 0.0, b.get_center().z)
		# Closest point on plane dot(p, n) = plane.w to center_xz, nudged 6 cm into kept side.
		var on_plane := center_xz + n * (plane.w - 0.06 - n.dot(center_xz))
		origin = Vector3(on_plane.x, 0.0, on_plane.z)
		# Project 8 corners of b onto u_ax relative to origin for full extent along cut.
		var u_lo := INF
		var u_hi := -INF
		for cx in [b.position.x, b.end.x]:
			for cz in [b.position.z, b.end.z]:
				var uu := (Vector3(cx, 0.0, cz) - origin).dot(u_ax)
				u_lo = minf(u_lo, uu)
				u_hi = maxf(u_hi, uu)
		u_min = u_lo - 8.0
		u_max = u_hi + 8.0
		# Vertical extent: from deepest cave stamp to above local ground along plane.
		var max_sy := b.end.y + 12.0
		var min_sy := b.position.y - 6.0
		for i in range(33):
			var uu := lerpf(u_min, u_max, float(i) / 32.0)
			var wp := origin + u_ax * uu
			var sy: float = field.surface_y(wp.x, wp.z)
			max_sy = maxf(max_sy, sy + 8.0)
			min_sy = minf(min_sy, sy - 3.0)
		v_min = minf(b.position.y - 5.0, min_sy)
		v_max = maxf(max_sy, v_min + 20.0)

	var du := u_max - u_min
	var dv := v_max - v_min
	var target_px_w := 760.0 if mode != 2 else 820.0
	var target_px_h := 240.0 if mode != 2 else 700.0
	var step := maxf(0.28, maxf(du / target_px_w, dv / target_px_h))
	var iw := clampi(int(ceil(du / step)), 16, 1200)
	var ih := clampi(int(ceil(dv / step)), 16, 1000)
	var img := Image.create(iw, ih, false, Image.FORMAT_RGBA8)

	var rb = cave_mat.get_shader_parameter("rock_tint")
	var r_col := Vector3(0.55, 0.51, 0.45)
	if rb is Vector3:
		r_col = rb
	elif rb is Color:
		r_col = Vector3(rb.r, rb.g, rb.b)

	for iy in range(ih):
		# v coordinate: row 0 is v_max (top in vertical view; +v in horizontal).
		var vv := v_max - (float(iy) + 0.5) * (dv / float(ih))
		for ix in range(iw):
			var uu := u_min + (float(ix) + 0.5) * (du / float(iw))
			var p := origin + u_ax * uu + v_ax * vv
			if mode == 2:
				p.y = y_slice
			var d: float = field.distance(p)
			if d >= 0.0:
				img.set_pixel(ix, iy, Color(0, 0, 0, 0))
				continue
			# Solid rock/soil colour.
			var ground_local_y: float = field.surface_y(p.x, p.z) if mode != 2 else maxf(p.y, field.surface_y(p.x, p.z))
			var depth_b := maxf(0.0, ground_local_y - p.y) if mode != 2 else 2.0
			# Geological strata with warm rock palette blended with cave type tint.
			var strata := sin(p.y * 2.1 + sin(uu * 0.35) * 0.8) * 0.5 + 0.5
			var strata2 := sin(p.y * 0.63 + 1.7) * 0.5 + 0.5
			var shade := (0.78 + 0.26 * strata) * (0.9 + 0.16 * strata2)
			# Base rock colour: warm limestone/sediment tone mixed with cave type tint.
			var br := lerpf(0.50, r_col.x * 1.15, 0.42) * shade
			var bg := lerpf(0.41, r_col.y * 1.15, 0.42) * shade
			var bb := lerpf(0.32, r_col.z * 1.15, 0.42) * shade
			var cr := br
			var cg := bg
			var cb := bb
			if depth_b < 1.15 and mode != 2:
				# Rich dark topsoil band + green turf cap on top of cross-section.
				var sblend := smoothstep(0.85, 1.15, depth_b)
				cr = lerpf(0.26, cr, sblend)
				cg = lerpf(0.15, cg, sblend)
				cb = lerpf(0.08, cb, sblend)
				if depth_b < 0.22:
					cr = 0.22
					cg = 0.37
					cb = 0.12
			elif mode == 2 and field.surface_y(p.x, p.z) - p.y < 0.5:
				var near_g: float = field.surface_y(p.x, p.z)
				if near_g - p.y < 0.35:
					cr = cr * 0.6 + 0.1
					cg = cg * 0.6 + 0.17
					cb = cb * 0.6 + 0.06
			# Bold dark outline along cavity walls so tunnels and chambers read crisply at any scale.
			if d > -0.78:
				cr *= 0.22
				cg *= 0.20
				cb *= 0.18
			img.set_pixel(ix, iy, Color(clampf(cr, 0.0, 1.0), clampf(cg, 0.0, 1.0), clampf(cb, 0.0, 1.0), 1.0))

	cap_tex = ImageTexture.create_from_image(img)
	cap_mat.set_shader_parameter("cap_tex", cap_tex)

	# Build quad mesh in world Field coords matching baked UV mapping.
	var corners := [
		origin + u_ax * u_min + v_ax * v_min,
		origin + u_ax * u_max + v_ax * v_min,
		origin + u_ax * u_min + v_ax * v_max,
		origin + u_ax * u_max + v_ax * v_max,
	]
	# UV mapping: u = uu maps (uu - u_min)/du, v_pixel = (v_max - vv)/dv -> UV.y = (v_max - v)/dv.
	var uvs := PackedVector2Array([
		Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(0.0, 0.0), Vector2(1.0, 0.0),
	])
	var norm := u_ax.cross(v_ax).normalized()
	var normals := PackedVector3Array([norm, norm, norm, norm])
	var indices := PackedInt32Array([0, 2, 1, 1, 2, 3, 0, 1, 2, 1, 3, 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(corners)
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	cap_node.mesh = mesh
	cap_node.position = Vector3.ZERO
	cap_node.visible = true


static func volume_bounds_from_cuts(field) -> AABB:
	var first := true
	var bmin := Vector3.ZERO
	var bmax := Vector3.ZERO
	# Sample chunk keys (16 m chunks) — cheaper than all tile keys and bounds are close.
	for ckey: Vector3i in field.pages:
		var p0 := Vector3(ckey) * 16.0
		var p1 := p0 + Vector3.ONE * 16.0
		if first:
			bmin = p0
			bmax = p1
			first = false
		else:
			bmin = bmin.min(p0)
			bmax = bmax.max(p1)
	if first:
		return AABB()
	return AABB(bmin, bmax - bmin)


func invalidate_cap() -> void:
	_last_cap_key = ""


func clear_all() -> void:
	for k in _mesh_nodes.keys():
		if is_instance_valid(_mesh_nodes[k]):
			_mesh_nodes[k].queue_free()
	for k in _col_shapes.keys():
		if is_instance_valid(_col_shapes[k]):
			_col_shapes[k].queue_free()
	_mesh_nodes.clear()
	_col_shapes.clear()
	patch_node.mesh = null
