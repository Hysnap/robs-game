# res://scenes/ui/shell_host/workspace_mount_manager.gd
class_name WorkspaceMountManager
extends Node

signal artifact_opened(artifact_id: String, frame: ArtifactWindowFrame)
signal artifact_focused(artifact_id: String)
signal artifact_hidden(artifact_id: String)
signal artifact_closed(artifact_id: String)
signal artifact_tear_off_changed(artifact_id: String, is_popped_out: bool)

const ArtifactWindowFrameScene = preload("res://scenes/ui/components/artifact_window_frame.tscn")

const DEFAULT_WINDOW_SIZE := Vector2(420.0, 500.0)
const STAGGER_BASE_POS := Vector2(80.0, 80.0)
const STAGGER_OFFSET := Vector2(28.0, 28.0)

var _mount_layer: Node = null
var _frames: Dictionary = {} # artifact_id (String) -> ArtifactWindowFrame
var _persistent_flags: Dictionary = {} # artifact_id (String) -> bool
var _saved_positions: Dictionary = {} # artifact_id (String) -> Vector2
var _open_order_counter: int = 0

## Binds the manager to the CanvasLayer or Control that hosts docked artifact frames
func configure(mount_layer: Node) -> void:
	assert(mount_layer != null, "FATAL: [WorkspaceMountManager] mount_layer cannot be null.")
	_mount_layer = mount_layer

func _exit_tree() -> void:
	cleanup()

func has_artifact(artifact_id: String) -> bool:
	var key: String = _normalize_id(artifact_id)
	if not _frames.has(key):
		return false
	var raw_frame: Variant = _frames[key]
	if not is_instance_valid(raw_frame):
		_frames.erase(key)
		return false
	return true

func get_frame(artifact_id: String) -> ArtifactWindowFrame:
	var key: String = _normalize_id(artifact_id)
	if not has_artifact(key):
		return null
	return _frames[key] as ArtifactWindowFrame

func get_content(artifact_id: String) -> Control:
	var frame: ArtifactWindowFrame = get_frame(artifact_id)
	if frame == null:
		return null
	return frame.get_content()

func get_open_artifact_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in _frames.keys():
		if has_artifact(str(key)):
			ids.append(str(key))
	return ids

## Enforces single-instance uniqueness per artifact_id: focuses if already open, otherwise mounts via content_factory
func open_or_focus(
	artifact_id: String,
	content_factory: Callable,
	config: Dictionary = {}
) -> ArtifactWindowFrame:
	assert(_mount_layer != null, "FATAL: [WorkspaceMountManager] Must call configure(mount_layer) before opening artifacts.")
	var key: String = _normalize_id(artifact_id)

	if has_artifact(key):
		var existing: ArtifactWindowFrame = _frames[key] as ArtifactWindowFrame
		existing.focus_artifact()
		artifact_focused.emit(key)
		return existing

	assert(content_factory.is_valid(), "FATAL: [WorkspaceMountManager] Invalid content_factory for '%s'." % key)
	var content_node: Control = content_factory.call() as Control
	assert(content_node != null, "FATAL: [WorkspaceMountManager] content_factory returned null or non-Control for '%s'." % key)

	return _mount_new_frame(key, content_node, config)

## Mounts an already-instantiated Control, focusing existing or replacing it if replace_existing is true
func mount_existing_content(
	artifact_id: String,
	content_node: Control,
	config: Dictionary = {},
	replace_existing: bool = false
) -> ArtifactWindowFrame:
	assert(_mount_layer != null, "FATAL: [WorkspaceMountManager] Must call configure(mount_layer) before mounting artifacts.")
	assert(content_node != null, "FATAL: [WorkspaceMountManager] Cannot mount null Control for '%s'." % artifact_id)
	var key: String = _normalize_id(artifact_id)

	if has_artifact(key):
		if replace_existing:
			var new_size: Vector2 = _resolve_config_size(config)
			return replace_content(key, content_node, new_size, true)
		var existing: ArtifactWindowFrame = _frames[key] as ArtifactWindowFrame
		existing.focus_artifact()
		artifact_focused.emit(key)
		return existing

	return _mount_new_frame(key, content_node, config)

