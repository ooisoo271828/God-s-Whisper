class_name QueryService
extends RefCounted

var _world_state: WorldState
var _calendar_service: CalendarService
var _config_catalog: ConfigCatalog
var _state_hash_service := StateHashService.new()


func _init(world_state: WorldState, calendar_service: CalendarService, config_catalog: ConfigCatalog) -> void:
	_world_state = world_state
	_calendar_service = calendar_service
	_config_catalog = config_catalog


func get_world_overview() -> WorldOverviewSnapshot:
	var snapshot := WorldOverviewSnapshot.new()
	snapshot.status = &"READY" if _world_state.is_initialized else &"UNINITIALIZED"
	snapshot.absolute_sim_tick = _world_state.absolute_sim_tick
	snapshot.world_seed = _world_state.world_seed
	snapshot.project_version = String(ProjectSettings.get_setting("application/config/version", "-"))
	snapshot.rules_version = ConfigService.CURRENT_RULES_VERSION
	if _config_catalog != null:
		snapshot.data_version = _config_catalog.data_version
		snapshot.data_manifest_hash = _config_catalog.manifest_hash
		snapshot.calendar_profile_id = _config_catalog.calendar_profile_id
		snapshot.calendar_profile_version = _config_catalog.calendar_profile_version
	if _world_state.is_initialized:
		snapshot.next_runtime_id = _world_state.runtime_id_allocator.next_runtime_id
		snapshot.random_algorithm_version = _world_state.random_streams.ALGORITHM_VERSION
		snapshot.random_stream_count = _world_state.random_streams.get_stream_count()
		snapshot.event_count = _world_state.event_store.get_event_count()
		snapshot.state_hash_schema_version = StateHashService.STATE_HASH_SCHEMA_VERSION
		snapshot.state_hash = _state_hash_service.calculate(_world_state, _config_catalog)
		snapshot.calendar_date = _calendar_service.date_from_sim_tick(_world_state.absolute_sim_tick)
		if snapshot.calendar_date != null:
			snapshot.calendar_display = snapshot.calendar_date.format_display()
		for event: DomainEvent in _world_state.event_store.get_recent_events(8):
			snapshot.last_event_id = event.event_id
			snapshot.log_lines.append(_format_event(event))
	else:
		snapshot.log_lines.append("模拟会话尚未初始化。")
	return snapshot


func _format_event(event: DomainEvent) -> String:
	match event.event_type:
		&"world_initialized":
			return "[事件#%d] 世界已初始化：种子%d，数据版本%s。" % [event.event_id, event.structured_payload.get("world_seed", 0), event.structured_payload.get("data_version", "-")]
		&"time_advanced":
			return "[事件#%d] 时间从SimTick %d推进至%d。" % [event.event_id, event.structured_payload.get("from_tick", 0), event.structured_payload.get("to_tick", 0)]
		&"command_rejected":
			return "[事件#%d] 命令#%d被拒绝：%s。" % [event.event_id, event.source_command_id, event.result_code]
		_:
			return "[事件#%d] %s：%s。" % [event.event_id, event.event_type, event.result_code]
