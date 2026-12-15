# res://scenes/3d_scenes/city_view.gd
extends Node3D

@onready var world_environment: WorldEnvironment = get_node_or_null("WorldEnvironment")
@onready var sun_light: DirectionalLight3D = get_node_or_null("DirectionalLight3D")
@onready var city_crafter: Node3D = $CityCrafter
@onready var rts_camera: RTSCamera3D = $RTSCamera3D
@onready var game_hud: GameHUD = $GameHUD
@onready var workspace_canvas: CanvasLayer = $FilofaxCanvas
@onready var outer_shell: OuterShell = $FilofaxCanvas/OuterShell

const ViewHostScript = preload("res://scenes/ui/shell_host/view_host.gd")
const UIActionCommandScript = preload("res://scenes/ui/shell_host/ui_action_command.gd")
const WorkspaceMountManagerScript = preload("res://scenes/ui/shell_host/workspace_mount_manager.gd")
const ShellRegistryScript = preload("res://scenes/ui/shell_host/shell_registry.gd")
const OperationsControllerScript = preload("res://systems/operations_controller.gd")
const DesktopSlipStackScene = preload("res://scenes/ui/feedback/desktop_slip_stack.tscn")
const IndicatorScene: PackedScene = preload("res://scenes/3d_scenes/indicators/district_indicator.tscn")
const DistrictOverlayRendererScript = preload("res://scripts/world/district_overlay_renderer.gd")
const MapOverlayProjectorScript = preload("res://systems/multilayer_info_loop/map_overlay_projector.gd")
const SkyEnvironmentControllerScript = preload("res://scripts/world/sky_environment_controller.gd")
const TurnProgressBannerScript = preload("res://scenes/ui/components/turn_progress_banner.gd")

var view_host: ViewHost = null
var workspace_mount_manager: WorkspaceMountManager = null
var order_shell: Control = null
var shell_customizer: Control = null
var feedback_inbox: Control = null
var directive_modal: Control = null
var _sky_controller: SkyEnvironmentController = null
var _turn_banner: Control = null

# Perceived ~20s sky/time progression state during turn processing
var _turn_visual_active: bool = false
var _turn_visual_elapsed: float = 0.0
var _turn_visual_duration: float = 20.0
var _turn_visual_start_day: int = 0
var _turn_visual_start_hour: float = 9.0
var _turn_visual_last_bucket: int = -1

# Spatial indicators & map overlay state
var _district_ground_nodes: Dictionary = {} # block_id -> MeshInstance3D
var _district_indicators: Dictionary = {}   # block_id -> Node3D (holder)
var _overlay_renderer: Node3D = null
var _active_map_overlay_id: String = "NONE"