## Swaps the inner Control of an open artifact (e.g. during SWITCH_SHELL) while preserving its window state and position
func replace_content(
	artifact_id: String,
	new_content: Control,
	new_window_size: Vector2 = Vector2.ZERO,
	free_existing: bool = true
) -> ArtifactWindowFrame:
	assert(new_content != null, "FATAL: [WorkspaceMountManager] Cannot replace content with null for '%s'." % artifact_id)
	var key: String = _normalize_id(artifact_id)
	var frame: ArtifactWindowFrame = get_frame(key)
	assert(frame != null, "FATAL: [WorkspaceMountManager] Cannot replace content on unmounted artifact '%s'." % key)

	var was_visible: bool = frame.visible or frame.is_popped_out()
	if new_window_size.x > 0.0 and new_window_size.y > 0.0:
		frame.custom_minimum_size = new_window_size
		frame.size = new_window_size

	frame.set_content(new_content, free_existing)
	if was_visible:
		frame.focus_artifact()
	return frame

func focus_artifact(artifact_id: String) -> void:
	var key: String = _normalize_id(artifact_id)
	var frame: ArtifactWindowFrame = get_frame(key)
	if frame == null:
		return
	frame.focus_artifact()
	artifact_focused.emit(key)

func is_artifact_visible(artifact_id: String) -> bool:
	var frame: ArtifactWindowFrame = get_frame(artifact_id)
	if frame == null:
		return false
	return frame.visible or frame.is_popped_out()

## Docks back (if torn off) and hides a mounted artifact without freeing its content
func hide_artifact(artifact_id: String) -> void:
	var key: String = _normalize_id(artifact_id)
	var frame: ArtifactWindowFrame = get_frame(key)
	if frame == null:
		return
	if frame.is_popped_out():
		frame.dock_back()
	_saved_positions[key] = frame.global_position
	frame.visible = false
	artifact_hidden.emit(key)

func toggle_artifact_visibility(artifact_id: String) -> bool:
	var key: String = _normalize_id(artifact_id)
	if not has_artifact(key):
		return false
	if is_artifact_visible(key):
		hide_artifact(key)
		return false
	focus_artifact(key)
	return true
func pop_out_artifact(artifact_id: String) -> void:
	var frame: ArtifactWindowFrame = get_frame(artifact_id)
	if frame != null:
		frame.pop_out()

func dock_back_artifact(artifact_id: String) -> void:
	var frame: ArtifactWindowFrame = get_frame(artifact_id)
	if frame != null:
		frame.dock_back()

## Closes, disconnects, and frees a mounted artifact (and any torn-off OS Window it owns)
func close_artifact(artifact_id: String, free_frame: bool = true) -> void:
	var key: String = _normalize_id(artifact_id)
	if not _frames.has(key):
		return

	var raw_frame: Variant = _frames[key]
	_frames.erase(key)
	_persistent_flags.erase(key)

	if is_instance_valid(raw_frame):
		var frame: ArtifactWindowFrame = raw_frame as ArtifactWindowFrame
		if frame != null:
			if not frame.is_popped_out():
				_saved_positions[key] = frame.global_position
			_disconnect_frame_signals(frame)
			if frame.get_parent() != null:
				frame.get_parent().remove_child(frame)
			if free_frame:
				frame.queue_free()

	artifact_closed.emit(key)

## Closes all open artifacts not marked persistent (useful when clearing transient inspection windows)
func close_all_non_persistent() -> void:
	var keys: Array = _frames.keys().duplicate()
	for raw_key in keys:
		var key: String = str(raw_key)
		if not bool(_persistent_flags.get(key, false)):
			close_artifact(key, true)

## Deterministic full teardown of all mounted artifacts and torn-off OS Windows
func cleanup() -> void:
	var keys: Array = _frames.keys().duplicate()
	for raw_key in keys:
		close_artifact(str(raw_key), true)
	_frames.clear()
	_persistent_flags.clear()

