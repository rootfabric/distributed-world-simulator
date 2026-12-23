extends RefCounted
## One reliable ordered stream per tower. Each entry is [pose, still, form].
## A form contains the immutable material description and its collision runs.
const LIMIT := 16 * 1024 * 1024
var rows := {}
var revision := 0
var stats := {}
var _snapshot := {}


static func _packet(report: Dictionary,base: int,changes: Array) -> Dictionary:
	var raw := var_to_bytes(changes)
	var blob := Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return {"stats":report,"base":base,"blob":blob,"size":raw.size(),"blob_hash":blob.sha256_text()}


func publish(next: Dictionary,report: Dictionary,full: bool) -> Dictionary:
	var forms := {}
	var poses := {}
	var removed := []
	for key in next:
		var row: Array = next[key]
		if full or not rows.has(key):
			forms[key] = row[2]
		elif rows[key][1]==row[1] and rows[key][0]==row[0]:
			continue
		poses[key] = [row[0],row[1]]
	if not full:
		for key in rows:
			if not next.has(key):
				removed.append(key)
	rows = next
	var base := 0 if full else revision
	revision += 1
	report["revision"] = revision
	var packet := _packet(report,base,[forms,poses,removed])
	# Join snapshots carry the same history digest as the incremental peers.
	report["digest"] = (("" if full else String(stats.digest))+packet.blob_hash).sha256_text()
	stats = report
	_snapshot = packet if full else {}
	return packet


func snapshot() -> Dictionary:
	if _snapshot.is_empty() and revision>0:
		var forms := {}
		var poses := {}
		for key in rows:
			var row: Array = rows[key]
			forms[key] = row[2]
			poses[key] = [row[0],row[1]]
		_snapshot = _packet(stats,0,[forms,poses,[]])
	return _snapshot


func accept(packet: Dictionary) -> bool:
	var n := int(packet.get("size",0))
	var blob := String(packet.get("blob",""))
	var base := int(packet.get("base",-1))
	var seq := int(packet.stats.get("revision",0))
	if seq<revision or seq<=0 or n<=0 or n>LIMIT or blob.length()>LIMIT or blob.sha256_text()!=packet.get("blob_hash",""):
		return false
	if base!=0:
		if base!=revision or seq!=revision+1 or stats.is_empty():
			return false
		if (String(stats.digest)+packet.blob_hash).sha256_text()!=packet.stats.digest:
			return false
	var raw := Marshalls.base64_to_raw(blob).decompress(n,FileAccess.COMPRESSION_ZSTD)
	if raw.size()!=n:
		return false
	var changes = bytes_to_var(raw)
	if not changes is Array or changes.size()!=3:
		return false
	if not changes[0] is Dictionary or not changes[1] is Dictionary or not changes[2] is Array:
		return false
	# Validate against a shallow copy. A lost or corrupt delta never mutates
	# the last good scene, even when some of its removals were already valid.
	var next := {} if base==0 else rows.duplicate()
	for key in changes[2]:
		if not next.erase(key):
			return false
	for key in changes[0]:
		var form = changes[0][key]
		if not key is String or next.has(key) or not changes[1].has(key):
			return false
		if not form is Array or form.size()!=2 or not form[0] is Array or not form[1] is Array:
			return false
		if form[0].size()!=10 or not form[0][0] is Array or not form[0][1] is Transform3D:
			return false
		for box in form[1]:
			if not box is AABB:
				return false
		next[key] = [Transform3D.IDENTITY,false,form]
	for key in changes[1]:
		var pose = changes[1][key]
		if not next.has(key) or not pose is Array or pose.size()!=2 or not pose[0] is Transform3D or not pose[1] is bool:
			return false
		next[key] = [pose[0],pose[1],next[key][2]]
	if next.size()!=int(packet.stats.count):
		return false
	rows = next
	stats = packet.stats
	revision = seq
	_snapshot = {}
	return true