func _ready() -> void:
	SystemLogger.log_info("[CityView] Initializing city view.")
	_validate_spatial_indicator_rules()
	OperationsControllerScript.initialize_commands()

	# 0. Initialize Config-Driven Sky & Solar Environment Controller
	_sky_controller = SkyEnvironmentControllerScript.new()
	_sky_controller.bind_nodes(world_environment, sun_light)
	_setup_turn_progress_banner()

	# 1. Mount WorkspaceMountManager & Presenter Host inside OuterShell
	if workspace_canvas != null:
		workspace_mount_manager = WorkspaceMountManagerScript.new()
		workspace_mount_manager.name = "WorkspaceMountManager"
		add_child(workspace_mount_manager)
		workspace_mount_manager.configure(workspace_canvas)

	if outer_shell != null:
		view_host = ViewHostScript.new()
		view_host.shell_node = outer_shell
		outer_shell.add_child(view_host)

		_setup_compiled_shell_host_views()
		_setup_shell_customizer()

		if outer_shell.has_signal("close_requested"):
			outer_shell.close_requested.connect(func(): workspace_canvas.visible = false)
		elif outer_shell.close_btn != null:
			outer_shell.close_btn.pressed.connect(func(): workspace_canvas.visible = false)

	# 2. Camera & 3D Picking
	if rts_camera != null:
		rts_camera.district_clicked.connect(_on_district_clicked)
		rts_camera.focus_on(city_crafter.global_position)

	# 3. HUD wiring
	if game_hud != null:
		game_hud.toggle_filofax_requested.connect(_toggle_workspace_visibility)
		if game_hud.has_signal("toggle_messages_inbox_requested"):
			game_hud.toggle_messages_inbox_requested.connect(_toggle_feedback_inbox_visibility)
		if game_hud.has_signal("map_overlay_selected"):
			game_hud.map_overlay_selected.connect(_on_map_overlay_selected)

	# 4. Synchronize Seed & Visual Layout
	var gs = ScenarioManifestManager.get_game_state()
	var active_seed: String = "default-city"
	var saved_layout: Dictionary = {}
	if gs != null and "world_state" in gs:
		active_seed = str(gs.world_state.get("metadata", {}).get("active_seed", "default-city"))
		saved_layout = gs.world_state.get("city_layout", {})
		var ui_state: Dictionary = gs.world_state.get("ui_state", {})
		if ui_state.has("active_map_overlay"):
			_active_map_overlay_id = str(ui_state["active_map_overlay"]).strip_edges().to_upper()

		var initial_day: int = int(gs.world_state.get("metadata", {}).get("current_sim_day", 0))
		var initial_hour: float = float(gs.world_state.get("metadata", {}).get("current_hour_of_day", _sky_controller.get_default_hour()))
		apply_turn_slice_time(initial_day, initial_hour)

		if gs.has_signal("turn_advanced"):
			gs.turn_advanced.connect(func(current_tick: int):
				_stop_perceived_turn_loop()
				var end_hour: float = float(gs.world_state.get("metadata", {}).get("current_hour_of_day", _sky_controller.get_default_hour()))
				apply_turn_slice_time(current_tick, end_hour)
				refresh_all_district_indicators()
				if is_instance_valid(_turn_banner) and _turn_banner.has_method("finish_turn"):
					_turn_banner.finish_turn()
				SystemLogger.log_info("[CityView] Mounted %d district ground indicators." % _district_ground_nodes.size())
			)
	elif _sky_controller != null:
		apply_turn_slice_time(0, _sky_controller.get_default_hour())

	if "seed_id" in city_crafter:
		city_crafter.seed_id = active_seed

	if not saved_layout.is_empty() and city_crafter.has_method("load_visual_layout"):
		city_crafter.load_visual_layout(saved_layout)

	# 5. Index District Nodes and Mount Visual Indicators & Overlay Renderer
	call_deferred("_initialize_spatial_ground_indicators")

func _exit_tree() -> void:
	_stop_perceived_turn_loop()
	OperationsControllerScript.clear_turn_slice_listener()
	if is_instance_valid(_turn_banner):
		if _turn_banner.has_method("finish_turn"):
			_turn_banner.finish_turn()
		_turn_banner.queue_free()
		_turn_banner = null
	if is_instance_valid(workspace_mount_manager):
		workspace_mount_manager.cleanup()
		workspace_mount_manager = null
	order_shell = null
	feedback_inbox = null
	if is_instance_valid(view_host):
		view_host.cleanup()
	for indicator in _district_indicators.values():
		if is_instance_valid(indicator):
			indicator.queue_free()
	_district_indicators.clear()
	if is_instance_valid(_overlay_renderer):
		_overlay_renderer.queue_free()
	_overlay_renderer = null
	_district_ground_nodes.clear()

func apply_turn_slice_time(sim_day: int, hour_of_day: float) -> void:
	if _sky_controller != null:
		_sky_controller.apply_sim_time(sim_day, hour_of_day)

func _validate_spatial_indicator_rules() -> void:
	assert(ScenarioManifestManager.has_module("fog_of_war"),
		"FATAL: [CityView] Active scenario manifest missing 'fog_of_war' registration.")

	var fow_rules: Dictionary = ScenarioManifestManager.load_module("fog_of_war")
	assert(not fow_rules.is_empty(), "FATAL: [CityView] Loaded 'fog_of_war' module is empty.")
	assert(fow_rules.has("spatial_indicators"), "FATAL: [CityView] Missing 'spatial_indicators' in fog_of_war rules.")

