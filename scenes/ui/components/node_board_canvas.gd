# res://scenes/ui/components/node_board_canvas.gd
class_name NodeBoardCanvas
extends Control

signal node_selected(node_id: String, meta: Dictionary)
signal node_activated(node_id: String, meta: Dictionary)
signal node_moved(node_id: String, new_position: Vector2)

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")
const StationeryRegistryScript = preload("res://scenes/ui/feedback/stationery_registry.gd")

const BOARD_LAYOUT_RULES_PATH := "res://data_modules/core/ui_schemas/stationary/board_layout_rules.json"

const MODE_HIERARCHY_TOP_DOWN := "HIERARCHY_TOP_DOWN"
const MODE_FLOW_LEFT_RIGHT := "FLOW_LEFT_RIGHT"
const MODE_MANUAL := "MANUAL"

@onready var lbl_board_title: Label = get_node_or_null("Layout/Toolbar/LblBoardTitle")
@onready var btn_zoom_out: Button = get_node_or_null("Layout/Toolbar/BtnZoomOut")
@onready var btn_zoom_reset: Button = get_node_or_null("Layout/Toolbar/BtnZoomReset")
@onready var btn_zoom_in: Button = get_node_or_null("Layout/Toolbar/BtnZoomIn")
@onready var btn_fit_view: Button = get_node_or_null("Layout/Toolbar/BtnFitView")
@onready var canvas_frame: PanelContainer = get_node_or_null("Layout/CanvasFrame")
@onready var canvas_viewport: Control = get_node_or_null("Layout/CanvasFrame/CanvasViewport")
@onready var graph_world: Control = get_node_or_null("Layout/CanvasFrame/CanvasViewport/GraphWorld")
@onready var edge_layer: Control = get_node_or_null("Layout/CanvasFrame/CanvasViewport/GraphWorld/EdgeLayer")
@onready var node_layer: Control = get_node_or_null("Layout/CanvasFrame/CanvasViewport/GraphWorld/NodeLayer")
@onready var lbl_empty_state: Label = get_node_or_null("Layout/CanvasFrame/CanvasViewport/LblEmptyState")

var _rules: Dictionary = {}
var _layout_mode: String = MODE_HIERARCHY_TOP_DOWN
var _editable: bool = false
var _allow_drag: bool = true
var _nodes_by_id: Dictionary = {} # node_id -> Dictionary
var _cards_by_id: Dictionary = {} # node_id -> PanelContainer
var _card_sizes_by_id: Dictionary = {} # node_id -> Vector2
var _stationery_by_id: Dictionary = {} # node_id -> Dictionary
var _edges: Array[Dictionary] = []
var _selected_node_id: String = ""

var _zoom: float = 1.0
var _pan_offset: Vector2 = Vector2.ZERO
var _is_panning: bool = false
var _dragging_node_id: String = ""
var _board_title_text: String = ""

func _ready() -> void:
	_load_board_layout_rules()
	RETRO_THEME.register_theme_listener(apply_visual_skin)

	var zoom_step: float = float(_rules["zoom_step"])
	if btn_zoom_out != null:
		btn_zoom_out.text = tr("UI_BTN_ZOOM_OUT")
		btn_zoom_out.pressed.connect(func(): set_zoom(_zoom - zoom_step))
	if btn_zoom_reset != null:
		btn_zoom_reset.text = tr("UI_BTN_ZOOM_RESET")
		btn_zoom_reset.pressed.connect(reset_view)
	if btn_zoom_in != null:
		btn_zoom_in.text = tr("UI_BTN_ZOOM_IN")
		btn_zoom_in.pressed.connect(func(): set_zoom(_zoom + zoom_step))
	if btn_fit_view != null:
		btn_fit_view.text = tr("UI_BTN_FIT_VIEW")
		btn_fit_view.pressed.connect(fit_to_content)

	if canvas_viewport != null:
		canvas_viewport.clip_contents = true
		canvas_viewport.mouse_filter = Control.MOUSE_FILTER_STOP
		canvas_viewport.gui_input.connect(_on_viewport_gui_input)
		canvas_viewport.resized.connect(func():
			if not _cards_by_id.is_empty():
				call_deferred("fit_to_content")
		)

	if edge_layer != null:
		edge_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		edge_layer.draw.connect(_on_edge_layer_draw)

	if lbl_empty_state != null:
		lbl_empty_state.text = tr("UI_GRAPH_EMPTY")

	apply_visual_skin()

