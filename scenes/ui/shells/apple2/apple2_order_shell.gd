# res://scenes/ui/shells/apple2/apple2_order_shell.gd
class_name Apple2OrderShell
extends PanelContainer

signal close_requested

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")
const StickyOrderPadScene = preload("res://scenes/ui/components/sticky_order_pad.tscn")

@onready var bezel_strip: PanelContainer = get_node_or_null("Layout/BezelStrip")
@onready var drag_handle: Label = get_node_or_null("Layout/HeaderBar/DragHandle")
@onready var close_btn: Button = get_node_or_null("Layout/HeaderBar/BtnClose")
@onready var screen_frame: PanelContainer = get_node_or_null("Layout/ScreenFrame")
@onready var action_slot: Control = get_node_or_null("Layout/ScreenFrame/ActionSlot")

var _is_dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO
var _directive_modal: Control = null

func _ready() -> void:
	RETRO_THEME.load_all_catalog_profiles("apple2")
	RETRO_THEME.register_theme_listener(apply_visual_skin)
	apply_visual_skin()
	_setup_era_modal()

	if drag_handle != null:
		drag_handle.text = tr("UI_HDR_ORDER_SHELL")
		drag_handle.mouse_filter = Control.MOUSE_FILTER_STOP
		drag_handle.gui_input.connect(_on_drag_input)

	if close_btn != null:
		close_btn.pressed.connect(func(): close_requested.emit())

func _exit_tree() -> void:
	RETRO_THEME.unregister_theme_listener(apply_visual_skin)

func _setup_era_modal() -> void:
	if _directive_modal == null:
		_directive_modal = StickyOrderPadScene.instantiate() as Control
		_directive_modal.visible = false
		_directive_modal.z_index = 25
		add_child(_directive_modal)

## Contract method for ViewHost / CityView to retrieve the active era composer
func get_directive_modal() -> Control:
	if _directive_modal == null:
		_setup_era_modal()
	return _directive_modal

## Applies explicit window size from ShellRegistry.get_active_order_shell_window_size()
func apply_window_size(target_size: Vector2) -> void:
	assert(target_size.x > 0.0 and target_size.y > 0.0,
		"FATAL: [Apple2OrderShell] Invalid target_size: %s" % str(target_size))
	custom_minimum_size = target_size
	size = target_size

func apply_visual_skin() -> void:
	theme = RETRO_THEME.create_godot_theme()

	var cover_style: StyleBoxFlat = RETRO_THEME.create_cover_style()
	var page_style: StyleBoxFlat = RETRO_THEME.create_page_style()

	# Molded CRT terminal chassis housing
	var chassis_sb := cover_style.duplicate() as StyleBoxFlat
	chassis_sb.set_corner_radius_all(6)
	chassis_sb.set_content_margin_all(8)
	chassis_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	chassis_sb.shadow_size = 7
	chassis_sb.shadow_offset = Vector2(3, 4)
	add_theme_stylebox_override("panel", chassis_sb)

	# Top vent / terminal status strip
	if bezel_strip != null:
		var strip_sb := StyleBoxFlat.new()
		strip_sb.bg_color = cover_style.bg_color.darkened(0.28)
		strip_sb.border_color = cover_style.border_color
		strip_sb.border_width_bottom = 2
		strip_sb.set_corner_radius_all(2)
		bezel_strip.add_theme_stylebox_override("panel", strip_sb)

	# Recessed CRT phosphor viewport frame
	if screen_frame != null:
		var crt_sb := page_style.duplicate() as StyleBoxFlat
		crt_sb.border_color = cover_style.border_color
		crt_sb.set_border_width_all(3)
		crt_sb.set_corner_radius_all(4)
		crt_sb.set_content_margin_all(6)
		screen_frame.add_theme_stylebox_override("panel", crt_sb)

func get_slot(slot_name: String) -> Control:
	match slot_name.to_upper():
		"MODAL", "COMPOSER", "DIRECTIVE_MODAL":
			return get_directive_modal()
		"ACTION", "PLANNER", "CONTENT":
			if action_slot != null:
				return action_slot
			return get_node_or_null("Layout/ScreenFrame/ActionSlot") as Control
		_:
			return get_node_or_null(slot_name) as Control

## Mounts a Control node into a named slot, clearing existing children immediately
func mount_view(
	slot_name: String,
	view_node: Control,
	free_existing: bool = true
) -> void:
	var target_slot: Control = get_slot(slot_name)
	if target_slot == null:
		push_error("[Apple2OrderShell] Unknown or missing slot: %s" % slot_name)
		return

	if view_node.get_parent() == target_slot:
		return

	if view_node.get_parent() != null:
		view_node.get_parent().remove_child(view_node)

	for child in target_slot.get_children():
		target_slot.remove_child(child)
		if free_existing:
			child.queue_free()

	target_slot.add_child(view_node)

func _on_drag_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.is_pressed():
			move_to_front()
			_is_dragging = true
			_drag_offset = global_position - get_global_mouse_position()
			accept_event()
		else:
			_is_dragging = false
			accept_event()
	elif event is InputEventMouseMotion and _is_dragging:
		global_position = get_global_mouse_position() + _drag_offset
		accept_event()