# res://scenes/ui/components/artifact_window_frame.gd
class_name ArtifactWindowFrame
extends PanelContainer

signal focus_requested(artifact_id: String)
signal close_requested(artifact_id: String)
signal tear_off_state_changed(artifact_id: String, is_popped_out: bool)

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")

@onready var header_bar: HBoxContainer = get_node_or_null("Layout/HeaderBar")
@onready var drag_handle: Label = get_node_or_null("Layout/HeaderBar/DragHandle")
@onready var btn_pop_out: Button = get_node_or_null("Layout/HeaderBar/BtnPopOut")
@onready var btn_close: Button = get_node_or_null("Layout/HeaderBar/BtnClose")
@onready var content_host: MarginContainer = get_node_or_null("Layout/ContentHost")

var artifact_id: String = ""
var title_token: String = ""
var allow_pop_out: bool = true
var dock_on_os_close: bool = true

var _content_node: Control = null
var _is_dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO
var _os_window: Window = null
var _os_window_root: PanelContainer = null
var _os_window_content_host: MarginContainer = null
var _saved_docked_position: Vector2 = Vector2.ZERO
var _saved_os_position: Vector2i = Vector2i(-1, -1)
var _saved_os_size: Vector2i = Vector2i.ZERO

func _ready() -> void:
	RETRO_THEME.register_theme_listener(apply_visual_skin)
	apply_visual_skin()

	if drag_handle != null:
		drag_handle.mouse_filter = Control.MOUSE_FILTER_STOP
		drag_handle.gui_input.connect(_on_drag_input)
	if btn_pop_out != null:
		btn_pop_out.text = tr("UI_BTN_POP_OUT")
		btn_pop_out.visible = allow_pop_out
		btn_pop_out.pressed.connect(pop_out)
	if btn_close != null:
		btn_close.pressed.connect(func(): close_requested.emit(artifact_id))

	_refresh_title()

func _exit_tree() -> void:
	RETRO_THEME.unregister_theme_listener(apply_visual_skin)
	_teardown_os_window(false)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		focus_requested.emit(artifact_id)

## Configures identity, localized header token, size, and tear-off options
func configure(
	p_artifact_id: String,
	p_title_token: String,
	p_window_size: Vector2,
	p_allow_pop_out: bool = true,
	p_dock_on_os_close: bool = true
) -> void:
	assert(not p_artifact_id.strip_edges().is_empty(), "FATAL: [ArtifactWindowFrame] artifact_id cannot be empty.")
	assert(p_window_size.x > 0.0 and p_window_size.y > 0.0,
		"FATAL: [ArtifactWindowFrame] Invalid window size: %s" % str(p_window_size))

	artifact_id = p_artifact_id.strip_edges()
	title_token = p_title_token.strip_edges()
	allow_pop_out = p_allow_pop_out
	dock_on_os_close = p_dock_on_os_close

	custom_minimum_size = p_window_size
	size = p_window_size

	if btn_pop_out != null:
		btn_pop_out.visible = allow_pop_out
	_refresh_title()

## Mounts the inner artifact Control into this frame
func set_content(content: Control, free_existing: bool = true) -> void:
	assert(content != null, "FATAL: [ArtifactWindowFrame] Cannot mount null content into '%s'." % artifact_id)

	if is_instance_valid(_content_node) and _content_node != content:
		if _content_node.get_parent() != null:
			_content_node.get_parent().remove_child(_content_node)
		if free_existing:
			_content_node.queue_free()

	_content_node = content
	_content_node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_node.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var target_host: MarginContainer = _os_window_content_host if is_popped_out() else _get_docked_content_host()
	assert(target_host != null, "FATAL: [ArtifactWindowFrame] Missing ContentHost in '%s'." % artifact_id)

	if _content_node.get_parent() != null:
		_content_node.get_parent().remove_child(_content_node)
	target_host.add_child(_content_node)

func get_content() -> Control:
	return _content_node

func is_popped_out() -> bool:
	return is_instance_valid(_os_window)

## Brings this artifact to front whether docked on the CanvasLayer or torn off in a native OS Window
func focus_artifact() -> void:
	if is_popped_out():
		_os_window.visible = true
		_os_window.grab_focus()
	else:
		visible = true
		move_to_front()

