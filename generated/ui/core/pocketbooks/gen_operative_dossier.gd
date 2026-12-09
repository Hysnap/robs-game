# AUTO-GENERATED CODE - DO NOT EDIT MANUALLY
# Compiled from: res://data_modules/core/ui_schemas/views/pocketbooks/operative_dossier.json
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

	# --- Section: header_section ---
	var sec_header_section := VBoxContainer.new()
	sec_header_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_header_section.add_theme_constant_override("separation", 2)
	var hdr_header_section := Label.new()
	hdr_header_section.text = "[ " + tr("UI_HDR_OPERATIVE_DOSSIER").to_upper() + " ]"
	hdr_header_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_header_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_header_section.add_theme_font_override("font", mono_font)
	hdr_header_section.add_theme_color_override("font_color", clr_blue)
	sec_header_section.add_child(hdr_header_section)
	var sep_header_section := HSeparator.new()
	sec_header_section.add_child(sep_header_section)
	add_child(sec_header_section)

	# --- Header Block ---
	var box_operative_header := VBoxContainer.new()
	box_operative_header.name = "operative_header"
	box_operative_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box_operative_header.add_theme_constant_override("separation", 0)
	var title_operative_header := Label.new()
	title_operative_header.name = "operative_header_title"
	title_operative_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_operative_header.theme_type_variation = &"HeaderTitle"
	title_operative_header.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	title_operative_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box_operative_header.add_child(title_operative_header)
	_value_labels["operative_header_title"] = title_operative_header
	var sub_operative_header := Label.new()
	sub_operative_header.name = "operative_header_subtitle"
	sub_operative_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub_operative_header.theme_type_variation = &"HeaderSubtitle"
	sub_operative_header.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	sub_operative_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box_operative_header.add_child(sub_operative_header)
	_value_labels["operative_header_subtitle"] = sub_operative_header
	box_operative_header.add_child(HSeparator.new())
	add_child(box_operative_header)

	# --- Section: employment_and_residence_section ---
	var sec_employment_and_residence_section := VBoxContainer.new()
	sec_employment_and_residence_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_employment_and_residence_section.add_theme_constant_override("separation", 2)
	var hdr_employment_and_residence_section := Label.new()
	hdr_employment_and_residence_section.text = "[ " + tr("UI_HDR_EMPLOYMENT_AND_RESIDENCE").to_upper() + " ]"
	hdr_employment_and_residence_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_employment_and_residence_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_employment_and_residence_section.add_theme_font_override("font", mono_font)
	hdr_employment_and_residence_section.add_theme_color_override("font_color", clr_blue)
	sec_employment_and_residence_section.add_child(hdr_employment_and_residence_section)
	var sep_employment_and_residence_section := HSeparator.new()
	sec_employment_and_residence_section.add_child(sep_employment_and_residence_section)
	add_child(sec_employment_and_residence_section)

	var row_job_row := HBoxContainer.new()
	row_job_row.name = "job_row"
	row_job_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_job_row := Label.new()
	lbl_job_row.text = tr("UI_LBL_OCCUPATION")
	lbl_job_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_job_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_job_row.add_theme_font_size_override("font_size", 8)
	lbl_job_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_job_row.add_child(lbl_job_row)
	var val_job_row := Label.new()
	val_job_row.name = "job_row_value"
	val_job_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_job_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_job_row.add_theme_font_size_override("font_size", 8)
	val_job_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_job_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_job_row.add_child(val_job_row)
	_value_labels["job_row"] = val_job_row
	add_child(row_job_row)

	var row_shift_row := HBoxContainer.new()
	row_shift_row.name = "shift_row"
	row_shift_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_shift_row := Label.new()
	lbl_shift_row.text = tr("UI_LBL_SHIFT")
	lbl_shift_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_shift_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_shift_row.add_theme_font_size_override("font_size", 8)
	lbl_shift_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_shift_row.add_child(lbl_shift_row)
	var val_shift_row := Label.new()
	val_shift_row.name = "shift_row_value"
	val_shift_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_shift_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_shift_row.add_theme_font_size_override("font_size", 8)
	val_shift_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_shift_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_shift_row.add_child(val_shift_row)
	_value_labels["shift_row"] = val_shift_row
	add_child(row_shift_row)

	var row_home_address_row := HBoxContainer.new()
	row_home_address_row.name = "home_address_row"
	row_home_address_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_home_address_row := Label.new()
	lbl_home_address_row.text = tr("UI_LBL_HOME_ADDRESS")
	lbl_home_address_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_home_address_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_home_address_row.add_theme_font_size_override("font_size", 8)
	lbl_home_address_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_home_address_row.add_child(lbl_home_address_row)
	var val_home_address_row := Label.new()
	val_home_address_row.name = "home_address_row_value"
	val_home_address_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_home_address_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_home_address_row.add_theme_font_size_override("font_size", 8)
	val_home_address_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_home_address_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_home_address_row.add_child(val_home_address_row)
	_value_labels["home_address_row"] = val_home_address_row
	add_child(row_home_address_row)

	var row_local_pub_row := HBoxContainer.new()
	row_local_pub_row.name = "local_pub_row"
	row_local_pub_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_local_pub_row := Label.new()
	lbl_local_pub_row.text = tr("UI_LBL_LOCAL_PUB")
	lbl_local_pub_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_local_pub_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_local_pub_row.add_theme_font_size_override("font_size", 8)
	lbl_local_pub_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_local_pub_row.add_child(lbl_local_pub_row)
	var val_local_pub_row := Label.new()
	val_local_pub_row.name = "local_pub_row_value"
	val_local_pub_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_local_pub_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_local_pub_row.add_theme_font_size_override("font_size", 8)
	val_local_pub_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_local_pub_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_local_pub_row.add_child(val_local_pub_row)
	_value_labels["local_pub_row"] = val_local_pub_row
	add_child(row_local_pub_row)

	var row_church_row := HBoxContainer.new()
	row_church_row.name = "church_row"
	row_church_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_church_row := Label.new()
	lbl_church_row.text = tr("UI_LBL_CHURCH")
	lbl_church_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_church_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_church_row.add_theme_font_size_override("font_size", 8)
	lbl_church_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_church_row.add_child(lbl_church_row)
	var val_church_row := Label.new()
	val_church_row.name = "church_row_value"
	val_church_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_church_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_church_row.add_theme_font_size_override("font_size", 8)
	val_church_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_church_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_church_row.add_child(val_church_row)
	_value_labels["church_row"] = val_church_row
	add_child(row_church_row)

	# --- Section: status_section ---
	var sec_status_section := VBoxContainer.new()
	sec_status_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_status_section.add_theme_constant_override("separation", 2)
	var hdr_status_section := Label.new()
	hdr_status_section.text = "[ " + tr("UI_HDR_OPERATIONS").to_upper() + " ]"
	hdr_status_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_status_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_status_section.add_theme_font_override("font", mono_font)
	hdr_status_section.add_theme_color_override("font_color", clr_blue)
	sec_status_section.add_child(hdr_status_section)
	var sep_status_section := HSeparator.new()
	sec_status_section.add_child(sep_status_section)
	add_child(sec_status_section)

	var row_current_location_row := HBoxContainer.new()
	row_current_location_row.name = "current_location_row"
	row_current_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_current_location_row := Label.new()
	lbl_current_location_row.text = tr("UI_LBL_CURRENT_LOCATION")
	lbl_current_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_current_location_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_current_location_row.add_theme_font_size_override("font_size", 8)
	lbl_current_location_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_current_location_row.add_child(lbl_current_location_row)
	var val_current_location_row := Label.new()
	val_current_location_row.name = "current_location_row_value"
	val_current_location_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_current_location_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_current_location_row.add_theme_font_size_override("font_size", 8)
	val_current_location_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_current_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_current_location_row.add_child(val_current_location_row)
	_value_labels["current_location_row"] = val_current_location_row
	add_child(row_current_location_row)

	var row_base_location_row := HBoxContainer.new()
	row_base_location_row.name = "base_location_row"
	row_base_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_base_location_row := Label.new()
	lbl_base_location_row.text = tr("UI_LBL_BASE_LOCATION")
	lbl_base_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_base_location_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_base_location_row.add_theme_font_size_override("font_size", 8)
	lbl_base_location_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_base_location_row.add_child(lbl_base_location_row)
	var val_base_location_row := Label.new()
	val_base_location_row.name = "base_location_row_value"
	val_base_location_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_base_location_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_base_location_row.add_theme_font_size_override("font_size", 8)
	val_base_location_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_base_location_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_base_location_row.add_child(val_base_location_row)
	_value_labels["base_location_row"] = val_base_location_row
	add_child(row_base_location_row)

	var row_return_to_base_row := HBoxContainer.new()
	row_return_to_base_row.name = "return_to_base_row"
	row_return_to_base_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_return_to_base_row := Label.new()
	lbl_return_to_base_row.text = tr("UI_LBL_RETURN_TO_BASE")
	lbl_return_to_base_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_return_to_base_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_return_to_base_row.add_theme_font_size_override("font_size", 8)
	lbl_return_to_base_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_return_to_base_row.add_child(lbl_return_to_base_row)
	var val_return_to_base_row := Label.new()
	val_return_to_base_row.name = "return_to_base_row_value"
	val_return_to_base_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_return_to_base_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_return_to_base_row.add_theme_font_size_override("font_size", 8)
	val_return_to_base_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_return_to_base_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_return_to_base_row.add_child(val_return_to_base_row)
	_value_labels["return_to_base_row"] = val_return_to_base_row
	add_child(row_return_to_base_row)

	var row_fatigue_row := HBoxContainer.new()
	row_fatigue_row.name = "fatigue_row"
	row_fatigue_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_fatigue_row := Label.new()
	lbl_fatigue_row.text = tr("UI_LBL_FATIGUE")
	lbl_fatigue_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_fatigue_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_fatigue_row.add_theme_font_size_override("font_size", 8)
	lbl_fatigue_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_fatigue_row.add_child(lbl_fatigue_row)
	var val_fatigue_row := Label.new()
	val_fatigue_row.name = "fatigue_row_value"
	val_fatigue_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_fatigue_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_fatigue_row.add_theme_font_size_override("font_size", 8)
	val_fatigue_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_fatigue_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_fatigue_row.add_child(val_fatigue_row)
	_value_labels["fatigue_row"] = val_fatigue_row
	add_child(row_fatigue_row)

	var row_cash_row := HBoxContainer.new()
	row_cash_row.name = "cash_row"
	row_cash_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lbl_cash_row := Label.new()
	lbl_cash_row.text = tr("UI_LBL_CASH_HELD")
	lbl_cash_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_cash_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	lbl_cash_row.add_theme_font_size_override("font_size", 8)
	lbl_cash_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row_cash_row.add_child(lbl_cash_row)
	var val_cash_row := Label.new()
	val_cash_row.name = "cash_row_value"
	val_cash_row.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_cash_row.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	val_cash_row.add_theme_font_size_override("font_size", 8)
	val_cash_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val_cash_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_cash_row.add_child(val_cash_row)
	_value_labels["cash_row"] = val_cash_row
	add_child(row_cash_row)

	# --- Section: inventory_section ---
	var sec_inventory_section := VBoxContainer.new()
	sec_inventory_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_inventory_section.add_theme_constant_override("separation", 2)
	var hdr_inventory_section := Label.new()
	hdr_inventory_section.text = "[ " + tr("UI_HDR_PERSONAL_INVENTORY").to_upper() + " ]"
	hdr_inventory_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_inventory_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_inventory_section.add_theme_font_override("font", mono_font)
	hdr_inventory_section.add_theme_color_override("font_color", clr_blue)
	sec_inventory_section.add_child(hdr_inventory_section)
	var sep_inventory_section := HSeparator.new()
	sec_inventory_section.add_child(sep_inventory_section)
	add_child(sec_inventory_section)

	var list_inventory_list := ItemList.new()
	list_inventory_list.name = "inventory_list"
	list_inventory_list.custom_minimum_size = Vector2(0, 120)
	list_inventory_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_inventory_list.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	list_inventory_list.add_theme_font_size_override("font_size", 8)
	_value_labels["inventory_list"] = list_inventory_list
	add_child(list_inventory_list)

	# --- Section: family_bible_section ---
	var sec_family_bible_section := VBoxContainer.new()
	sec_family_bible_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_family_bible_section.add_theme_constant_override("separation", 2)
	var hdr_family_bible_section := Label.new()
	hdr_family_bible_section.text = "[ " + tr("UI_HDR_FAMILY_BIBLE").to_upper() + " ]"
	hdr_family_bible_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_family_bible_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_family_bible_section.add_theme_font_override("font", mono_font)
	hdr_family_bible_section.add_theme_color_override("font_color", clr_blue)
	sec_family_bible_section.add_child(hdr_family_bible_section)
	var sep_family_bible_section := HSeparator.new()
	sec_family_bible_section.add_child(sep_family_bible_section)
	add_child(sec_family_bible_section)

	var civic_box_family_bible_links := VBoxContainer.new()
	civic_box_family_bible_links.name = "family_bible_links"
	civic_box_family_bible_links.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	civic_box_family_bible_links.add_theme_constant_override("separation", 2)
	_value_labels["family_bible_links"] = civic_box_family_bible_links
	add_child(civic_box_family_bible_links)

	# --- Inscriptions Container: operative_notes_section ---
	var hdr_operative_notes_section := Label.new()
	hdr_operative_notes_section.text = "[ " + tr("UI_SEC_FIELD_OBSERVATIONS").to_upper() + " ]"
	hdr_operative_notes_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_operative_notes_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_operative_notes_section.add_theme_font_override("font", mono_font)
	hdr_operative_notes_section.add_theme_color_override("font_color", clr_blue)
	add_child(hdr_operative_notes_section)
	var insc_list_operative_notes_section := VBoxContainer.new()
	insc_list_operative_notes_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_value_labels["__inscriptions__"] = insc_list_operative_notes_section
	add_child(insc_list_operative_notes_section)

	# --- Section: navigation_section ---
	var sec_navigation_section := VBoxContainer.new()
	sec_navigation_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_navigation_section.add_theme_constant_override("separation", 2)
	var hdr_navigation_section := Label.new()
	hdr_navigation_section.text = "[ " + tr("UI_HDR_CREW_DOSSIER").to_upper() + " ]"
	hdr_navigation_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_navigation_section.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr_navigation_section.add_theme_font_override("font", mono_font)
	hdr_navigation_section.add_theme_color_override("font_color", clr_blue)
	sec_navigation_section.add_child(hdr_navigation_section)
	var sep_navigation_section := HSeparator.new()
	sec_navigation_section.add_child(sep_navigation_section)
	add_child(sec_navigation_section)

	var btn_op_btn_back := Button.new()
	btn_op_btn_back.name = "op_btn_back"
	btn_op_btn_back.text = tr("UI_BTN_BACK_ROSTER")
	btn_op_btn_back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_op_btn_back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn_op_btn_back.add_theme_font_size_override("font_size", 10)
	btn_op_btn_back.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	btn_op_btn_back.pressed.connect(func(): self.action_clicked.emit("open_roster", {}))
	_value_labels["op_btn_back"] = btn_op_btn_back
	add_child(btn_op_btn_back)

