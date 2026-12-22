extends RefCounted

const MAX_SAFE_JSON_INTEGER: int = 9007199254740991


static func canonicalize(value, path: String = "$") -> Dictionary:
	# Build the diagnostic path only on failure. On success the only containers
	# allocated per tree node are the detached arrays and dictionaries themselves.
	var error: Array[String] = []
	var normalized = _normalize(value, error)
	if not error.is_empty():
		return _failure(path + error[0], error[1])
	return {"success": true, "value": normalized, "error": ""}


static func _normalize(value, error: Array[String]):
	var kind := typeof(value)
	if kind == TYPE_STRING or kind == TYPE_BOOL or kind == TYPE_NIL:
		return value
	if kind == TYPE_FLOAT:
		var n: float = value
		if not is_finite(n):
			error.assign(["", "Non-finite floating-point value"])
		elif n != floorf(n):
			return n
		elif absf(n) <= float(MAX_SAFE_JSON_INTEGER):
			return int(n)
		else:
			error.assign(["", "Integer-valued number exceeds the safe JSON range"])
	elif kind == TYPE_INT:
		var n: int = value
		if n >= -MAX_SAFE_JSON_INTEGER and n <= MAX_SAFE_JSON_INTEGER:
			return n
		error.assign(["", "Integer exceeds the safe JSON range"])
	elif kind == TYPE_DICTIONARY:
		var source: Dictionary = value
		var output := {}
		for key in source:
			if typeof(key) != TYPE_STRING:
				error.assign(["", "Dictionary keys must be String"])
				return null
			output[key] = _normalize(source[key], error)
			if not error.is_empty():
				error[0] = "." + key + error[0]
				return null
		return output
	elif kind == TYPE_ARRAY:
		var source: Array = value
		var output := []
		output.resize(source.size())
		for index in range(source.size()):
			output[index] = _normalize(source[index], error)
			if not error.is_empty():
				error[0] = "[%d]" % index + error[0]
				return null
		return output
	else:
		error.assign(["", "Godot runtime value is forbidden in network DTO: %s" % type_string(kind)])
	return null


static func canonical_json(value) -> String:
	var normalized: Dictionary = canonicalize(value)
	if not bool(normalized.get("success", false)):
		return ""
	return JSON.stringify(normalized.get("value"), "", true, true)


static func payload_hash(value) -> String:
	var encoded: String = canonical_json(value)
	return encoded.sha256_text() if not encoded.is_empty() else ""


static func finalize_json_checksum(value: Dictionary) -> Dictionary:
	var candidate: Dictionary = value.duplicate(false)
	candidate["checksum"] = ""
	var round_trip: Dictionary = json_round_trip(candidate)
	if not bool(round_trip.get("success", false)) or not round_trip.get("value") is Dictionary:
		return {}
	# JSON.parse_string has already detached every descendant.
	candidate = round_trip.value
	var payload := candidate.duplicate(false)
	payload.erase("checksum")
	candidate["checksum"] = payload_hash(payload)
	return candidate


static func json_round_trip(value) -> Dictionary:
	var encoded: String = canonical_json(value)
	if encoded.is_empty():
		return {"success": false, "value": {}, "error": "Value is not JSON-safe"}
	var decoded = JSON.parse_string(encoded)
	if decoded == null:
		return {"success": false, "value": {}, "error": "Canonical JSON could not be decoded"}
	return {"success": true, "value": decoded, "error": ""}


static func validate_exact_fields(value: Dictionary, required_fields: Array[String]) -> Dictionary:
	for field in required_fields:
		if not value.has(field):
			return validation_failure("MISSING_FIELD", "Required field is missing: %s" % field)
	for raw_key in value.keys():
		if typeof(raw_key) != TYPE_STRING:
			return validation_failure("INVALID_FIELD_NAME", "Envelope field names must be String")
		var key: String = String(raw_key)
		if not required_fields.has(key):
			return validation_failure("UNEXPECTED_FIELD", "Unexpected envelope field: %s" % key)
	return validation_success()


static func is_json_integer(value) -> bool:
	var value_type: int = typeof(value)
	if value_type == TYPE_INT:
		var integer_value: int = int(value)
		return integer_value >= -MAX_SAFE_JSON_INTEGER and integer_value <= MAX_SAFE_JSON_INTEGER
	if value_type != TYPE_FLOAT:
		return false
	var number: float = float(value)
	return not is_nan(number) \
		and not is_inf(number) \
		and absf(number) <= float(MAX_SAFE_JSON_INTEGER) \
		and number == floor(number)


static func require_string(value: Dictionary, field: String, allow_empty: bool = false) -> Dictionary:
	if typeof(value.get(field)) != TYPE_STRING:
		return validation_failure("INVALID_FIELD_TYPE", "%s must be a String" % field)
	if not allow_empty and String(value[field]).strip_edges().is_empty():
		return validation_failure("EMPTY_FIELD", "%s cannot be empty" % field)
	return validation_success()


static func require_dictionary(value: Dictionary, field: String) -> Dictionary:
	if typeof(value.get(field)) != TYPE_DICTIONARY:
		return validation_failure("INVALID_FIELD_TYPE", "%s must be an Object/Dictionary" % field)
	return validation_success()


static func require_boolean(value: Dictionary, field: String) -> Dictionary:
	if typeof(value.get(field)) != TYPE_BOOL:
		return validation_failure("INVALID_FIELD_TYPE", "%s must be a Boolean" % field)
	return validation_success()


static func require_json_integer(value: Dictionary, field: String) -> Dictionary:
	if not is_json_integer(value.get(field)):
		return validation_failure("INVALID_FIELD_TYPE", "%s must be an integer-valued JSON number" % field)
	return validation_success()


static func validation_success() -> Dictionary:
	return {"success": true, "error_code": "", "message": ""}


static func validation_failure(error_code: String, message: String) -> Dictionary:
	return {"success": false, "error_code": error_code, "message": message}


static func _failure(path: String, message: String) -> Dictionary:
	return {
		"success": false,
		"value": null,
		"error": "%s: %s" % [path, message],
	}
