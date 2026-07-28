class_name OrganizationStateCollection
extends RefCounted

var _by_runtime_id: Dictionary = {}
var _runtime_id_by_definition_id: Dictionary = {}
var _organization_runtime_id_by_territory_cell: Dictionary = {}


func add(organization: Variant) -> bool:
	if organization == null or organization.runtime_id <= 0 or organization.definition_id.is_empty():
		return false
	if organization.base_location_runtime_id <= 0 or organization.manager_character_runtime_id <= 0:
		return false
	if _by_runtime_id.has(organization.runtime_id) or _runtime_id_by_definition_id.has(organization.definition_id):
		return false
	var seen_cells: Dictionary = {}
	for cell_runtime_id: int in organization.territory_cell_runtime_ids:
		if cell_runtime_id <= 0 or seen_cells.has(cell_runtime_id) or _organization_runtime_id_by_territory_cell.has(cell_runtime_id):
			return false
		seen_cells[cell_runtime_id] = true
	_by_runtime_id[organization.runtime_id] = organization
	_runtime_id_by_definition_id[organization.definition_id] = organization.runtime_id
	for cell_runtime_id: int in organization.territory_cell_runtime_ids:
		_organization_runtime_id_by_territory_cell[cell_runtime_id] = organization.runtime_id
	return true


func get_organization(runtime_id: int) -> Variant:
	return _by_runtime_id.get(runtime_id)


func get_organization_by_definition_id(definition_id: StringName) -> Variant:
	return get_organization(int(_runtime_id_by_definition_id.get(definition_id, 0)))


func get_count() -> int:
	return _by_runtime_id.size()


func has_organization(runtime_id: int) -> bool:
	return _by_runtime_id.has(runtime_id)


func get_owner_runtime_id(cell_runtime_id: int) -> int:
	return int(_organization_runtime_id_by_territory_cell.get(cell_runtime_id, 0))


func validate_references(map_state: Variant, characters: Variant) -> Array[String]:
	var errors: Array[String] = []
	for organization: Variant in _by_runtime_id.values():
		if not map_state.has_location(organization.base_location_runtime_id):
			errors.append("宗门%d引用了不存在的驻地%d。" % [organization.runtime_id, organization.base_location_runtime_id])
		if not characters.has_character(organization.manager_character_runtime_id):
			errors.append("宗门%d引用了不存在的管理者%d。" % [organization.runtime_id, organization.manager_character_runtime_id])
		for cell_runtime_id: int in organization.territory_cell_runtime_ids:
			if not map_state.has_cell(cell_runtime_id):
				errors.append("宗门%d领地格子%d不存在。" % [organization.runtime_id, cell_runtime_id])
		for character_runtime_id: int in organization.member_character_runtime_ids:
			var character: Variant = characters.get_character(character_runtime_id)
			if character == null:
				errors.append("宗门%d成员%d不存在。" % [organization.runtime_id, character_runtime_id])
			elif character.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d与人物%d的归属关系不一致。" % [organization.runtime_id, character_runtime_id])
	return errors


func to_canonical_array() -> Array[Dictionary]:
	var ids: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys():
		ids.append(int(raw_id))
	ids.sort()
	var result: Array[Dictionary] = []
	for runtime_id: int in ids:
		result.append(get_organization(runtime_id).to_canonical_dict())
	return result
