# res://scenes/ui/shell_host/view_host.gd
class_name ViewHost
extends Node

## Unified signal emitting structured UIActionCommand objects
const TACTILE_SFX = preload("res://systems/audio/tactile_sfx.gd")
signal ui_command_dispatched(command: UIActionCommand)
signal slip_filed(slip_data: Dictionary, destination: String)

@export var shell_node: OuterShell

# Generic map: domain_key (String) -> Control (Compiled View Instance)
var _views: Dictionary = {}
var _active_domain: String = ""
var _desk_inbox: Control = null
var _action_component: Control = null
var _order_composer: Control = null

func _ready() -> void:
	if shell_node == null:
		shell_node = get_parent() as OuterShell
	_connect_shell_signals()
	_refresh_ironman_save_state()
	SystemLogger.log_info("[ViewHost] View host ready.")

func _exit_tree() -> void:
	cleanup()

func _connect_shell_signals() -> void:
	if shell_node == null:
		return
	if shell_node.has_signal("shell_switch_requested"):
		var cb := Callable(self, "_on_shell_switch_requested")
		if not shell_node.is_connected("shell_switch_requested", cb):
			shell_node.connect("shell_switch_requested", cb)
	if shell_node.has_signal("save_game_requested"):
		var save_cb := Callable(self, "_on_save_game_requested")
		if not shell_node.is_connected("save_game_requested", save_cb):
			shell_node.connect("save_game_requested", save_cb)
	if shell_node.has_signal("end_turn_requested"):
		var end_cb := Callable(self, "_on_end_turn_requested")
		if not shell_node.is_connected("end_turn_requested", end_cb):
			shell_node.connect("end_turn_requested", end_cb)

func _on_shell_switch_requested(shell_id: String) -> void:
	TACTILE_SFX.play("binder_snap")
	ui_command_dispatched.emit(UIActionCommand.new("switch_shell", {"shell_id": shell_id}))

func _on_save_game_requested() -> void:
	ui_command_dispatched.emit(UIActionCommand.new("save_game", {}))

func _on_end_turn_requested() -> void:
	ui_command_dispatched.emit(UIActionCommand.new("commit_turn_cycle", {}))

func _refresh_ironman_save_state() -> void:
	var gs = ScenarioManifestManager.get_game_state()
	var is_ironman: bool = false
	if gs != null and "world_state" in gs:
		is_ironman = bool(gs.world_state.get("metadata", {}).get("ironman_mode", false))
	sync_save_button_state(is_ironman)

## Updates the OuterShell Save Game button enabled state (disabled when ironman_mode is true)
func sync_save_button_state(is_ironman: bool) -> void:
	_connect_shell_signals()
	if shell_node != null and shell_node.has_method("set_save_enabled"):
		shell_node.set_save_enabled(not is_ironman)

## Populates the OuterShell workspace switcher with year-unlocked shells
func sync_shell_selector(shells: Array[Dictionary], active_shell_id: String) -> void:
	_connect_shell_signals()
	_refresh_ironman_save_state()
	if shell_node != null and shell_node.has_method("populate_shell_options"):
		shell_node.populate_shell_options(shells, active_shell_id)

func set_action_component(action_control: Control) -> void:
	_action_component = action_control

	if action_control != null and action_control.has_signal("action_clicked"):
		var callback := Callable(self, "_on_view_action_clicked")
		if not action_control.is_connected("action_clicked", callback):
			action_control.connect("action_clicked", callback)

func get_action_component() -> Control:
	return _action_component

func set_order_composer_node(composer_control: Control) -> void:
	assert(is_instance_valid(composer_control), "FATAL: [ViewHost] Invalid order composer control passed to set_order_composer_node().")
	_order_composer = composer_control

func get_order_composer_node() -> Control:
	assert(is_instance_valid(_order_composer), "FATAL: [ViewHost] Order composer node accessed before registration.")
	return _order_composer

