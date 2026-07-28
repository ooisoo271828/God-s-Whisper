class_name ConfigLoadResult
extends RefCounted

var catalog: ConfigCatalog
var errors: Array[String] = []


func is_success() -> bool:
	return catalog != null and errors.is_empty()
