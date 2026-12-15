# res://scenes/ui/components/page_spread_paginator.gd
class_name PageSpreadPaginator
extends Node

signal pages_changed(current_spread_index: int, total_pages: int)

const MODE_FIXED_PAGE_SPREAD := "FIXED_PAGE_SPREAD"
const DEFAULT_VERTICAL_GAP := 6.0

var _layout_mode: String = MODE_FIXED_PAGE_SPREAD
var _left_slot: Control = null
var _right_host: VBoxContainer = null
var _prev_btn: Button = null
var _next_btn: Button = null
var _page_label: Label = null

var _active_view: Control = null
var _pages: Array = [] # Array[Array[Control]]
var _current_spread_index: int = 0
var _parked_right_entries: Array[Dictionary] = [] # [{node, original_parent, original_index}]
var _paginator_hidden_nodes: Array = []
var _reflow_queued: bool = false
var _is_mutating_tree: bool = false
var _last_measured_width: float = -1.0

## Binds the paginator to a spread's left/right page containers and optional page-turn controls
func configure(
	left_slot: Control,
	right_host: VBoxContainer,
	layout_mode: String = MODE_FIXED_PAGE_SPREAD,
	prev_btn: Button = null,
	next_btn: Button = null,
	page_label: Label = null
) -> void:
	var clean_mode: String = layout_mode.strip_edges().to_upper()
	match clean_mode:
		MODE_FIXED_PAGE_SPREAD:
			_layout_mode = clean_mode
		_:
			assert(false, "FATAL: [PageSpreadPaginator] Unsupported layout_mode '%s'. Expected '%s'." % [
				clean_mode, MODE_FIXED_PAGE_SPREAD
			])

	assert(left_slot != null, "FATAL: [PageSpreadPaginator] left_slot cannot be null.")
	assert(right_host != null, "FATAL: [PageSpreadPaginator] right_host cannot be null.")

	_disconnect_bound_signals()

	_left_slot = left_slot
	_right_host = right_host
	_prev_btn = prev_btn
	_next_btn = next_btn
	_page_label = page_label

	_left_slot.clip_contents = true
	_right_host.clip_contents = true

	_left_slot.resized.connect(_on_page_resized)
	_left_slot.child_entered_tree.connect(_on_left_slot_child_entered)
	_left_slot.child_exiting_tree.connect(_on_left_slot_child_exiting)

	if _prev_btn != null:
		_prev_btn.text = tr("UI_BTN_PREV_PAGE")
		_prev_btn.pressed.connect(prev_spread)
	if _next_btn != null:
		_next_btn.text = tr("UI_BTN_NEXT_PAGE")
		_next_btn.pressed.connect(next_spread)

	_sync_active_view_from_slot()
	_fit_active_view_to_left_slot()
	schedule_reflow()

func _exit_tree() -> void:
	restore_parked_nodes()
	_disconnect_bound_signals()

func _disconnect_bound_signals() -> void:
	if is_instance_valid(_left_slot):
		if _left_slot.resized.is_connected(_on_page_resized):
			_left_slot.resized.disconnect(_on_page_resized)
		if _left_slot.child_entered_tree.is_connected(_on_left_slot_child_entered):
			_left_slot.child_entered_tree.disconnect(_on_left_slot_child_entered)
		if _left_slot.child_exiting_tree.is_connected(_on_left_slot_child_exiting):
			_left_slot.child_exiting_tree.disconnect(_on_left_slot_child_exiting)
	if is_instance_valid(_prev_btn) and _prev_btn.pressed.is_connected(prev_spread):
		_prev_btn.pressed.disconnect(prev_spread)
	if is_instance_valid(_next_btn) and _next_btn.pressed.is_connected(next_spread):
		_next_btn.pressed.disconnect(next_spread)

## Must be called before a mounted view runs bind_data() or is swapped out so all children sit in their original parents
func prepare_for_rebind() -> void:
	restore_parked_nodes()
	_pages.clear()
	_current_spread_index = 0
	_last_measured_width = -1.0
	_update_navigation_controls()

## Restores all parked right-page nodes to their original parents and unhides any nodes hidden by pagination
func restore_parked_nodes() -> void:
	_is_mutating_tree = true

	for i in range(_parked_right_entries.size() - 1, -1, -1):
		var entry: Dictionary = _parked_right_entries[i]
		var raw_node: Variant = entry.get("node", null)
		var raw_parent: Variant = entry.get("original_parent", null)
		var orig_index: int = int(entry.get("original_index", -1))
		if is_instance_valid(raw_node) and is_instance_valid(raw_parent):
			var node: Control = raw_node as Control
			var orig_parent: Node = raw_parent as Node
			if node != null and orig_parent != null:
				if node.get_parent() != orig_parent:
					if node.get_parent() != null:
						node.get_parent().remove_child(node)
					orig_parent.add_child(node)
				if orig_index >= 0 and orig_index < orig_parent.get_child_count():
					orig_parent.move_child(node, orig_index)
	_parked_right_entries.clear()

	for raw_hidden in _paginator_hidden_nodes:
		if is_instance_valid(raw_hidden):
			var hidden_node: Control = raw_hidden as Control
			if hidden_node != null:
				hidden_node.visible = true
	_paginator_hidden_nodes.clear()

	_is_mutating_tree = false