## Mounts any compiled navigation widget into the shell's generic NAV slot
func set_navigation_component(nav_bar: Control) -> void:
	if shell_node:
		shell_node.mount_view("NAV", nav_bar)
		if shell_node._active_spread != null and shell_node._active_spread.has_method("apply_visual_skin"):
			shell_node._active_spread.apply_visual_skin()

	if nav_bar != null and nav_bar.has_signal("action_clicked"):
		var callback := Callable(self, "_on_navigation_action_clicked")
		if not nav_bar.is_connected("action_clicked", callback):
			nav_bar.connect("action_clicked", callback)

func _on_navigation_action_clicked(action_code: String, payload: Dictionary = {}) -> void:
	var clean_code: String = action_code.strip_edges()
	if clean_code.is_empty():
		push_warning("[ViewHost] Navigation action did not provide an action_code.")
		return
	TACTILE_SFX.play("page_flip")
	ui_command_dispatched.emit(UIActionCommand.new(clean_code, payload))

## Registers any compiled UI view to an arbitrary string key from configuration
func register_view(domain_key: String, view_control: Control) -> void:
	SystemLogger.log_debug("[ViewHost] Registering view domain '%s'." % domain_key)
	if _views.has(domain_key):
		var old_view = _views[domain_key]
		if is_instance_valid(old_view) and old_view != view_control:
			if old_view.get_parent() != null:
				old_view.get_parent().remove_child(old_view)
			old_view.queue_free()
	_views[domain_key] = view_control

	if is_instance_valid(view_control):
		if view_control.has_signal("item_selected"):
			var item_cb := Callable(self, "_on_view_item_selected")
			if not view_control.is_connected("item_selected", item_cb):
				view_control.connect("item_selected", item_cb)
		if view_control.has_signal("action_clicked"):
			var act_cb := Callable(self, "_on_view_action_clicked")
			if not view_control.is_connected("action_clicked", act_cb):
				view_control.connect("action_clicked", act_cb)

func _prepare_spread_for_rebind() -> void:
	if shell_node != null and is_instance_valid(shell_node._active_spread) and shell_node._active_spread.has_method("prepare_for_rebind"):
		shell_node._active_spread.prepare_for_rebind()

func _refresh_spread_pagination() -> void:
	if shell_node != null and is_instance_valid(shell_node._active_spread) and shell_node._active_spread.has_method("refresh_pagination"):
		shell_node._active_spread.refresh_pagination()

## Swaps whatever view is currently mounted in CONTENT slot
func switch_to_domain(domain_key: String) -> void:
	if not _views.has(domain_key) or shell_node == null:
		SystemLogger.log_warn("[ViewHost] Cannot switch to unavailable domain '%s'." % domain_key)
		return

	var target_view = _views[domain_key]
	if not is_instance_valid(target_view):
		push_error("[ViewHost] Registered view '%s' has already been freed." % domain_key)
		_views.erase(domain_key)
		return

	_prepare_spread_for_rebind()
	_active_domain = domain_key
	shell_node.mount_view("CONTENT", target_view, false)
	_refresh_spread_pagination()

func get_active_domain() -> String:
	return _active_domain

## Pure Data Ingestion: Forwards arbitrary domain telemetry to active view's bind_data()
func update_active_view_data(display_data: Dictionary) -> void:
	if _views.has(_active_domain):
		var active_view: Control = _views[_active_domain]
		if is_instance_valid(active_view) and active_view.has_method("bind_data"):
			_prepare_spread_for_rebind()
			active_view.bind_data(display_data)
			_refresh_spread_pagination()

## Checks whether a registered domain view supports the inscribe_entry protocol
func supports_inscriptions(domain_key: String) -> bool:
	if _views.has(domain_key):
		var target_view: Control = _views[domain_key]
		return is_instance_valid(target_view) and target_view.has_method("inscribe_entry")
	return false