func _exit_tree() -> void:
	RETRO_THEME.unregister_theme_listener(apply_visual_skin)

func _load_board_layout_rules() -> void:
	assert(FileAccess.file_exists(BOARD_LAYOUT_RULES_PATH),
		"FATAL: [NodeBoardCanvas] Missing board layout rules at: %s" % BOARD_LAYOUT_RULES_PATH)
	var f := FileAccess.open(BOARD_LAYOUT_RULES_PATH, FileAccess.READ)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	assert(parsed is Dictionary, "FATAL: [NodeBoardCanvas] Malformed JSON in %s" % BOARD_LAYOUT_RULES_PATH)

	for req_key in [
		"default_card_definition_path",
		"min_horizontal_gutter_px",
		"min_vertical_gutter_px",
		"edge_label_pill_padding",
		"min_zoom",
		"max_zoom",
		"zoom_step",
		"fit_padding_px",
		"allow_card_drag"
	]:
		assert(parsed.has(req_key), "FATAL: [NodeBoardCanvas] board_layout_rules.json missing '%s'." % req_key)

	_rules = parsed
	_allow_drag = bool(_rules["allow_card_drag"])

## Explicit full reset + snapshot binding for any graph domain (Family Bible, Org Tree, Mind-Map, Workbench)
func bind_graph(snapshot: Dictionary) -> void:
	assert(snapshot is Dictionary, "FATAL: [NodeBoardCanvas] bind_graph requires a Dictionary snapshot.")
	if _rules.is_empty():
		_load_board_layout_rules()

	var mode_raw: String = str(snapshot.get("layout_mode", MODE_HIERARCHY_TOP_DOWN)).strip_edges().to_upper()
	match mode_raw:
		MODE_HIERARCHY_TOP_DOWN, MODE_FLOW_LEFT_RIGHT, MODE_MANUAL:
			_layout_mode = mode_raw
		_:
			assert(false, "FATAL: [NodeBoardCanvas] Unsupported layout_mode '%s'." % mode_raw)

	_editable = bool(snapshot.get("editable", false))
	_allow_drag = bool(snapshot.get("allow_drag", _rules["allow_card_drag"])) or _editable
	_board_title_text = str(snapshot.get("title", "")).strip_edges()
	if lbl_board_title != null:
		lbl_board_title.text = _board_title_text

	clear_board()

	var raw_nodes: Array = snapshot.get("nodes", [])
	var raw_edges: Array = snapshot.get("edges", [])

	for raw_n in raw_nodes:
		if not (raw_n is Dictionary):
			continue
		var n: Dictionary = (raw_n as Dictionary).duplicate(true)
		var n_id: String = str(n.get("id", "")).strip_edges()
		assert(not n_id.is_empty(), "FATAL: [NodeBoardCanvas] Graph node missing required 'id'.")
		_nodes_by_id[n_id] = n

	for raw_e in raw_edges:
		if not (raw_e is Dictionary):
			continue
		var e: Dictionary = (raw_e as Dictionary).duplicate(true)
		var from_id: String = str(e.get("from_id", "")).strip_edges()
		var to_id: String = str(e.get("to_id", "")).strip_edges()
		if _nodes_by_id.has(from_id) and _nodes_by_id.has(to_id):
			_edges.append(e)

	if lbl_empty_state != null:
		lbl_empty_state.visible = _nodes_by_id.is_empty()

	if _nodes_by_id.is_empty():
		if is_instance_valid(edge_layer):
			edge_layer.queue_redraw()
		return

	_spawn_node_cards()
	_apply_node_layout()
	_style_all_cards()
	if is_instance_valid(edge_layer):
		edge_layer.queue_redraw()
	call_deferred("fit_to_content")

func clear_board() -> void:
	_selected_node_id = ""
	_dragging_node_id = ""
	_nodes_by_id.clear()
	_card_sizes_by_id.clear()
	_stationery_by_id.clear()
	_edges.clear()

	if is_instance_valid(node_layer):
		for child in node_layer.get_children():
			node_layer.remove_child(child)
			child.queue_free()
	_cards_by_id.clear()

	if is_instance_valid(edge_layer):
		edge_layer.queue_redraw()

