# res://systems/operations_controller.gd
class_name OperationsController
extends RefCounted

const SimControllerScript = preload("res://systems/sim_controller.gd")
const CalendarHelperScript = preload("res://systems/calendar_helper.gd")
const FeedbackTranslatorScript = preload("res://scenes/ui/feedback/feedback_translator.gd")
const UIActionCommandScript = preload("res://scenes/ui/shell_host/ui_action_command.gd")
const FileSystemCrawlerScript = preload("res://systems/file_system_crawler.gd")
const OrgRecordLedgerScript = preload("res://systems/economy/org_record_ledger.gd")

const UI_COMMANDS_DIR := "res://systems/ui_commands/"

const _SUB_DOCKET_FALLBACKS: Dictionary = {
	"ESTABLISHMENT_DOCKET": "DOSSIER",
	"RESIDENTIAL_DOCKET": "ROSTER",
	"OPERATIVE_DOSSIER": "ROSTER"
}

static var _command_scripts: Dictionary = {} # "open_roster" -> Script
static var _commands_initialized: bool = false
static var _domain_route_cache: Dictionary = {} # "ESTABLISHMENT_DOCKET" -> { "filter_key": 42, ... }
static var _turn_slice_listener: Callable = Callable()
static var _dev_timing_enabled: bool = false

## Crawls res://systems/ui_commands/ for cmd_*.gd handlers and caches them in memory
static func initialize_commands(force_reload: bool = false) -> void:
	if _commands_initialized and not force_reload:
		return

	_command_scripts.clear()
	var paths: Array[String] = FileSystemCrawlerScript.find_files_recursive(UI_COMMANDS_DIR, "", ".gd")
	for path in paths:
		var file_name: String = path.get_file().get_basename().to_lower()
		if not file_name.begins_with("cmd_"):
			continue
		var action_key: String = file_name.trim_prefix("cmd_")
		assert(not action_key.is_empty(), "FATAL: [OperationsController] Invalid command script filename: %s" % path)
		var script_res = load(path)
		assert(script_res != null, "FATAL: [OperationsController] Failed to load UI command script: %s" % path)
		_command_scripts[action_key] = script_res

	_commands_initialized = true
	SystemLogger.log_info("[OperationsController] Registered %d UI command scripts from %s." % [_command_scripts.size(), UI_COMMANDS_DIR])

## Primary entry point for unified UI action commands crossing the MVC boundary
static func dispatch_ui_command(command: UIActionCommandScript, view_host: ViewHost, context_refs: Dictionary = {}) -> void:
	initialize_commands()
	assert(command != null, "FATAL: [OperationsController] Received null UIActionCommand.")
	var code: String = command.action_code.strip_edges().to_lower()
	assert(not code.is_empty(), "FATAL: [OperationsController] Received empty UIActionCommand.action_code.")
	assert(_command_scripts.has(code), "FATAL: [OperationsController] Unregistered UI command '%s' (expected %scmd_%s.gd)." % [code, UI_COMMANDS_DIR, code])

	var handler_script = _command_scripts[code]
	handler_script.execute(command.payload, view_host, context_refs)

	if view_host != null and not command.payload.is_empty():
		var active_dom: String = view_host.get_active_domain().strip_edges().to_upper()
		if not active_dom.is_empty():
			_domain_route_cache[active_dom] = command.payload.duplicate(true)

## Refreshes a named domain view by invoking its canonical open_<domain> command script
static func refresh_domain_view(domain_key: String, view_host: ViewHost, payload: Dictionary = {}) -> void:
	if view_host == null or domain_key.is_empty():
		return
	initialize_commands()

	var norm_domain: String = domain_key.strip_edges().to_upper()
	var effective_payload: Dictionary = payload.duplicate(true)
	if not effective_payload.is_empty():
		_domain_route_cache[norm_domain] = effective_payload.duplicate(true)
	elif _domain_route_cache.has(norm_domain):
		effective_payload = (_domain_route_cache[norm_domain] as Dictionary).duplicate(true)
	elif _SUB_DOCKET_FALLBACKS.has(norm_domain):
		norm_domain = _SUB_DOCKET_FALLBACKS[norm_domain]

	var open_code: String = "open_" + norm_domain.to_lower()
	if _command_scripts.has(open_code):
		_command_scripts[open_code].execute(effective_payload, view_host, {})
	else:
		view_host.switch_to_domain(norm_domain)