func get_saved_positions() -> Dictionary:
	var snapshot: Dictionary = _saved_positions.duplicate(true)
	for key in _frames.keys():
		var frame: ArtifactWindowFrame = get_frame(str(key))
		if frame != null and not frame.is_popped_out():
			snapshot[str(key)] = frame.global_position
	return snapshot

func restore_saved_positions(snapshot: Dictionary) -> void:
	for k in snapshot.keys():
		if snapshot[k] is Vector2:
			_saved_positions[_normalize_id(str(k))] = snapshot[k]

func _mount_new_frame(
	key: String,
	content_node: Control,
	config: Dictionary
) -> ArtifactWindowFrame:
	var frame: ArtifactWindowFrame = ArtifactWindowFrameScene.instantiate() as ArtifactWindowFrame
	assert(frame != null, "FATAL: [WorkspaceMountManager] Failed to instantiate ArtifactWindowFrameScene.")

	var title_token: String = str(config.get("title_token", ""))
	var win_size: Vector2 = _resolve_config_size(config)
	var allow_pop_out: bool = bool(config.get("allow_pop_out", true))
	var dock_on_os_close: bool = bool(config.get("dock_on_os_close", true))
	var persistent: bool = bool(config.get("persistent", false))
	var start_hidden: bool = bool(config.get("start_hidden", false))

	frame.name = "ArtifactFrame_%s" % key
	frame.configure(key, title_token, win_size, allow_pop_out, dock_on_os_close)

	_mount_layer.add_child(frame)
	frame.set_content(content_node, true)

	if _saved_positions.has(key):
		frame.global_position = _saved_positions[key]
	elif config.has("initial_position") and config["initial_position"] is Vector2:
		frame.global_position = config["initial_position"]
	else:
		var step: int = _open_order_counter % 6
		_open_order_counter += 1
		frame.global_position = STAGGER_BASE_POS + (STAGGER_OFFSET * float(step))

	frame.focus_requested.connect(_on_frame_focus_requested)
	frame.close_requested.connect(_on_frame_close_requested)
	frame.tear_off_state_changed.connect(_on_frame_tear_off_changed)

	_frames[key] = frame
	_persistent_flags[key] = persistent

	if start_hidden:
		frame.visible = false
	else:
		frame.focus_artifact()
	artifact_opened.emit(key, frame)
	return frame

func _disconnect_frame_signals(frame: ArtifactWindowFrame) -> void:
	if frame.focus_requested.is_connected(_on_frame_focus_requested):
		frame.focus_requested.disconnect(_on_frame_focus_requested)
	if frame.close_requested.is_connected(_on_frame_close_requested):
		frame.close_requested.disconnect(_on_frame_close_requested)
	if frame.tear_off_state_changed.is_connected(_on_frame_tear_off_changed):
		frame.tear_off_state_changed.disconnect(_on_frame_tear_off_changed)

func _on_frame_focus_requested(artifact_id: String) -> void:
	var frame: ArtifactWindowFrame = get_frame(artifact_id)
	if frame != null and not frame.is_popped_out():
		frame.move_to_front()
	artifact_focused.emit(artifact_id)

func _on_frame_close_requested(artifact_id: String) -> void:
	var key: String = _normalize_id(artifact_id)
	if bool(_persistent_flags.get(key, false)):
		hide_artifact(key)
		return
	close_artifact(key, true)

func _on_frame_tear_off_changed(artifact_id: String, is_popped_out: bool) -> void:
	artifact_tear_off_changed.emit(artifact_id, is_popped_out)

func _resolve_config_size(config: Dictionary) -> Vector2:
	var raw_size = config.get("window_size", null)
	if raw_size is Vector2 and raw_size.x > 0.0 and raw_size.y > 0.0:
		return raw_size
	if raw_size is Array and raw_size.size() >= 2:
		var w: float = float(raw_size[0])
		var h: float = float(raw_size[1])
		if w > 0.0 and h > 0.0:
			return Vector2(w, h)
	return DEFAULT_WINDOW_SIZE

func _normalize_id(artifact_id: String) -> String:
	var clean: String = artifact_id.strip_edges().to_upper()
	assert(not clean.is_empty(), "FATAL: [WorkspaceMountManager] artifact_id cannot be empty.")
	return clean