func bind_data(data: Dictionary) -> void:
	if _value_labels.has("operative_header_title"):
		if data.has("operative_name") and data["operative_name"] != null:
			_value_labels["operative_header_title"].text = str(data["operative_name"]).to_upper()
		else:
			_value_labels["operative_header_title"].text = "--- UNNAMED ---"
	if _value_labels.has("operative_header_subtitle"):
		if data.has("role_title") and data["role_title"] != null:
			_value_labels["operative_header_subtitle"].text = str(data["role_title"]).to_upper()
		else:
			_value_labels["operative_header_subtitle"].text = ""
	if _value_labels.has("job_row"):
		var ctrl = _value_labels["job_row"]
		if not data.has("job_display") or data["job_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["job_display"]) + ""
	if _value_labels.has("shift_row"):
		var ctrl = _value_labels["shift_row"]
		if not data.has("shift_display") or data["shift_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["shift_display"]) + ""
	if _value_labels.has("home_address_row"):
		var ctrl = _value_labels["home_address_row"]
		if not data.has("home_address_display") or data["home_address_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["home_address_display"]) + ""
	if _value_labels.has("local_pub_row"):
		var ctrl = _value_labels["local_pub_row"]
		if not data.has("local_pub_display") or data["local_pub_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["local_pub_display"]) + ""
	if _value_labels.has("church_row"):
		var ctrl = _value_labels["church_row"]
		if not data.has("church_display") or data["church_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["church_display"]) + ""
	if _value_labels.has("current_location_row"):
		var ctrl = _value_labels["current_location_row"]
		if not data.has("current_location_name") or data["current_location_name"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["current_location_name"]) + ""
	if _value_labels.has("base_location_row"):
		var ctrl = _value_labels["base_location_row"]
		if not data.has("base_location_name") or data["base_location_name"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["base_location_name"]) + ""
	if _value_labels.has("return_to_base_row"):
		var ctrl = _value_labels["return_to_base_row"]
		if not data.has("return_to_base_status") or data["return_to_base_status"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["return_to_base_status"]) + ""
	if _value_labels.has("fatigue_row"):
		var ctrl = _value_labels["fatigue_row"]
		if not data.has("fatigue_display") or data["fatigue_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["fatigue_display"]) + ""
	if _value_labels.has("cash_row"):
		var ctrl = _value_labels["cash_row"]
		if not data.has("cash_display") or data["cash_display"] == null:
			ctrl.text = tr("UI_INTEL_MASKED_BLANK")
		else:
			ctrl.text = str(data["cash_display"]) + ""
	if _value_labels.has("inventory_list"):
		var ctrl = _value_labels["inventory_list"]
		if ctrl is ItemList:
			ctrl.clear()
			if data.has("inventory_lines") and data["inventory_lines"] is Array:
				var items: Array = data["inventory_lines"]
				for item in items:
					ctrl.add_item(str(item))
	if _value_labels.has("family_bible_links"):
		var ctrl = _value_labels["family_bible_links"]
		if ctrl is Container:
			for c in ctrl.get_children():
				c.free()
			var clr_m: Color = RETRO_THEME.get_ink_color("muted")
			var clr_b: Color = RETRO_THEME.get_ink_color("body")
			var mono_f: Font = RETRO_THEME.get_monospace_font()
			var items: Array = data.get("family_bible_links", [])
			if items.is_empty():
				pass
			else:
				for item in items:
					assert(item is Dictionary, "[UI CONTRACT ERROR] Expected Dictionary in list payload for: family_bible_links")
					assert(item.has("resident_id"), "[UI CONTRACT ERROR] Missing required key 'resident_id' in item: " + str(item))
					var key_val = item["resident_id"]
					var main_txt: String = str(item.get("label", "Unnamed"))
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
	if data.has("inscriptions") and data["inscriptions"] is Array:
		var insc_box = _value_labels.get("__inscriptions__", _value_labels.get("observations_box"))
		if insc_box is Container:
			for child in insc_box.get_children():
				child.queue_free()
			for entry in data["inscriptions"]:
				if entry is Dictionary:
					inscribe_entry(entry)

func inscribe_entry(entry: Dictionary) -> void:
	if not _value_labels.has("__inscriptions__") and not _value_labels.has("observations_box"):
		return
	var target_box = _value_labels.get("__inscriptions__", _value_labels.get("observations_box"))
	if not target_box is Container:
		return
	var author: String = str(entry.get("author", ""))
	var text_content: String = str(entry.get("text", ""))
	var note_lbl := Label.new()
	if not author.is_empty():
		note_lbl.text = "[" + author + "] " + text_content
	else:
		note_lbl.text = text_content
	note_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note_lbl.add_theme_font_override("font", RETRO_THEME.get_monospace_font())
	note_lbl.add_theme_color_override("font_color", RETRO_THEME.get_ink_color("body"))
	target_box.add_child(note_lbl)