func set_zoom(target_zoom: float, pivot_viewport_pos: Vector2 = Vector2(-1.0, -1.0)) -> void:
	var min_z: float = float(_rules["min_zoom"])
	var max_z: float = float(_rules["max_zoom"])
	var new_zoom: float = clampf(target_zoom, min_z, max_z)
	if is_equal_approx(new_zoom, _zoom):
		return

	if is_instance_valid(canvas_viewport):
		var pivot: Vector2 = pivot_viewport_pos
		if pivot.x < 0.0 or pivot.y < 0.0:
			pivot = canvas_viewport.size * 0.5
		var world_before: Vector2 = (pivot - _pan_offset) / _zoom
		_zoom = new_zoom
		_pan_offset = pivot - (world_before * _zoom)
	else:
		_zoom = new_zoom

	_apply_world_transform()

func reset_view() -> void:
	if not is_inside_tree():
		return
	_zoom = 1.0
	_pan_offset = Vector2.ZERO
	_apply_world_transform()
	fit_to_content()

func fit_to_content() -> void:
	if _cards_by_id.is_empty() or not is_instance_valid(canvas_viewport):
		return

	var vp_size: Vector2 = canvas_viewport.size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return

	var min_pt := Vector2(INF, INF)
	var max_pt := Vector2(-INF, -INF)

	for n_id in _cards_by_id.keys():
		var card_val: Variant = _cards_by_id[n_id]
		if not is_instance_valid(card_val):
			continue
		var card := card_val as Control
		var c_pos: Vector2 = card.position
		var c_size: Vector2 = _get_resolved_card_size(str(n_id))
		min_pt.x = minf(min_pt.x, c_pos.x)
		min_pt.y = minf(min_pt.y, c_pos.y)
		max_pt.x = maxf(max_pt.x, c_pos.x + c_size.x)
		max_pt.y = maxf(max_pt.y, c_pos.y + c_size.y)

	if min_pt.x == INF:
		return

	var fit_pad: float = float(_rules["fit_padding_px"])
	var min_z: float = float(_rules["min_zoom"])
	var content_size: Vector2 = max_pt - min_pt
	var avail_w: float = maxf(1.0, vp_size.x - (fit_pad * 2.0))
	var avail_h: float = maxf(1.0, vp_size.y - (fit_pad * 2.0))

	var scale_x: float = avail_w / maxf(1.0, content_size.x)
	var scale_y: float = avail_h / maxf(1.0, content_size.y)
	_zoom = clampf(minf(scale_x, scale_y), min_z, 1.0)

	var content_center: Vector2 = (min_pt + max_pt) * 0.5
	_pan_offset = (vp_size * 0.5) - (content_center * _zoom)
	_apply_world_transform()

func apply_visual_skin() -> void:
	theme = RETRO_THEME.create_godot_theme()
	if is_instance_valid(canvas_frame):
		var page_sb: StyleBoxFlat = RETRO_THEME.create_page_style()
		page_sb.set_content_margin_all(4)
		canvas_frame.add_theme_stylebox_override("panel", page_sb)
	_style_all_cards()
	if is_instance_valid(edge_layer):
		edge_layer.queue_redraw()

func _resolve_node_stationery(data: Dictionary) -> Dictionary:
	var def_path: String = str(data.get("stationery_definition_path", _rules["default_card_definition_path"])).strip_edges()
	return StationeryRegistryScript.load_definition_from_path(def_path)

func _resolve_dimensions_from_stationery(stat_def: Dictionary, override_size: Variant) -> Vector2:
	if override_size is Vector2 and override_size.x > 0.0 and override_size.y > 0.0:
		return override_size
	var dims: Array = stat_def.get("dimensions", [])
	assert(dims.size() >= 2, "FATAL: [NodeBoardCanvas] Stationery definition '%s' missing 'dimensions'." % str(stat_def.get("_meta", {}).get("id", "")))
	return Vector2(float(dims[0]), float(dims[1]))