func _initialize_spatial_ground_indicators() -> void:
	_district_ground_nodes.clear()
	for child in city_crafter.get_children():
		if child is MeshInstance3D and child.has_meta("block_id"):
			var b_id: String = child.get_meta("block_id")
			_district_ground_nodes[b_id] = child

	if _overlay_renderer == null or not is_instance_valid(_overlay_renderer):
		_overlay_renderer = DistrictOverlayRendererScript.new()
		_overlay_renderer.name = "DistrictOverlayRenderer"
		city_crafter.add_child(_overlay_renderer)

	if _overlay_renderer.has_method("bind_district_ground_nodes"):
		_overlay_renderer.bind_district_ground_nodes(_district_ground_nodes)

	if game_hud != null and game_hud.has_method("set_selected_map_overlay"):
		game_hud.set_selected_map_overlay(_active_map_overlay_id)

	refresh_all_district_indicators()

func refresh_all_district_indicators() -> void:
	var perceived_views: Dictionary = {}
	var gs = ScenarioManifestManager.get_game_state()

	for b_id in _district_ground_nodes.keys():
		var view_data: Dictionary = {}
		if gs != null and gs.has_method("get_district_view"):
			view_data = gs.get_district_view(b_id)
		perceived_views[b_id] = view_data
		_apply_district_indicator_view(b_id, view_data)

	_refresh_map_overlay(perceived_views)

func refresh_district_indicator(block_id: String) -> void:
	if not _district_ground_nodes.has(block_id):
		return

	var gs = ScenarioManifestManager.get_game_state()
	var view_data: Dictionary = {}
	if gs != null and gs.has_method("get_district_view"):
		view_data = gs.get_district_view(block_id)

	_apply_district_indicator_view(block_id, view_data)



func _apply_district_indicator_view(block_id: String, view_data: Dictionary) -> void:
	if not _district_ground_nodes.has(block_id):
		return

	var ground_mesh: MeshInstance3D = _district_ground_nodes[block_id]
	var indicator: DistrictIndicator = _district_indicators.get(block_id, null)
	if indicator == null or not is_instance_valid(indicator):
		indicator = IndicatorScene.instantiate() as DistrictIndicator
		indicator.position = ground_mesh.position
		city_crafter.add_child(indicator)
		_district_indicators[block_id] = indicator

	indicator.update_from_view_data(view_data)

func _on_map_overlay_selected(overlay_id: String) -> void:
	_active_map_overlay_id = overlay_id.strip_edges().to_upper()
	if _active_map_overlay_id.is_empty():
		_active_map_overlay_id = "NONE"

	var gs = ScenarioManifestManager.get_game_state()
	if gs != null and "world_state" in gs:
		if not gs.world_state.has("ui_state") or not (gs.world_state["ui_state"] is Dictionary):
			gs.world_state["ui_state"] = {}
		gs.world_state["ui_state"]["active_map_overlay"] = _active_map_overlay_id

	refresh_all_district_indicators()

func _refresh_map_overlay(perceived_views: Dictionary) -> void:
	if _overlay_renderer == null or not is_instance_valid(_overlay_renderer):
		return

	var gs = ScenarioManifestManager.get_game_state()
	var ws: Dictionary = gs.world_state if (gs != null and "world_state" in gs) else {}
	var projection: Dictionary = MapOverlayProjectorScript.project_city_overlay(
		_active_map_overlay_id,
		perceived_views,
		ws
	)

	if _overlay_renderer.has_method("apply_projection"):
		_overlay_renderer.apply_projection(projection)

	if game_hud != null and game_hud.has_method("set_overlay_legend"):
		game_hud.set_overlay_legend(projection.get("legend", []))

