# res://scenes/ui/components/turn_progress_banner.gd
class_name TurnProgressBanner
extends PanelContainer

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")
const DEFAULT_BUSINESS_RULES_PATH: String = "res://data_modules/core/business_rules.cfg"

var _lbl_date_hour: Label = null
var _lbl_activity: Label = null
var _lbl_movement: Label = null
var _pulse_tween: Tween = null
var _base_modulate: Color = Color.WHITE

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_ui()

func _ready() -> void:
	_apply_mouse_ignore_recursive(self)
	RETRO_THEME.register_theme_listener(_on_theme_changed)
	_on_theme_changed()

func _exit_tree() -> void:
	RETRO_THEME.unregister_theme_listener(_on_theme_changed)
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
		_pulse_tween = null

func _build_ui() -> void:
	var vbox := VBoxContainer.new()
	vbox.name = "BannerContent"
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 4)
	add_child(vbox)

	_lbl_date_hour = Label.new()
	_lbl_date_hour.name = "LblDateHour"
	_lbl_date_hour.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lbl_date_hour.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_lbl_date_hour)

	_lbl_activity = Label.new()
	_lbl_activity.name = "LblActivity"
	_lbl_activity.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lbl_activity.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_lbl_activity)

	_lbl_movement = Label.new()
	_lbl_movement.name = "LblMovement"
	_lbl_movement.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lbl_movement.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_lbl_movement)

	_apply_mouse_ignore_recursive(self)

func _on_theme_changed() -> void:
	theme = RETRO_THEME.create_godot_theme()
	var mono_font: Font = RETRO_THEME.get_monospace_font()
	var accent_color: Color = RETRO_THEME.get_ink_color("accent")
	var body_color: Color = RETRO_THEME.get_ink_color("body")
	var muted_color: Color = RETRO_THEME.get_ink_color("muted")

	if _lbl_date_hour != null:
		if mono_font != null:
			_lbl_date_hour.add_theme_font_override("font", mono_font)
		_lbl_date_hour.add_theme_color_override("font_color", accent_color)

	if _lbl_activity != null:
		if mono_font != null:
			_lbl_activity.add_theme_font_override("font", mono_font)
		_lbl_activity.add_theme_color_override("font_color", body_color)

	if _lbl_movement != null:
		if mono_font != null:
			_lbl_movement.add_theme_font_override("font", mono_font)
		_lbl_movement.add_theme_color_override("font_color", muted_color)

func present_slice(slice_info: Dictionary) -> void:
	if not (slice_info is Dictionary):
		return

	var cal_date: String = str(slice_info.get("calendar_date", ""))
	var hour_val: float = float(slice_info.get("hour_of_day", 0.0))
	var hour_int: int = clampi(int(floor(hour_val)), 0, 23)
	var min_int: int = clampi(int(round((hour_val - float(hour_int)) * 60.0)), 0, 59)
	if min_int >= 60:
		hour_int = (hour_int + 1) % 24
		min_int = 0

	var date_time_text: String = "%02d:%02d" % [hour_int, min_int]
	if not cal_date.is_empty():
		date_time_text = "%s • %s" % [cal_date, date_time_text]

	if _lbl_date_hour != null:
		_lbl_date_hour.text = date_time_text

	var verb_token: String = str(slice_info.get("verb", "")).to_upper().strip_edges()
	var verb_key: String = "UI_VERB_" + verb_token if not verb_token.is_empty() else ""
	var verb_label: String = verb_token
	if not verb_key.is_empty():
		var translated_verb: String = str(TranslationServer.translate(verb_key))
		if not translated_verb.is_empty() and translated_verb != verb_key:
			verb_label = translated_verb

	var actor_name: String = str(slice_info.get("actor_name", slice_info.get("actor_id", ""))).strip_edges()
	if _lbl_activity != null:
		if not actor_name.is_empty() and not verb_label.is_empty():
			_lbl_activity.text = "%s: %s" % [actor_name, verb_label]
		elif not verb_label.is_empty():
			_lbl_activity.text = verb_label
		else:
			_lbl_activity.text = actor_name

	var from_id: String = str(slice_info.get("from_district_id", "")).strip_edges()
	var to_id: String = str(slice_info.get("to_district_id", "")).strip_edges()
	var from_name: String = _resolve_district_name(from_id)
	var to_name: String = _resolve_district_name(to_id)

	if _lbl_movement != null:
		if not from_name.is_empty() and not to_name.is_empty() and from_name != to_name:
			_lbl_movement.text = "%s -> %s" % [from_name, to_name]
		elif not to_name.is_empty():
			_lbl_movement.text = to_name
		elif not from_name.is_empty():
			_lbl_movement.text = from_name
		else:
			_lbl_movement.text = ""
		_lbl_movement.visible = not _lbl_movement.text.is_empty()

	visible = true
	_apply_mouse_ignore_recursive(self)

	var bucket_changed: bool = bool(slice_info.get("bucket_changed", false))
	if bucket_changed:
		_trigger_bucket_pulse()

func finish_turn() -> void:
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
		_pulse_tween = null
	modulate = _base_modulate
	visible = false

## Optional hook controlled by [turn_execution] pace_on_bucket_change in business_rules.cfg.
## Defaults to off (no pause) unless explicitly enabled for an interactive scene tree.
static func maybe_pace_bucket(tree: SceneTree, bucket_changed: bool, is_interactive: bool) -> void:
	if not bucket_changed or not is_interactive or tree == null:
		return
	var cfg := ConfigFile.new()
	if cfg.load(DEFAULT_BUSINESS_RULES_PATH) != OK:
		return
	var enabled: bool = bool(cfg.get_value("turn_execution", "pace_on_bucket_change", false))
	if not enabled:
		return
	var delay_sec: float = maxf(0.01, float(cfg.get_value("turn_execution", "bucket_pace_seconds", 0.06)))
	await tree.create_timer(delay_sec).timeout

func _trigger_bucket_pulse() -> void:
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
		_pulse_tween = null

	# Immediate flash state so synchronous turn loops still paint a visible pulse on bucket_changed
	modulate = Color(1.22, 1.22, 1.05, _base_modulate.a)

	var tree := get_tree()
	if tree == null or DisplayServer.get_name() == "headless":
		return

	_pulse_tween = create_tween()
	_pulse_tween.tween_property(self, "modulate", _base_modulate, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

func _resolve_district_name(district_id: String) -> String:
	if district_id.is_empty():
		return ""
	var gs = ScenarioManifestManager.get_game_state()
	if gs != null and "world_state" in gs and gs.world_state is Dictionary:
		var districts: Dictionary = gs.world_state.get("districts", {})
		var rec: Variant = null
		if districts.has(district_id):
			rec = districts[district_id]
		elif district_id.is_valid_int() and districts.has(int(district_id)):
			rec = districts[int(district_id)]
		if rec is Dictionary:
			var disp: String = str(rec.get("display_name", rec.get("name", ""))).strip_edges()
			if not disp.is_empty():
				return disp
	return district_id

func _apply_mouse_ignore_recursive(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_apply_mouse_ignore_recursive(child)