func _get_resolved_card_size(node_id: String) -> Vector2:
	if _card_sizes_by_id.has(node_id):
		return _card_sizes_by_id[node_id]
	var card: Control = _cards_by_id.get(node_id, null) as Control
	if is_instance_valid(card):
		return card.size if (card.size.x > 0.0 and card.size.y > 0.0) else card.custom_minimum_size
	return Vector2.ZERO

func _spawn_node_cards() -> void:
	assert(is_instance_valid(node_layer), "FATAL: [NodeBoardCanvas] NodeLayer missing from scene hierarchy.")

	for n_id in _nodes_by_id.keys():
		var key: String = str(n_id)
		var data: Dictionary = _nodes_by_id[key]
		var stat_def: Dictionary = _resolve_node_stationery(data)
		_stationery_by_id[key] = stat_def

		var card_size: Vector2 = _resolve_dimensions_from_stationery(stat_def, data.get("size", null))
		_card_sizes_by_id[key] = card_size

		var ink_color: Color = _resolve_stationery_ink(stat_def, data)

		var card := PanelContainer.new()
		card.name = "GraphNode_%s" % key.replace(":", "_")
		card.custom_minimum_size = card_size
		card.size = card_size
		card.clip_contents = true
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.gui_input.connect(_on_card_gui_input.bind(key))

		var vbox := VBoxContainer.new()
		vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		vbox.add_theme_constant_override("separation", 2)
		vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(vbox)

		var badge_tok: String = str(data.get("badge_token", "")).strip_edges()
		if not badge_tok.is_empty():
			var lbl_badge := Label.new()
			lbl_badge.text = tr(badge_tok)
			lbl_badge.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lbl_badge.add_theme_font_size_override("font_size", 9)
			lbl_badge.add_theme_color_override("font_color", ink_color)
			lbl_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vbox.add_child(lbl_badge)

		var lbl_title := Label.new()
		var raw_title: String = str(data.get("title", key))
		lbl_title.text = tr(raw_title) if raw_title.begins_with("UI_") else raw_title
		lbl_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl_title.add_theme_font_size_override("font_size", 11)
		lbl_title.add_theme_color_override("font_color", ink_color)
		lbl_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(lbl_title)

		var raw_sub: String = str(data.get("subtitle", "")).strip_edges()
		if not raw_sub.is_empty():
			var lbl_sub := Label.new()
			lbl_sub.text = tr(raw_sub) if raw_sub.begins_with("UI_") else raw_sub
			lbl_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lbl_sub.add_theme_font_size_override("font_size", 9)
			lbl_sub.add_theme_color_override("font_color", ink_color)
			lbl_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vbox.add_child(lbl_sub)

		node_layer.add_child(card)
		_cards_by_id[key] = card

func _apply_node_layout() -> void:
	var h_gutter: float = float(_rules["min_horizontal_gutter_px"])
	var v_gutter: float = float(_rules["min_vertical_gutter_px"])

	match _layout_mode:
		MODE_MANUAL:
			var fallback_idx: int = 0
			for n_id in _nodes_by_id.keys():
				var key: String = str(n_id)
				var data: Dictionary = _nodes_by_id[key]
				var card: Control = _cards_by_id[key] as Control
				var c_size: Vector2 = _get_resolved_card_size(key)
				var raw_pos = data.get("position", null)
				if raw_pos is Vector2:
					card.position = raw_pos
				else:
					var col: int = fallback_idx % 3
					var row: int = int(fallback_idx / 3)
					card.position = Vector2(
						col * (c_size.x + h_gutter),
						row * (c_size.y + v_gutter)
					)
					fallback_idx += 1
		MODE_HIERARCHY_TOP_DOWN:
			_layout_tiered_nodes(true, h_gutter, v_gutter)
		MODE_FLOW_LEFT_RIGHT:
			_layout_tiered_nodes(false, h_gutter, v_gutter)