func _get_active_calendar_year() -> int:
	var gs = ScenarioManifestManager.get_game_state()
	if gs != null and "world_state" in gs:
		return int(gs.world_state.get("metadata", {}).get("calendar_year", 0))
	return 0

func _setup_compiled_shell_host_views() -> void:
	_mount_shell_and_views("DOSSIER", [])

	if view_host != null and not view_host.ui_command_dispatched.is_connected(_on_ui_command_dispatched):
		view_host.ui_command_dispatched.connect(_on_ui_command_dispatched)

func _mount_shell_and_views(initial_domain: String, preserved_directives: Array) -> void:
	var current_year: int = _get_active_calendar_year()
	var active_shell_id: String = ShellRegistryScript.get_configured_shell_id(current_year)
	var active_manifest: Dictionary = ShellRegistryScript.get_shell_manifest(active_shell_id)
	var unlocked_shells: Array[Dictionary] = ShellRegistryScript.get_available_shells_for_year(current_year)

	if outer_shell != null and outer_shell.has_method("apply_shell_window_size"):
		outer_shell.apply_shell_window_size(active_manifest)

	if view_host != null:
		view_host.sync_shell_selector(unlocked_shells, active_shell_id)

	# A. Mount Era Presentation Spread resolved dynamically via Shell Manifest
	var spread_instance := ShellRegistryScript.instantiate_active_spread(current_year)
	if spread_instance and outer_shell:
		outer_shell.set_spread_wrapper(spread_instance)

	# B. Mount Navigation Spine
	var nav_view: Control = ShellRegistryScript.instantiate_generated_view("gen_navigation_bar.gd", current_year)
	view_host.set_navigation_component(nav_view)

	# C. Register Compiled Content Views
	view_host.register_view("DOSSIER", ShellRegistryScript.instantiate_generated_view("gen_district_docket.gd", current_year))
	view_host.register_view("FINANCE", ShellRegistryScript.instantiate_generated_view("gen_cashbook_ledger.gd", current_year))
	view_host.register_view("DIARY", ShellRegistryScript.instantiate_generated_view("gen_diary_log.gd", current_year))
	view_host.register_view("ROSTER", ShellRegistryScript.instantiate_generated_view("gen_roster_docket.gd", current_year))
	view_host.register_view("FAMILY_BIBLE", ShellRegistryScript.instantiate_generated_view("gen_family_bible.gd", current_year))
	view_host.register_view("MANAGEMENT", ShellRegistryScript.instantiate_generated_view("gen_org_management_docket.gd", current_year))
	
	# Sub-Docket Inspection Views
	view_host.register_view("ESTABLISHMENT_DOCKET", ShellRegistryScript.instantiate_generated_view("gen_establishment_docket.gd", current_year))
	view_host.register_view("STREET_RESIDENCES", ShellRegistryScript.instantiate_generated_view("gen_street_residences_docket.gd", current_year))
	view_host.register_view("RESIDENTIAL_DOCKET", ShellRegistryScript.instantiate_generated_view("gen_residential_docket.gd", current_year))
	view_host.register_view("OPERATIVE_DOSSIER", ShellRegistryScript.instantiate_generated_view("gen_operative_dossier.gd", current_year))
	
	# D. Mount Standalone Era Order Shell & Interactive Action Planner via WorkspaceMountManager
	order_shell = ShellRegistryScript.instantiate_active_order_shell(current_year)
	assert(order_shell != null, "FATAL: [CityView] ShellRegistry returned null order_shell.")

	var order_shell_size: Vector2 = ShellRegistryScript.get_active_order_shell_window_size(current_year)
	var inner_header: Control = order_shell.get_node_or_null("Layout/HeaderBar") as Control
	if inner_header != null:
		inner_header.visible = false

	assert(workspace_mount_manager != null, "FATAL: [CityView] WorkspaceMountManager is not initialized.")
	workspace_mount_manager.mount_existing_content(
		"ORDER_SHELL",
		order_shell,
		{
			"title_token": "UI_HDR_ORDER_SHELL",
			"window_size": order_shell_size,
			"allow_pop_out": true,
			"dock_on_os_close": true,
			"persistent": true,
			"initial_position": _compute_initial_order_shell_position(order_shell_size)
		},
		true
	)

	var action_planner_view: Control = ShellRegistryScript.instantiate_generated_view("gen_action_planner.gd", current_year)
	assert(order_shell.has_method("mount_view"), "FATAL: [CityView] Active order_shell missing 'mount_view' contract.")
	order_shell.mount_view("ACTION", action_planner_view)
	view_host.set_action_component(action_planner_view)

	for dir_item in preserved_directives:
		if action_planner_view != null and action_planner_view.has_method("add_directive"):
			action_planner_view.add_directive(dir_item)

	# E. Mount Feedback Inbox Shell via WorkspaceMountManager (single persistent instance)
	if not workspace_mount_manager.has_artifact("FEEDBACK_INBOX"):
		feedback_inbox = DesktopSlipStackScene.instantiate() as Control
		workspace_mount_manager.mount_existing_content(
			"FEEDBACK_INBOX",
			feedback_inbox,
			{
				"title_token": "UI_HDR_FEEDBACK_INBOX",
				"window_size": Vector2(400.0, 520.0),
				"allow_pop_out": true,
				"dock_on_os_close": true,
				"persistent": true,
				"start_hidden": true
			},
			false
		)

		if game_hud != null and feedback_inbox.has_signal("stack_count_changed"):
			feedback_inbox.stack_count_changed.connect(game_hud.update_unread_message_count)

		if view_host != null:
			view_host.set_desk_inbox(feedback_inbox)
			OperationsControllerScript.hydrate_pending_slips(view_host)

	# F. Query active order shell for its era-specific composer modal and bind to action planner & ViewHost
	assert(order_shell.has_method("get_slot"), "FATAL: [CityView] Active order_shell missing 'get_slot' contract.")
	directive_modal = order_shell.get_slot("MODAL")
	assert(directive_modal != null, "FATAL: [CityView] Active order_shell did not supply a MODAL slot.")
	assert(directive_modal.has_signal("directive_committed"), "FATAL: [CityView] Modal slot does not expose 'directive_committed' signal.")
	assert(action_planner_view != null and action_planner_view.has_method("add_directive"), "FATAL: [CityView] Action planner view is missing 'add_directive' contract.")

	if view_host != null:
		view_host.set_order_composer_node(directive_modal)

	if not directive_modal.directive_committed.is_connected(action_planner_view.add_directive):
		directive_modal.directive_committed.connect(action_planner_view.add_directive)

	if shell_customizer != null and "target_shell" in shell_customizer:
		shell_customizer.target_shell = active_shell_id

	OperationsControllerScript.refresh_domain_view(initial_domain, view_host)

