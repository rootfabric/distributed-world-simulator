extends RefCounted

# WORKSHOP_STATE is reliable and ordered. Small updates stay wire-compatible.
# A late join or a large base can exceed the transport's single-frame budget.
const PAGE_BYTES := 240*1024
const MAX_PAGES := 128
var buffer := PackedByteArray()
var digest := ""
var total := 0
var next := 0


static func pages(frame: Dictionary) -> Array:
	var encoded := JSON.stringify(frame)
	var bytes := encoded.to_utf8_buffer()
	if bytes.size()<=PAGE_BYTES:
		return [frame]
	var result := []
	var stamp := encoded.sha256_text()
	var count := ceili(float(bytes.size())/PAGE_BYTES)
	for i in count:
		result.append({"part":i,"count":count,"digest":stamp,
			"data":Marshalls.raw_to_base64(bytes.slice(i*PAGE_BYTES,(i+1)*PAGE_BYTES))})
	return result


func clear() -> void:
	buffer.clear()
	digest = ""
	total = 0
	next = 0


func accept(payload: Dictionary) -> Dictionary:
	if not payload.has("part"):
		clear()
		return payload
	if payload.part==0:
		clear()
		total = int(payload.get("count",0))
		digest = str(payload.get("digest",""))
	if total<2 or total>MAX_PAGES or payload.part!=next or payload.get("count")!=total or payload.get("digest")!=digest or not payload.get("data") is String or payload.data.length()>PAGE_BYTES*2:
		clear()
		return {}
	var bytes := Marshalls.base64_to_raw(payload.data)
	if bytes.is_empty() or bytes.size()>PAGE_BYTES or (next+1<total and bytes.size()!=PAGE_BYTES):
		clear()
		return {}
	buffer.append_array(bytes)
	next += 1
	if next<total:
		return {}
	var encoded := buffer.get_string_from_utf8()
	var frame = JSON.parse_string(encoded) if encoded.sha256_text()==digest else null
	clear()
	return frame if frame is Dictionary else {}
