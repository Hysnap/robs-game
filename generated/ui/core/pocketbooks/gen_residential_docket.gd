# AUTO-GENERATED CODE - DO NOT EDIT MANUALLY
# Compiled from: res://data_modules/core/ui_schemas/views/pocketbooks/residential_docket.json
extends VBoxContainer

signal action_clicked(action_code: String, payload: Dictionary)
signal item_selected(target_route: String, filter_key: Variant)

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")

var _value_labels: Dictionary = {}

func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	build_ui()

func build_ui() -> void:
	for child in get_children():
		child.queue_free()
	_value_labels.clear()
	var mono_font: Font = RETRO_THEME.get_monospace_font()
	assert(mono_font != null, "[UI FATAL] retro_theme.gd failed to supply monospace font.")
	var clr_blue: Color = RETRO_THEME.get_ink_color("accent")
	var clr_muted: Color = RETRO_THEME.get_ink_color("muted")
	var clr_black: Color = RETRO_THEME.get_ink_color("body")

	var btn_btn_back := Button.new()
	btn_btn_back.name = "btn_back"
	btn_btn_back.text = tr("UI_BTN_BACK_DOSSIER")
	btn_btn_back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_btn_back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn_btn_back.add_theme_font_size_override("font_size", 8)
	btn_btn_back.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	btn_btn_back.pressed.connect(func(): self.action_clicked.emit("open_dossier", {}))
	_value_labels["btn_back"] = btn_btn_back
	add_child(btn_btn_back)

	# --- Header Block ---
	var box_tenancy_header := VBoxContainer.new()
	box_tenancy_header.name = "tenancy_header"
	box_tenancy_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box_tenancy_header.add_theme_constant_override("separation", 0)
	var title_tenancy_header := Label.new()
	title_tenancy_header.name = "tenancy_header_title"
	title_tenancy_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_tenancy_header.theme_type_variation = &"HeaderTitle"
	title_tenancy_header.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	title_tenancy_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box_tenancy_header.add_child(title_tenancy_header)
	_value_labels["tenancy_header_title"] = title_tenancy_header
	var sub_tenancy_header := Label.new()
	sub_tenancy_header.name = "tenancy_header_subtitle"
	sub_tenancy_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub_tenancy_header.theme_type_variation = &"HeaderSubtitle"
	sub_tenancy_header.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	sub_tenancy_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box_tenancy_header.add_child(sub_tenancy_header)
	_value_labels["tenancy_header_subtitle"] = sub_tenancy_header
	box_tenancy_header.add_child(HSeparator.new())
	add_child(box_tenancy_header)

	# --- Section: tenancy_details ---
	var sec_tenancy_details := VBoxContainer.new()
	sec_tenancy_details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_tenancy_details.add_theme_constant_override("separation", 2)
	var hdr_tenancy_details := Label.new()
	hdr_tenancy_details.text = "[ " + tr("UI_HDR_TENANCY_STATUS").to_upper() + " ]"
	hdr_tenancy_details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_tenancy_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_tenancy_details.add_theme_font_override("font", mono_font)
	hdr_tenancy_details.add_theme_color_override("font_color", clr_blue)
	sec_tenancy_details.add_child(hdr_tenancy_details)
	var sep_tenancy_details := HSeparator.new()
	sec_tenancy_details.add_child(sep_tenancy_details)
	add_child(sec_tenancy_details)

	var row_door_num := HBoxContainer.new()
	row_door_num.name = "door_num"
	row_door_num.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_door_num := Label.new()
	lbl_door_num.text = tr("UI_LBL_DOOR_NUMBER")
	lbl_door_num.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_door_num.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_door_num.add_theme_font_size_override("font_size", 8)
	lbl_door_num.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_door_num.add_child(lbl_door_num)
	var val_door_num := Label.new()
	val_door_num.name = "door_num_value"
	val_door_num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_door_num.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_door_num.add_theme_font_size_override("font_size", 8)
	val_door_num.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_door_num.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_door_num.add_child(val_door_num)
	_value_labels["door_num"] = val_door_num
	add_child(row_door_num)

	var row_ward := HBoxContainer.new()
	row_ward.name = "ward"
	row_ward.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_ward := Label.new()
	lbl_ward.text = tr("UI_LBL_DISTRICT_WARD")
	lbl_ward.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_ward.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_ward.add_theme_font_size_override("font_size", 8)
	lbl_ward.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_ward.add_child(lbl_ward)
	var val_ward := Label.new()
	val_ward.name = "ward_value"
	val_ward.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_ward.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_ward.add_theme_font_size_override("font_size", 8)
	val_ward.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_ward.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_ward.add_child(val_ward)
	_value_labels["ward"] = val_ward
	add_child(row_ward)

	var row_local_pub := HBoxContainer.new()
	row_local_pub.name = "local_pub"
	row_local_pub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_local_pub := Label.new()
	lbl_local_pub.text = tr("UI_LBL_LOCAL_TAPROOM")
	lbl_local_pub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_local_pub.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_local_pub.add_theme_font_size_override("font_size", 8)
	lbl_local_pub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_local_pub.add_child(lbl_local_pub)
	var val_local_pub := Label.new()
	val_local_pub.name = "local_pub_value"
	val_local_pub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_local_pub.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_local_pub.add_theme_font_size_override("font_size", 8)
	val_local_pub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_local_pub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_local_pub.add_child(val_local_pub)
	_value_labels["local_pub"] = val_local_pub
	add_child(row_local_pub)

	# --- Section: residents_roster ---
	var sec_residents_roster := VBoxContainer.new()
	sec_residents_roster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_residents_roster.add_theme_constant_override("separation", 2)
	var hdr_residents_roster := Label.new()
	hdr_residents_roster.text = "[ " + tr("UI_HDR_HOUSEHOLD_RESIDENTS").to_upper() + " ]"
	hdr_residents_roster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_residents_roster.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_residents_roster.add_theme_font_override("font", mono_font)
	hdr_residents_roster.add_theme_color_override("font_color", clr_blue)
	sec_residents_roster.add_child(hdr_residents_roster)
	var sep_residents_roster := HSeparator.new()
	sec_residents_roster.add_child(sep_residents_roster)
	add_child(sec_residents_roster)

	var civic_box_occupants_list := VBoxContainer.new()
	civic_box_occupants_list.name = "occupants_list"
	civic_box_occupants_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	civic_box_occupants_list.add_theme_constant_override("separation", 2)
	_value_labels["occupants_list"] = civic_box_occupants_list
	add_child(civic_box_occupants_list)