func _layout_tiered_nodes(top_down: bool, h_gutter: float, v_gutter: float) -> void:
	var tiers: Dictionary = {} # int -> Array[String]
	for n_id in _nodes_by_id.keys():
		var data: Dictionary = _nodes_by_id[n_id]
		var tier_val: int = int(data.get("tier", 0))
		if not tiers.has(tier_val):
			tiers[tier_val] = []
		(tiers[tier_val] as Array).append(str(n_id))

	var sorted_tiers: Array = tiers.keys()
	sorted_tiers.sort()

	var cursor_primary: float = 0.0
	for tier_key in sorted_tiers:
		var node_ids: Array = tiers[tier_key]
		node_ids.sort_custom(func(a: String, b: String) -> bool:
			var oa: int = int(_nodes_by_id[a].get("order", 0))
			var ob: int = int(_nodes_by_id[b].get("order", 0))
			if oa != ob:
				return oa < ob
			return a < b
		)

		var count: int = node_ids.size()
		if top_down:
			var total_w: float = 0.0
			var max_h: float = 0.0
			for i in range(count):
				var sz: Vector2 = _get_resolved_card_size(node_ids[i])
				total_w += sz.x
				if i < count - 1:
					total_w += h_gutter
				max_h = maxf(max_h, sz.y)

			var cursor_x: float = - total_w * 0.5
			for i in range(count):
				var id_str: String = node_ids[i]
				var card: Control = _cards_by_id[id_str] as Control
				var sz: Vector2 = _get_resolved_card_size(id_str)
				card.position = Vector2(cursor_x, cursor_primary + (max_h - sz.y) * 0.5)
				cursor_x += sz.x + h_gutter

			cursor_primary += max_h + v_gutter
		else:
			var total_h: float = 0.0
			var max_w: float = 0.0
			for i in range(count):
				var sz: Vector2 = _get_resolved_card_size(node_ids[i])
				total_h += sz.y
				if i < count - 1:
					total_h += v_gutter
				max_w = maxf(max_w, sz.x)

			var cursor_y: float = - total_h * 0.5
			for i in range(count):
				var id_str: String = node_ids[i]
				var card: Control = _cards_by_id[id_str] as Control
				var sz: Vector2 = _get_resolved_card_size(id_str)
				card.position = Vector2(cursor_primary + (max_w - sz.x) * 0.5, cursor_y)
				cursor_y += sz.y + v_gutter

			cursor_primary += max_w + h_gutter

func _resolve_stationery_palette(stat_def: Dictionary, data: Dictionary) -> Dictionary:
	var palettes: Dictionary = stat_def.get("palettes", {})
	var requested_pal: String = str(data.get("stationery_palette", "DEFAULT")).to_upper()
	if palettes.has(requested_pal) and palettes[requested_pal] is Dictionary:
		return palettes[requested_pal]
	if palettes.has("DEFAULT") and palettes["DEFAULT"] is Dictionary:
		return palettes["DEFAULT"]
	if not palettes.is_empty():
		var first_key = palettes.keys()[0]
		if palettes[first_key] is Dictionary:
			return palettes[first_key]
	return {}

func _resolve_stationery_ink(stat_def: Dictionary, data: Dictionary) -> Color:
	var pal: Dictionary = _resolve_stationery_palette(stat_def, data)
	if pal.has("ink"):
		return Color.html(str(pal["ink"]))
	return RETRO_THEME.color_ink_body