## Schedules a deferred reflow after Godot finishes layout sizing
func schedule_reflow() -> void:
	if _reflow_queued:
		return
	_reflow_queued = true
	call_deferred("_execute_scheduled_reflow")

func _execute_scheduled_reflow() -> void:
	_reflow_queued = false
	var width_changed: bool = _fit_active_view_to_left_slot()
	reflow()
	# If width just changed on a newly mounted view, queue one follow-up pass after wrapped labels settle
	if width_changed:
		schedule_reflow()

## Anchors the mounted view inside the plain Control left-page viewport so wrapped text measures at page width
func _fit_active_view_to_left_slot() -> bool:
	_sync_active_view_from_slot()
	if not is_instance_valid(_active_view) or not is_instance_valid(_left_slot):
		return false

	_active_view.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_active_view.offset_left = 0.0
	_active_view.offset_right = 0.0
	_active_view.offset_top = 0.0
	_active_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var target_w: float = _left_slot.size.x
	if target_w <= 1.0:
		return false

	var width_changed: bool = absf(_last_measured_width - target_w) > 1.0
	_last_measured_width = target_w
	return width_changed

## Measures the active view and distributes overflow across Left Page, Right Page, and additional facing spreads
func reflow() -> void:
	if _layout_mode != MODE_FIXED_PAGE_SPREAD:
		return
	if not is_instance_valid(_left_slot) or not is_instance_valid(_right_host):
		return

	restore_parked_nodes()
	_fit_active_view_to_left_slot()

	_pages.clear()
	if not is_instance_valid(_active_view):
		_current_spread_index = 0
		_update_navigation_controls()
		return

	var page_budget_h: float = _resolve_page_height_budget()
	var flow_items: Array[Control] = _collect_flow_items(_active_view)

	if flow_items.is_empty():
		_pages.append([])
		_current_spread_index = 0
		_update_navigation_controls()
		return

	# If layout has not yet received a positive viewport height (e.g. headless init), keep everything on Page 1
	if page_budget_h <= 1.0:
		_pages.append(flow_items)
		_current_spread_index = 0
		_apply_current_spread()
		return

	var row_gap: float = _resolve_vertical_gap()
	var current_page: Array[Control] = []
	var used_h: float = 0.0

	for item in flow_items:
		var item_h: float = _measure_control_height(item)
		var gap: float = row_gap if not current_page.is_empty() else 0.0
		if not current_page.is_empty() and (used_h + gap + item_h) > page_budget_h:
			_pages.append(current_page)
			current_page = [item]
			used_h = item_h
		else:
			current_page.append(item)
			used_h += gap + item_h

	if not current_page.is_empty():
		_pages.append(current_page)

	var max_spread_idx: int = maxi(0, int((_pages.size() - 1) / 2))
	_current_spread_index = clampi(_current_spread_index, 0, max_spread_idx)
	_apply_current_spread()

func next_spread() -> void:
	var max_spread_idx: int = maxi(0, int((_pages.size() - 1) / 2))
	if _current_spread_index < max_spread_idx:
		_current_spread_index += 1
		_apply_current_spread()

func prev_spread() -> void:
	if _current_spread_index > 0:
		_current_spread_index -= 1
		_apply_current_spread()

func get_total_pages() -> int:
	return maxi(1, _pages.size())

func get_current_spread_index() -> int:
	return _current_spread_index