func bind_data(data: Dictionary) -> void:
	if _value_labels.has("tenancy_header_title"):
		if data.has("name") and data["name"] != null:
			_value_labels["tenancy_header_title"].text = str(data["name"]).to_upper()
		else:
			_value_labels["tenancy_header_title"].text = "--- UNNAMED ---"
	if _value_labels.has("tenancy_header_subtitle"):
		if data.has("residence_type") and data["residence_type"] != null:
			_value_labels["tenancy_header_subtitle"].text = str(data["residence_type"]).to_upper()
		else:
			_value_labels["tenancy_header_subtitle"].text = ""
	if _value_labels.has("door_num"):
		var ctrl = _value_labels["door_num"]
		if not data.has("unit_door_number") or data["unit_door_number"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["unit_door_number"]) + ""
	if _value_labels.has("ward"):
		var ctrl = _value_labels["ward"]
		if not data.has("district_name") or data["district_name"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["district_name"]) + ""
	if _value_labels.has("local_pub"):
		var ctrl = _value_labels["local_pub"]
		if not data.has("local_pub_name") or data["local_pub_name"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["local_pub_name"]) + ""
	if _value_labels.has("occupants_list"):
		var ctrl = _value_labels["occupants_list"]
		if ctrl is Container:
			for c in ctrl.get_children():
				c.free()
			var clr_m: Color = RETRO_THEME.get_ink_color("muted")
			var clr_b: Color = RETRO_THEME.get_ink_color("body")
			var mono_f: Font = RETRO_THEME.get_monospace_font()
			var items: Array = data.get("residents_links", [])
			if items.is_empty():
				pass
			else:
				for item in items:
					assert(item is Dictionary, "[UI CONTRACT ERROR] Expected Dictionary in list payload for: residents_links")
					assert(item.has("resident_id"), "[UI CONTRACT ERROR] Missing required key 'resident_id' in item: " + str(item))
					var key_val = item["resident_id"]
					var main_txt: String = str(item.get("name", "Unnamed"))
					var sub_txt: String = str(item.get("summary_line", ""))
					var display_txt: String = "• " + main_txt
					if not sub_txt.is_empty():
						display_txt += " (" + sub_txt + ")"
					var btn := Button.new()
					btn.text = display_txt
					btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
					btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					btn.add_theme_font_override("font", mono_f)
					btn.add_theme_font_size_override("font_size", 11)
					btn.add_theme_color_override("font_color", clr_b)
					btn.pressed.connect(func(): item_selected.emit("OPEN_FAMILY_BIBLE", key_val))
					ctrl.add_child(btn)