func _style_all_cards() -> void:
	for n_id in _cards_by_id.keys():
		var key: String = str(n_id)
		var raw_card: Variant = _cards_by_id[key]
		if not is_instance_valid(raw_card):
			continue
		var card := raw_card as PanelContainer
		var data: Dictionary = _nodes_by_id.get(key, {})
		var stat_def: Dictionary = _stationery_by_id.get(key, {})
		var pal: Dictionary = _resolve_stationery_palette(stat_def, data)
		var status: String = str(data.get("status", "KNOWN")).to_upper()
		var is_selected: bool = (key == _selected_node_id)

		var sb := StyleBoxFlat.new()
		var bg_col: Color = Color.html(str(pal.get("bg", "#FAF6EC")))
		var border_dict: Dictionary = stat_def.get("border", {})
		var border_col: Color = Color.html(str(border_dict.get("color", "#8B7D6B")))
		var border_w: int = int(border_dict.get("width", 1))
		var corner_r: int = int(stat_def.get("corner_radius", 3))
		var pad_raw: Variant = stat_def.get("padding", [6, 8, 6, 8])

		sb.bg_color = bg_col
		sb.border_color = border_col
		sb.set_border_width_all(maxi(1, border_w))
		sb.set_corner_radius_all(corner_r)

		if pad_raw is Array and (pad_raw as Array).size() >= 4:
			var pad_arr: Array = pad_raw as Array
			sb.content_margin_top = float(pad_arr[0])
			sb.content_margin_right = float(pad_arr[1])
			sb.content_margin_bottom = float(pad_arr[2])
			sb.content_margin_left = float(pad_arr[3])
		elif pad_raw is float or pad_raw is int:
			var uniform_pad: float = float(pad_raw)
			sb.content_margin_top = uniform_pad
			sb.content_margin_right = uniform_pad
			sb.content_margin_bottom = uniform_pad
			sb.content_margin_left = uniform_pad

		var shadow_dict: Dictionary = stat_def.get("shadow", {})
		var sh_offset: Array = shadow_dict.get("offset", [2, 2])
		sb.shadow_size = int(shadow_dict.get("blur", 3))
		if sh_offset.size() >= 2:
			sb.shadow_offset = Vector2(float(sh_offset[0]), float(sh_offset[1]))
		sb.shadow_color = Color(0.0, 0.0, 0.0, float(shadow_dict.get("opacity", 0.22)))

		match status:
			"SUBJECT":
				sb.bg_color = bg_col.darkened(0.05)
				sb.border_color = RETRO_THEME.color_ink_accent
				sb.set_border_width_all(maxi(3, border_w + 1))
			"STALE":
				sb.bg_color = bg_col.darkened(0.10)
				sb.border_color = Color(0.65, 0.42, 0.16, 1.0)
				sb.set_border_width_all(maxi(2, border_w))
			"TBC_BRIDGE", "TBC_LEAF":
				sb.bg_color = bg_col.darkened(0.14)
				sb.border_color = Color(0.45, 0.45, 0.45, 0.85)
				sb.set_border_width_all(1)

		if is_selected:
			sb.border_color = RETRO_THEME.color_ink_accent
			sb.set_border_width_all(3)

		card.add_theme_stylebox_override("panel", sb)

func _apply_world_transform() -> void:
	if is_instance_valid(graph_world):
		graph_world.position = _pan_offset
		graph_world.scale = Vector2(_zoom, _zoom)
	if is_instance_valid(edge_layer):
		edge_layer.queue_redraw()

func _on_edge_layer_draw() -> void:
	if not is_instance_valid(edge_layer):
		return

	var base_ink: Color = RETRO_THEME.color_ink_body
	var page_bg: Color = RETRO_THEME.create_page_style().bg_color
	var font: Font = ThemeDB.fallback_font
	var font_size: int = 10
	var pill_pad: Array = _rules.get("edge_label_pill_padding", [6.0, 2.0])
	var pad_x: float = float(pill_pad[0]) if pill_pad.size() >= 1 else 6.0
	var pad_y: float = float(pill_pad[1]) if pill_pad.size() >= 2 else 2.0

	for e in _edges:
		var from_id: String = str(e.get("from_id", ""))
		var to_id: String = str(e.get("to_id", ""))
		if not _cards_by_id.has(from_id) or not _cards_by_id.has(to_id):
			continue
		var from_card := _cards_by_id[from_id] as Control
		var to_card := _cards_by_id[to_id] as Control
		if not is_instance_valid(from_card) or not is_instance_valid(to_card):
			continue

		var p1: Vector2 = _get_card_anchor(from_id, from_card, to_id, to_card)
		var p2: Vector2 = _get_card_anchor(to_id, to_card, from_id, from_card)
		var style: String = str(e.get("style", "SOLID")).to_upper()
		var directed: bool = bool(e.get("directed", true))
		var line_color: Color = base_ink if style != "DASHED" else Color(base_ink.r, base_ink.g, base_ink.b, 0.55)

		if style == "DASHED":
			edge_layer.draw_dashed_line(p1, p2, line_color, 2.0, 6.0)
		elif style == "DOUBLE":
			var dir_vec: Vector2 = (p2 - p1).normalized()
			var perp: Vector2 = Vector2(-dir_vec.y, dir_vec.x) * 2.5
			edge_layer.draw_line(p1 + perp, p2 + perp, line_color, 1.8, true)
			edge_layer.draw_line(p1 - perp, p2 - perp, line_color, 1.8, true)
		else:
			edge_layer.draw_line(p1, p2, line_color, 2.0, true)

		if directed:
			_draw_arrowhead(p1, p2, line_color)

		var raw_label: String = str(e.get("label", "")).strip_edges()
		if not raw_label.is_empty() and font != null:
			var label_text: String = tr(raw_label) if raw_label.begins_with("UI_") else raw_label
			var text_sz: Vector2 = font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
			var mid: Vector2 = (p1 + p2) * 0.5
			var pill_rect := Rect2(
				mid.x - (text_sz.x * 0.5) - pad_x,
				mid.y - (text_sz.y * 0.5) - pad_y,
				text_sz.x + (pad_x * 2.0),
				text_sz.y + (pad_y * 2.0)
			)
			edge_layer.draw_rect(pill_rect, Color(page_bg.r, page_bg.g, page_bg.b, 0.92), true)
			edge_layer.draw_rect(pill_rect, Color(line_color.r, line_color.g, line_color.b, 0.45), false, 1.0)
			var text_pos := Vector2(
				pill_rect.position.x + pad_x,
				pill_rect.position.y + pad_y + font.get_ascent(font_size)
			)
			edge_layer.draw_string(font, text_pos, label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, line_color)