func _handle_shell_switch(target_shell_id: String) -> void:
	var current_year: int = _get_active_calendar_year()
	var current_shell: String = ShellRegistryScript.get_configured_shell_id(current_year)
	if target_shell_id.is_empty() or target_shell_id == current_shell:
		return

	var preserved_directives: Array = []
	var active_planner: Control = view_host.get_action_component() if view_host != null else null
	if is_instance_valid(active_planner) and active_planner.has_method("get_staged_directives"):
		preserved_directives = active_planner.get_staged_directives().duplicate(true)

	var current_domain: String = "DOSSIER"
	if view_host != null and not view_host.get_active_domain().is_empty():
		current_domain = view_host.get_active_domain()

	ShellRegistryScript.set_active_shell(target_shell_id)
	if view_host != null and view_host.has_method("clear_registered_views"):
		view_host.clear_registered_views()

	_mount_shell_and_views(current_domain, preserved_directives)

func _setup_shell_customizer() -> void:
	var customizer_res = load("res://scenes/ui/shell_host/shell_customizer.tscn")
	if customizer_res and workspace_canvas:
		shell_customizer = customizer_res.instantiate()

		var active_shell_id: String = ShellRegistryScript.get_configured_shell_id(_get_active_calendar_year())
		if "target_shell" in shell_customizer:
			shell_customizer.target_shell = active_shell_id

		shell_customizer.visible = false
		shell_customizer.z_index = 20
		workspace_canvas.add_child(shell_customizer)