## Pure Inscription: Records an audit, transaction, or log entry into the target domain's ledger
func inscribe_entry_to_domain(domain_key: String, entry_data: Dictionary) -> void:
	if _views.has(domain_key):
		var target_view: Control = _views[domain_key]
		if is_instance_valid(target_view) and target_view.has_method("inscribe_entry"):
			var is_active: bool = (domain_key == _active_domain)
			if is_active:
				_prepare_spread_for_rebind()
			target_view.inscribe_entry(entry_data)
			if is_active:
				_refresh_spread_pagination()
	else:
		SystemLogger.log_warn("[ViewHost] Cannot inscribe entry: unknown domain '%s'." % domain_key)
		push_warning("[ViewHost] Cannot inscribe entry: unknown domain '%s'" % domain_key)

## Mounts the feedback desk inbox and connects its filing and triage signals
func set_desk_inbox(inbox_control: Control) -> void:
	_desk_inbox = inbox_control
	if _desk_inbox != null:
		if _desk_inbox.has_signal("slip_filed"):
			if not _desk_inbox.slip_filed.is_connected(_on_desk_slip_filed):
				_desk_inbox.slip_filed.connect(_on_desk_slip_filed)
		if _desk_inbox.has_signal("top_card_action"):
			if not _desk_inbox.top_card_action.is_connected(_on_desk_top_card_action):
				_desk_inbox.top_card_action.connect(_on_desk_top_card_action)

func _on_desk_slip_filed(slip_data: Dictionary, destination: String) -> void:
	TACTILE_SFX.play("paper_slip")
	inscribe_entry_to_domain(destination, slip_data)
	slip_filed.emit(slip_data, destination)
	ui_command_dispatched.emit(UIActionCommand.new("file_slip", {
		"destination": destination,
		"slip_data": slip_data
	}))

func _on_desk_top_card_action(action_id: String, payload: Dictionary) -> void:
	ui_command_dispatched.emit(UIActionCommand.new(action_id, payload))

## Presentation helper: Dispatches raw slip cards to the desk inbox
func push_feedback_slips(cards: Array) -> void:
	if _desk_inbox and _desk_inbox.has_method("push_cards"):
		_desk_inbox.push_cards(cards)

## Presentation helper: Ensures the feedback desk stack is visible and brought to the front
func show_feedback_inbox() -> void:
	if _desk_inbox != null:
		_desk_inbox.visible = true
		_desk_inbox.move_to_front()
		var parent_node := _desk_inbox.get_parent()
		if parent_node is CanvasLayer:
			(parent_node as CanvasLayer).visible = true
		elif shell_node != null and shell_node.get_parent() is CanvasLayer:
			(shell_node.get_parent() as CanvasLayer).visible = true

## Frees registered domain views and action planner without tearing down persistent desk inbox
func clear_registered_views() -> void:
	_prepare_spread_for_rebind()
	for domain_key in _views.keys():
		var v = _views[domain_key]
		if is_instance_valid(v):
			if v.get_parent() != null:
				v.get_parent().remove_child(v)
			v.queue_free()
	_views.clear()
	_action_component = null
	_order_composer = null

## Cleanly frees all registered view instances and clears cached references
func cleanup() -> void:
	_prepare_spread_for_rebind()
	for domain_key in _views.keys():
		var v = _views[domain_key]
		if is_instance_valid(v):
			if v.get_parent() != null:
				v.get_parent().remove_child(v)
			v.free()
	_views.clear()
	_active_domain = ""
	_action_component = null
	_order_composer = null

	if is_instance_valid(_desk_inbox) and _desk_inbox.get_parent() == null:
		_desk_inbox.free()
	_desk_inbox = null

func _on_view_item_selected(target_route: String, filter_key: Variant) -> void:
	TACTILE_SFX.play("typewriter_click")
	ui_command_dispatched.emit(UIActionCommand.new(target_route, {"filter_key": filter_key}))

func _on_view_action_clicked(action_code: String, payload: Dictionary = {}) -> void:
	TACTILE_SFX.play("typewriter_click")
	ui_command_dispatched.emit(UIActionCommand.new(action_code, payload))