func _draw_arrowhead(p1: Vector2, p2: Vector2, color: Color) -> void:
	var dir_vec: Vector2 = (p2 - p1).normalized()
	if dir_vec.length_squared() < 0.0001:
		return
	var perp: Vector2 = Vector2(-dir_vec.y, dir_vec.x)
	var tip: Vector2 = p2
	var base: Vector2 = p2 - (dir_vec * 9.0)
	var pts := PackedVector2Array([
		tip,
		base + (perp * 4.5),
		base - (perp * 4.5)
	])
	edge_layer.draw_colored_polygon(pts, color)

func _get_card_anchor(card_id: String, card: Control, other_id: String, other: Control) -> Vector2:
	var c_size: Vector2 = _get_resolved_card_size(card_id)
	var o_size: Vector2 = _get_resolved_card_size(other_id)
	var c_center: Vector2 = card.position + (c_size * 0.5)
	var o_center: Vector2 = other.position + (o_size * 0.5)
	var delta: Vector2 = o_center - c_center

	if absf(delta.y) >= absf(delta.x):
		if delta.y >= 0.0:
			return Vector2(c_center.x, card.position.y + c_size.y)
		return Vector2(c_center.x, card.position.y)
	else:
		if delta.x >= 0.0:
			return Vector2(card.position.x + c_size.x, c_center.y)
		return Vector2(card.position.x, c_center.y)

func _on_viewport_gui_input(event: InputEvent) -> void:
	var zoom_step: float = float(_rules["zoom_step"])
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			set_zoom(_zoom + zoom_step, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			set_zoom(_zoom - zoom_step, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_LEFT:
			_is_panning = mb.pressed
			accept_event()
	elif event is InputEventMouseMotion and _is_panning:
		_pan_offset += (event as InputEventMouseMotion).relative
		_apply_world_transform()
		accept_event()

func _on_card_gui_input(event: InputEvent, node_id: String) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_selected_node_id = node_id
				_style_all_cards()
				var meta: Dictionary = _nodes_by_id.get(node_id, {}).get("meta", {})
				if mb.double_click:
					node_activated.emit(node_id, meta)
				else:
					node_selected.emit(node_id, meta)
					if _allow_drag:
						_dragging_node_id = node_id
						var card_front := _cards_by_id.get(node_id, null) as Control
						if is_instance_valid(card_front):
							card_front.move_to_front()
				accept_event()
			else:
				if _dragging_node_id == node_id and _cards_by_id.has(node_id):
					var card := _cards_by_id[node_id] as Control
					if is_instance_valid(card):
						node_moved.emit(node_id, card.position)
				_dragging_node_id = ""
				accept_event()
	elif event is InputEventMouseMotion and _allow_drag and _dragging_node_id == node_id:
		if _cards_by_id.has(node_id):
			var card := _cards_by_id[node_id] as Control
			if is_instance_valid(card):
				card.position += (event as InputEventMouseMotion).relative / maxf(0.01, _zoom)
				if is_instance_valid(edge_layer):
					edge_layer.queue_redraw()
		accept_event()