## Tears the hosted content out into a native Godot 4 OS Window for multi-monitor support
func pop_out() -> void:
	if not allow_pop_out or is_popped_out():
		return
	if not is_instance_valid(_content_node):
		return

	_saved_docked_position = global_position

	var win := Window.new()
	win.name = "OSWindow_%s" % artifact_id
	win.title = _resolve_title_text()
	win.transient = false
	win.unresizable = false
	win.borderless = false
	win.wrap_controls = false

	var target_size: Vector2i = _saved_os_size if (_saved_os_size.x > 0 and _saved_os_size.y > 0) else Vector2i(int(round(size.x)), int(round(size.y)))
	if target_size.x <= 0 or target_size.y <= 0:
		target_size = Vector2i(int(round(custom_minimum_size.x)), int(round(custom_minimum_size.y)))
	win.size = target_size

	if _saved_os_position.x >= 0 and _saved_os_position.y >= 0:
		win.position = _saved_os_position
	else:
		var main_pos: Vector2i = DisplayServer.window_get_position()
		win.position = main_pos + Vector2i(int(round(global_position.x)) + 24, int(round(global_position.y)) + 24)

	var root_panel := PanelContainer.new()
	root_panel.name = "OSRootPanel"
	root_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	win.add_child(root_panel)

	var vbox := VBoxContainer.new()
	vbox.name = "OSLayout"
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_panel.add_child(vbox)

	var dock_bar := HBoxContainer.new()
	dock_bar.name = "DockBar"
	vbox.add_child(dock_bar)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock_bar.add_child(spacer)

	var dock_btn := Button.new()
	dock_btn.name = "BtnDockBack"
	dock_btn.text = tr("UI_BTN_DOCK_BACK")
	dock_btn.pressed.connect(dock_back)
	dock_bar.add_child(dock_btn)

	var os_host := MarginContainer.new()
	os_host.name = "OSContentHost"
	os_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	os_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(os_host)

	if _content_node.get_parent() != null:
		_content_node.get_parent().remove_child(_content_node)
	os_host.add_child(_content_node)

	win.close_requested.connect(_on_os_window_close_requested)
	win.focus_entered.connect(func(): focus_requested.emit(artifact_id))

	_os_window = win
	_os_window_root = root_panel
	_os_window_content_host = os_host

	get_tree().root.add_child(win)
	apply_visual_skin()
	visible = false
	win.show()
	tear_off_state_changed.emit(artifact_id, true)

## Docks the hosted content back onto the in-game workspace CanvasLayer
func dock_back() -> void:
	if not is_popped_out():
		return

	_saved_os_position = _os_window.position
	_saved_os_size = _os_window.size
	_teardown_os_window(true)

	visible = true
	global_position = _saved_docked_position
	_clamp_to_viewport()
	move_to_front()
	tear_off_state_changed.emit(artifact_id, false)

func _on_os_window_close_requested() -> void:
	if dock_on_os_close:
		dock_back()
	else:
		close_requested.emit(artifact_id)

func _teardown_os_window(reparent_content_back: bool) -> void:
	if reparent_content_back and is_instance_valid(_content_node):
		var docked_host: MarginContainer = _get_docked_content_host()
		if docked_host != null:
			if _content_node.get_parent() != null:
				_content_node.get_parent().remove_child(_content_node)
			docked_host.add_child(_content_node)

	if is_instance_valid(_os_window):
		if _os_window.get_parent() != null:
			_os_window.get_parent().remove_child(_os_window)
		_os_window.queue_free()

	_os_window = null
	_os_window_root = null
	_os_window_content_host = null

func apply_visual_skin() -> void:
	var active_theme: Theme = RETRO_THEME.create_godot_theme()
	theme = active_theme

	var cover_sb: StyleBoxFlat = RETRO_THEME.create_cover_style()
	cover_sb.set_corner_radius_all(5)
	cover_sb.set_content_margin_all(6)
	add_theme_stylebox_override("panel", cover_sb)

	if is_instance_valid(_os_window_root):
		_os_window_root.theme = active_theme
		_os_window_root.add_theme_stylebox_override("panel", cover_sb.duplicate())

func _refresh_title() -> void:
	var resolved: String = _resolve_title_text()
	if drag_handle != null:
		drag_handle.text = resolved
	if is_instance_valid(_os_window):
		_os_window.title = resolved

func _resolve_title_text() -> String:
	if title_token.is_empty():
		return artifact_id
	return tr(title_token)

func _get_docked_content_host() -> MarginContainer:
	if content_host != null:
		return content_host
	return get_node_or_null("Layout/ContentHost") as MarginContainer

func _clamp_to_viewport() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var vp_size: Vector2 = vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	var max_x: float = maxf(16.0, vp_size.x - size.x - 16.0)
	var max_y: float = maxf(48.0, vp_size.y - size.y - 16.0)
	global_position = Vector2(
		clampf(global_position.x, 16.0, max_x),
		clampf(global_position.y, 48.0, max_y)
	)

func _on_drag_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.is_pressed():
			focus_requested.emit(artifact_id)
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