func _on_ui_command_dispatched(command: UIActionCommandScript) -> void:
	if command != null and str(command.action_code).to_lower() == "commit_turn_cycle":
		_start_perceived_turn_loop()
	var context_refs: Dictionary = {
		"action_planner": view_host.get_action_component() if view_host != null else null,
		"shell_customizer": shell_customizer,
		"workspace_mount_manager": workspace_mount_manager,
		"on_shell_switch": Callable(self, "_handle_shell_switch")
	}
	OperationsControllerScript.dispatch_ui_command(command, view_host, context_refs)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_TAB:
			_toggle_workspace_visibility()
			get_viewport().set_input_as_handled()

func _on_district_clicked(block_id: String) -> void:
	SystemLogger.log_info("[CityView] District clicked on 3D map: %s" % block_id)

	var gs = ScenarioManifestManager.get_game_state()
	if gs != null:
		if gs.has_method("set_selected_district"):
			gs.set_selected_district(block_id)
		elif "world_state" in gs:
			gs.world_state["selected_district_id"] = block_id

	if workspace_canvas != null and view_host != null:
		workspace_canvas.visible = true
		OperationsControllerScript.refresh_domain_view("DOSSIER", view_host, {"district_id": block_id})

func _toggle_workspace_visibility() -> void:
	if workspace_canvas == null:
		return

	workspace_canvas.visible = not workspace_canvas.visible
	if workspace_canvas.visible:
		if outer_shell != null:
			outer_shell.move_to_front()
			var vp_size: Vector2 = get_viewport().get_visible_rect().size
			var shell_size: Vector2 = outer_shell.size

			var min_y: float = 60.0
			var max_x: float = maxf(20.0, vp_size.x - shell_size.x - 20.0)
			var max_y: float = maxf(min_y, vp_size.y - 80.0)

			if outer_shell.global_position.x < 0.0 or outer_shell.global_position.x > max_x \
			or outer_shell.global_position.y < min_y or outer_shell.global_position.y > max_y:
				outer_shell.global_position = Vector2(
					maxf(20.0, (vp_size.x - shell_size.x) * 0.5),
					maxf(min_y, (vp_size.y - shell_size.y) * 0.5)
				)

		if workspace_mount_manager != null and workspace_mount_manager.has_artifact("ORDER_SHELL"):
			workspace_mount_manager.focus_artifact("ORDER_SHELL")

		if view_host != null:
			OperationsControllerScript.refresh_domain_view(view_host.get_active_domain(), view_host)

func _compute_initial_order_shell_position(pad_size: Vector2) -> Vector2:
	var vp := get_viewport()
	if vp == null:
		return Vector2(20.0, 60.0)
	var vp_size: Vector2 = vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return Vector2(20.0, 60.0)

	var target_x: float = 20.0
	var target_y: float = 60.0
	if outer_shell != null:
		target_x = outer_shell.global_position.x + outer_shell.size.x + 16.0
		target_y = outer_shell.global_position.y

	var max_x: float = maxf(20.0, vp_size.x - pad_size.x - 20.0)
	var max_y: float = maxf(60.0, vp_size.y - pad_size.y - 20.0)
	return Vector2(
		clampf(target_x, 20.0, max_x),
		clampf(target_y, 60.0, max_y)
	)

func _toggle_feedback_inbox_visibility() -> void:
	if workspace_mount_manager == null or workspace_canvas == null:
		return
	if not workspace_mount_manager.has_artifact("FEEDBACK_INBOX"):
		return

	var now_visible: bool = workspace_mount_manager.toggle_artifact_visibility("FEEDBACK_INBOX")
	if now_visible:
		workspace_canvas.visible = true