func _apply_current_spread() -> void:
	restore_parked_nodes()
	if _pages.is_empty():
		_update_navigation_controls()
		return

	var left_page_idx: int = _current_spread_index * 2
	var right_page_idx: int = left_page_idx + 1

	var left_items: Array = _pages[left_page_idx] if left_page_idx < _pages.size() else []
	var right_items: Array = _pages[right_page_idx] if right_page_idx < _pages.size() else []

	_is_mutating_tree = true

	# Hide items belonging to any page other than the active left/right facing pair
	for p_idx in range(_pages.size()):
		if p_idx == left_page_idx or p_idx == right_page_idx:
			continue
		for ctrl in _pages[p_idx]:
			if is_instance_valid(ctrl) and ctrl.visible:
				ctrl.visible = false
				_paginator_hidden_nodes.append(ctrl)

	# Ensure active left-page items are visible in place
	for ctrl in left_items:
		if is_instance_valid(ctrl):
			ctrl.visible = true

	# Park active right-page items into the facing right-page host
	for ctrl in right_items:
		if not is_instance_valid(ctrl):
			continue
		var orig_parent: Node = ctrl.get_parent()
		if orig_parent == null or orig_parent == _right_host:
			continue
		var orig_idx: int = ctrl.get_index()
		_parked_right_entries.append({
			"node": ctrl,
			"original_parent": orig_parent,
			"original_index": orig_idx
		})
		orig_parent.remove_child(ctrl)
		_right_host.add_child(ctrl)
		ctrl.visible = true

	# Collapse empty intermediate VBoxContainers on the left page so later spreads start cleanly at the top
	if is_instance_valid(_active_view):
		_hide_empty_vbox_wrappers(_active_view)

	_is_mutating_tree = false
	_update_navigation_controls()

func _hide_empty_vbox_wrappers(parent_node: Control) -> void:
	for child in parent_node.get_children():
		if not (child is VBoxContainer):
			continue
		var vbox := child as VBoxContainer
		if not vbox.visible:
			continue
		_hide_empty_vbox_wrappers(vbox)
		var has_visible_child: bool = false
		for sub in vbox.get_children():
			if sub is Control and (sub as Control).visible:
				has_visible_child = true
				break
		if not has_visible_child:
			vbox.visible = false
			_paginator_hidden_nodes.append(vbox)

func _collect_flow_items(root_container: Control) -> Array[Control]:
	var items: Array[Control] = []
	for child in root_container.get_children():
		if not (child is Control):
			continue
		var ctrl := child as Control
		if not ctrl.visible:
			continue
		# Flatten nested VBoxContainer list/section wrappers into individual flow blocks
		if ctrl is VBoxContainer:
			var sub_items: Array[Control] = _collect_flow_items(ctrl)
			items.append_array(sub_items)
			continue
		items.append(ctrl)
	return items

func _measure_control_height(ctrl: Control) -> float:
	if not is_instance_valid(ctrl):
		return 0.0
	var min_h: float = ctrl.get_combined_minimum_size().y
	if min_h > 0.0:
		return min_h
	return maxf(0.0, ctrl.size.y)

func _resolve_vertical_gap() -> float:
	if is_instance_valid(_active_view) and _active_view is VBoxContainer:
		var sep: int = _active_view.get_theme_constant("separation")
		if sep > 0:
			return float(sep)
	return DEFAULT_VERTICAL_GAP

func _resolve_page_height_budget() -> float:
	if not is_instance_valid(_left_slot):
		return 0.0
	if _left_slot.size.y > 1.0:
		return maxf(1.0, _left_slot.size.y - 4.0)
	if _left_slot.custom_minimum_size.y > 1.0:
		return maxf(1.0, _left_slot.custom_minimum_size.y - 4.0)
	return 0.0

func _update_navigation_controls() -> void:
	var total_pages: int = get_total_pages()
	var max_spread_idx: int = maxi(0, int((total_pages - 1) / 2))
	var left_num: int = (_current_spread_index * 2) + 1
	var right_num: int = mini(left_num + 1, total_pages)

	if is_instance_valid(_prev_btn):
		_prev_btn.disabled = (_current_spread_index <= 0)
		_prev_btn.visible = (total_pages > 2)
	if is_instance_valid(_next_btn):
		_next_btn.disabled = (_current_spread_index >= max_spread_idx)
		_next_btn.visible = (total_pages > 2)
	if is_instance_valid(_page_label):
		if total_pages <= 1:
			_page_label.text = "%s %d / %d" % [tr("UI_LBL_PAGE_COUNTER"), left_num, total_pages]
		else:
			_page_label.text = "%s %d-%d / %d" % [tr("UI_LBL_PAGE_COUNTER"), left_num, right_num, total_pages]

	pages_changed.emit(_current_spread_index, total_pages)

func _sync_active_view_from_slot() -> void:
	_active_view = null
	if not is_instance_valid(_left_slot):
		return
	for child in _left_slot.get_children():
		if child is Control:
			_active_view = child as Control
			break

func _on_page_resized() -> void:
	if not _is_mutating_tree:
		schedule_reflow()

func _on_left_slot_child_entered(_node: Node) -> void:
	if _is_mutating_tree:
		return
	_current_spread_index = 0
	_last_measured_width = -1.0
	_fit_active_view_to_left_slot()
	schedule_reflow()

func _on_left_slot_child_exiting(node: Node) -> void:
	if _is_mutating_tree:
		return
	if node == _active_view:
		prepare_for_rebind()