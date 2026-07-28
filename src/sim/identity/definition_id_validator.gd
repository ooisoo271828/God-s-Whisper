class_name DefinitionIdValidator
extends RefCounted

const MAX_LENGTH: int = 96


static func is_valid(value: String) -> bool:
	if value.is_empty() or value.length() > MAX_LENGTH:
		return false
	if value.begins_with("_") or value.ends_with("_") or value.contains("__"):
		return false
	for index: int in range(value.length()):
		var code := value.unicode_at(index)
		var is_lowercase_letter := code >= 97 and code <= 122
		var is_digit := code >= 48 and code <= 57
		if index == 0 and not is_lowercase_letter:
			return false
		if index > 0 and not is_lowercase_letter and not is_digit and code != 95:
			return false
	return true