static func execute_staged_cycle(staged_orders: Array, view_host: ViewHost = null) -> Dictionary:
	var cycle_start_usec: int = Time.get_ticks_usec()
	SystemLogger.log_info("[OperationsController] Executing %d staged directives." % staged_orders.size())
	var gs = ScenarioManifestManager.get_game_state()
	if gs == null or not "world_state" in gs:
		SystemLogger.log_error("[OperationsController] GameState or world_state unmounted.")
		push_error("[OperationsController] GameState or world_state unmounted.")
		return {}

	if staged_orders.is_empty():
		SystemLogger.log_info("[OperationsController] No directives staged: executing idle turn cycle.")

	# 1. Run pure simulation cycle with chronological slice progress (bucket-change pulse tracking)
	var sim_start_usec: int = Time.get_ticks_usec()
	var last_bucket: int = -1
	var slice_cb := func(slice_info: Dictionary) -> void:
		if not (slice_info is Dictionary):
			return
		var bucket: int = int(slice_info.get("hour_bucket", -1))
		var bucket_changed: bool = (bucket != last_bucket)
		if bucket_changed:
			last_bucket = bucket
		var enriched: Dictionary = slice_info.duplicate(true)
		enriched["bucket_changed"] = bucket_changed
		if _turn_slice_listener.is_valid():
			_turn_slice_listener.call(enriched)

	var report: Dictionary = SimControllerScript.process_turn_cycle(gs.world_state, staged_orders, slice_cb)
	var sim_ms: float = float(Time.get_ticks_usec() - sim_start_usec) / 1000.0

	# 2. Ingest outcome slips via FeedbackTranslator & persist as PENDING in org_records
	var fb_start_usec: int = Time.get_ticks_usec()
	var current_day_tick: int = int(report["current_sim_day"]) if (report.has("current_sim_day") and report["current_sim_day"] != null) else CalendarHelperScript.get_current_sim_day(gs.world_state)
	var ops: Dictionary = gs.world_state.get("operations", {})
	var org_id: String = str(ops.get("crew_org_id", "ORG:CREW_ENTERPRISE")).strip_edges()
	var hq_estab_id: int = int(ops.get("hq_establishment_id", 0))

	var events: Array = report.get("executed_events", [])
	var cards: Array = FeedbackTranslatorScript.triggers_to_slip_cards(events)
	for card in cards:
		if card is Dictionary:
			var rec_id: int = OrgRecordLedgerScript.record_slip(org_id, card, current_day_tick, hq_estab_id, "PENDING")
			if rec_id > 0:
				card["record_id"] = rec_id

	# 2b. Persist turn diary memos as FILED DIARY records scoped to current_day_tick
	var current_date_str: String = str(report.get("calendar_date", "Shift Report"))
	for memo in report.get("diary_memos", []):
		var memo_text: String = "[%s] %s" % [current_date_str, str(memo)]
		OrgRecordLedgerScript.record_slip(
			org_id,
			{
				"stationery_profile": "DIARY_MEMO",
				"destination": "DIARY",
				"display_text": memo_text,
				"tick": current_day_tick
			},
			current_day_tick,
			hq_estab_id,
			"FILED",
			"DIARY",
			"DAY",
			str(current_day_tick)
		)
	var feedback_ms: float = float(Time.get_ticks_usec() - fb_start_usec) / 1000.0

	# 3. If a ViewHost is present, update the UI layers using the typed mount contract
	var ui_start_usec: int = Time.get_ticks_usec()
	if view_host != null:
		var planner_view: Control = view_host.get_action_component()
		if is_instance_valid(planner_view) and planner_view.has_method("clear_staged_directives"):
			planner_view.clear_staged_directives()

		if not cards.is_empty():
			view_host.push_feedback_slips(cards)
			if view_host.has_method("show_feedback_inbox"):
				view_host.show_feedback_inbox()

		refresh_domain_view(view_host.get_active_domain(), view_host)
	var ui_ms: float = float(Time.get_ticks_usec() - ui_start_usec) / 1000.0

	# 4. Notify world of timeline step
	var notify_start_usec: int = Time.get_ticks_usec()
	if gs.has_signal("turn_advanced"):
		gs.turn_advanced.emit(current_day_tick)
	var notify_ms: float = float(Time.get_ticks_usec() - notify_start_usec) / 1000.0

	var total_ms: float = float(Time.get_ticks_usec() - cycle_start_usec) / 1000.0
	SystemLogger.log_info("[OperationsController] Operational cycle produced %d feedback cards." % cards.size())
	if _dev_timing_enabled:
		SystemLogger.log_info(
			"[OperationsController][DEV_TIMING] day=%d horizon=%s total=%.2fms | sim=%.2fms feedback_ledger=%.2fms ui_sync=%.2fms turn_notify=%.2fms (events=%d cards=%d)"
			% [
				current_day_tick,
				str(report.get("time_horizon", "day")),
				total_ms,
				sim_ms,
				feedback_ms,
				ui_ms,
				notify_ms,
				events.size(),
				cards.size()
			]
		)
	return report

## Hydrates unread PENDING desk slips from org_records into the active ViewHost inbox on session load
static func hydrate_pending_slips(view_host: ViewHost) -> void:
	if view_host == null:
		return
	var gs = ScenarioManifestManager.get_game_state()
	if gs == null or not "world_state" in gs:
		return

	var org_id: String = str(gs.world_state.get("operations", {}).get("crew_org_id", "ORG:CREW_ENTERPRISE")).strip_edges()
	var pending_cards: Array[Dictionary] = OrgRecordLedgerScript.get_pending_slips(org_id)
	if not pending_cards.is_empty():
		view_host.push_feedback_slips(pending_cards)

static func set_turn_slice_listener(listener: Callable) -> void:
	_turn_slice_listener = listener

static func clear_turn_slice_listener() -> void:
	_turn_slice_listener = Callable()

static func set_dev_timing_enabled(enabled: bool) -> void:
	_dev_timing_enabled = enabled

static func is_dev_timing_enabled() -> bool:
	return _dev_timing_enabled