func _setup_turn_progress_banner() -> void:
	if _turn_banner != null and is_instance_valid(_turn_banner):
		return
	var tree := get_tree()
	var host_parent: Node = workspace_canvas if workspace_canvas != null else (tree.root if tree != null else null)
	if host_parent == null:
		return
	_turn_banner = TurnProgressBannerScript.new()
	_turn_banner.name = "TurnProgressBanner"
	_turn_banner.z_index = 30
	host_parent.add_child(_turn_banner)
	OperationsControllerScript.set_turn_slice_listener(Callable(self, "_on_turn_slice_progress"))

func _on_turn_slice_progress(slice_info: Dictionary) -> void:
	if not (slice_info is Dictionary):
		return
	var sim_day: int = int(slice_info.get("sim_day", 0))
	var hour_of_day: float = float(slice_info.get("hour_of_day", 0.0))
	apply_turn_slice_time(sim_day, hour_of_day)
	if is_instance_valid(_turn_banner) and _turn_banner.has_method("present_slice"):
		_turn_banner.present_slice(slice_info)

func _process(delta: float) -> void:
	if not _turn_visual_active:
		return
	_turn_visual_elapsed += maxf(0.0, delta)
	var ratio: float = clampf(_turn_visual_elapsed / maxf(0.1, _turn_visual_duration), 0.0, 1.0)
	var sim_hour: float = fposmod(_turn_visual_start_hour + ratio * 24.0, 24.0)
	var bucket: int = int(floor(sim_hour))
	var bucket_changed: bool = (bucket != _turn_visual_last_bucket)
	if bucket_changed:
		_turn_visual_last_bucket = bucket

	apply_turn_slice_time(_turn_visual_start_day, sim_hour)

	if is_instance_valid(_turn_banner) and _turn_banner.has_method("present_slice"):
		var gs = ScenarioManifestManager.get_game_state()
		var cal_date: String = ""
		if gs != null and "world_state" in gs and gs.world_state is Dictionary:
			cal_date = str(gs.world_state.get("metadata", {}).get("calendar_date", ""))
		_turn_banner.present_slice({
			"sim_day": _turn_visual_start_day,
			"calendar_date": cal_date,
			"hour_of_day": sim_hour,
			"hour_bucket": bucket,
			"bucket_changed": bucket_changed,
			"verb": "TURN_PROCESSING",
			"progress_ratio": ratio
		})

func _start_perceived_turn_loop() -> void:
	_turn_visual_active = true
	_turn_visual_elapsed = 0.0
	_turn_visual_last_bucket = -1

	var gs = ScenarioManifestManager.get_game_state()
	if gs != null and "world_state" in gs and gs.world_state is Dictionary:
		var meta: Dictionary = gs.world_state.get("metadata", {})
		_turn_visual_start_day = int(meta.get("current_sim_day", 0))
		var default_hr: float = _sky_controller.get_default_hour() if _sky_controller != null else 9.0
		_turn_visual_start_hour = float(meta.get("current_hour_of_day", default_hr))
	else:
		_turn_visual_start_day = 0
		_turn_visual_start_hour = 9.0

	if is_instance_valid(_turn_banner) and _turn_banner.has_method("present_slice"):
		var cal_date: String = ""
		if gs != null and "world_state" in gs and gs.world_state is Dictionary:
			cal_date = str(gs.world_state.get("metadata", {}).get("calendar_date", ""))
		_turn_banner.present_slice({
			"sim_day": _turn_visual_start_day,
			"calendar_date": cal_date,
			"hour_of_day": _turn_visual_start_hour,
			"hour_bucket": int(floor(fposmod(_turn_visual_start_hour, 24.0))),
			"bucket_changed": true,
			"verb": "TURN_PROCESSING",
			"progress_ratio": 0.0
		})

func _stop_perceived_turn_loop() -> void:
	_turn_visual_active = false
	_turn_visual_elapsed = 0.0
	_turn_visual_last_bucket = -1