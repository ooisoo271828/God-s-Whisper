class_name CanonicalJsonSerializer
extends RefCounted


static func serialize(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if value else "false"
		TYPE_INT:
			return str(value)
		TYPE_FLOAT:
			return JSON.stringify(value)
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(String(value))
		TYPE_DICTIONARY:
			return _serialize_dictionary(value)
		TYPE_ARRAY:
			return _serialize_array(value)
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY:
			return _serialize_array(Array(value))
		_:
			push_error("规范化序列化不支持类型：%d。" % typeof(value))
			return "null"


static func sha256(value: Variant) -> String:
	return serialize(value).sha256_text()


static func _serialize_dictionary(value: Dictionary) -> String:
	var keys: Array[String] = []
	for raw_key: Variant in value.keys():
		keys.append(String(raw_key))
	keys.sort()
	var parts := PackedStringArray()
	for key: String in keys:
		parts.append("%s:%s" % [JSON.stringify(key), serialize(value[key])])
	return "{%s}" % ",".join(parts)


static func _serialize_array(value: Array) -> String:
	var parts := PackedStringArray()
	for item: Variant in value:
		parts.append(serialize(item))
	return "[%s]" % ",".join(parts)
