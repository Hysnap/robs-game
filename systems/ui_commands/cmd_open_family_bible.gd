# res://systems/ui_commands/cmd_open_family_bible.gd
extends RefCounted

const SocietyQueriesScript = preload("res://systems/society_queries.gd")
const IntelManagerScript = preload("res://systems/multilayer_info_loop/intel_manager.gd")
const CalendarHelperScript = preload("res://systems/calendar_helper.gd")
const FamilyTreeGraphBuilderScript = preload("res://systems/multilayer_info_loop/family_tree_graph_builder.gd")
const NodeBoardCanvasScene: PackedScene = preload("res://scenes/ui/components/node_board_canvas.tscn")

const GRAPH_ARTIFACT_ID := "FAMILY_BIBLE_GRAPH"
const GRAPH_WINDOW_SIZE := Vector2(760.0, 520.0)

## Switches to the Family Bible view and binds Fog-of-War filtered subject-centric lineage and vital records
static func execute(payload: Dictionary, view_host: ViewHost, context_refs: Dictionary = {}) -> void:
	if view_host == null:
		return

	var gs = ScenarioManifestManager.get_game_state()
	if gs == null or not "world_state" in gs:
		return

	var ws: Dictionary = gs.world_state
	var current_sim_day: int = CalendarHelperScript.get_current_sim_day(ws)
	var intel_ctx: Dictionary = IntelManagerScript.build_player_intel_context(ws)

	var subject_id: int = _resolve_subject_resident_id(payload, intel_ctx)
	var bible_data: Dictionary = SocietyQueriesScript.get_subject_family_tree(subject_id, intel_ctx, current_sim_day)

	view_host.switch_to_domain("FAMILY_BIBLE")
	view_host.update_active_view_data(bible_data)

	_mount_or_refresh_graph_window(bible_data, view_host, context_refs)

static func _mount_or_refresh_graph_window(
	bible_data: Dictionary,
	view_host: ViewHost,
	context_refs: Dictionary
) -> void:
	var mount_mgr: WorkspaceMountManager = context_refs.get("workspace_mount_manager", null) as WorkspaceMountManager
	if mount_mgr == null or not is_instance_valid(mount_mgr):
		return

	var graph_snapshot: Dictionary = FamilyTreeGraphBuilderScript.from_family_bible_data(bible_data)
	var factory := func() -> Control:
		var board: NodeBoardCanvas = NodeBoardCanvasScene.instantiate() as NodeBoardCanvas
		assert(board != null, "FATAL: [cmd_open_family_bible] Failed to instantiate NodeBoardCanvasScene.")
		board.node_activated.connect(func(_node_id: String, meta: Dictionary) -> void:
			if not is_instance_valid(view_host):
				return
			if bool(meta.get("is_subject", false)):
				return
			var target_res_id: int = int(meta.get("resident_id", 0))
			if target_res_id > 0:
				execute({"subject_resident_id": target_res_id}, view_host, context_refs)
		)
		return board

	var frame: ArtifactWindowFrame = mount_mgr.open_or_focus(
		GRAPH_ARTIFACT_ID,
		factory,
		{
			"title_token": "UI_HDR_FAMILY_BIBLE_GRAPH",
			"window_size": GRAPH_WINDOW_SIZE,
			"allow_pop_out": true,
			"dock_on_os_close": true,
			"persistent": false
		}
	)

	var active_board: NodeBoardCanvas = frame.get_content() as NodeBoardCanvas
	if active_board != null:
		active_board.bind_graph(graph_snapshot)

static func _resolve_subject_resident_id(payload: Dictionary, intel_ctx: Dictionary) -> int:
	for key in ["subject_resident_id", "resident_id", "filter_key"]:
		if payload.has(key):
			var raw_val: Variant = payload[key]
			if typeof(raw_val) == TYPE_INT or (typeof(raw_val) == TYPE_STRING and str(raw_val).is_valid_int()):
				var parsed: int = int(raw_val)
				if parsed > 0:
					return parsed

	for raw_crew_id in intel_ctx.get("crew_resident_ids", []):
		var crew_id: int = int(raw_crew_id)
		if crew_id > 0:
			return crew_id

	return 0