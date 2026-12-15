# res://scenes/ui/shells/filofax/filofax_spread.gd
class_name FilofaxSpread
extends PanelContainer

const RETRO_THEME = preload("res://scenes/ui/shell_host/retro_theme.gd")
const ShellRegistryScript = preload("res://scenes/ui/shell_host/shell_registry.gd")
const PageSpreadPaginatorScript = preload("res://scenes/ui/components/page_spread_paginator.gd")

@onready var nav_slot: Control = $SpreadHBox/NavSlot
@onready var left_page_frame: PanelContainer = $SpreadHBox/BinderColumn/BinderSpread/LeftPageFrame
@onready var content_slot: Control = $SpreadHBox/BinderColumn/BinderSpread/LeftPageFrame/ContentSlot
@onready var right_page_frame: PanelContainer = $SpreadHBox/BinderColumn/BinderSpread/RightPageFrame
@onready var right_page_slot: VBoxContainer = $SpreadHBox/BinderColumn/BinderSpread/RightPageFrame/RightPageViewport/RightPageSlot
@onready var btn_prev_page: Button = $SpreadHBox/BinderColumn/PageNavFooter/BtnPrevPage
@onready var lbl_page_counter: Label = $SpreadHBox/BinderColumn/PageNavFooter/LblPageCounter
@onready var btn_next_page: Button = $SpreadHBox/BinderColumn/PageNavFooter/BtnNextPage

var _paginator: PageSpreadPaginator = null

func _ready() -> void:
	RETRO_THEME.load_all_catalog_profiles("filofax")
	RETRO_THEME.register_theme_listener(apply_visual_skin)
	apply_visual_skin()
	_setup_paginator()

func _exit_tree() -> void:
	RETRO_THEME.unregister_theme_listener(apply_visual_skin)

func _setup_paginator() -> void:
	var layout_mode: String = ShellRegistryScript.get_active_layout_mode()
	match layout_mode:
		"FIXED_PAGE_SPREAD":
			_paginator = PageSpreadPaginatorScript.new()
			_paginator.name = "PageSpreadPaginator"
			add_child(_paginator)
			_paginator.configure(
				content_slot,
				right_page_slot,
				layout_mode,
				btn_prev_page,
				btn_next_page,
				lbl_page_counter
			)
		_:
			assert(false, "FATAL: [FilofaxSpread] Unsupported layout_mode '%s' for FilofaxSpread." % layout_mode)

## Restores any right-page parked nodes before ViewHost rebinds or swaps the active content view
func prepare_for_rebind() -> void:
	if is_instance_valid(_paginator):
		_paginator.prepare_for_rebind()

## Triggers a deferred pagination reflow after a mounted view finishes bind_data()
func refresh_pagination() -> void:
	if is_instance_valid(_paginator):
		_paginator.schedule_reflow()

func apply_visual_skin() -> void:
	add_theme_stylebox_override("panel", RETRO_THEME.create_cover_style())
	var page_style := RETRO_THEME.create_page_style()
	if left_page_frame:
		left_page_frame.add_theme_stylebox_override("panel", page_style)
	if right_page_frame:
		right_page_frame.add_theme_stylebox_override("panel", page_style)

func get_slot(slot_name: String) -> Control:
	match slot_name.to_upper():
		"NAV":
			if nav_slot != null:
				return nav_slot
			return get_node_or_null("SpreadHBox/NavSlot") as Control
		"CONTENT", "DOSSIER", "MAIN", "PAGE_LEFT":
			if content_slot != null:
				return content_slot
			return get_node_or_null("SpreadHBox/BinderColumn/BinderSpread/LeftPageFrame/ContentSlot") as Control
		"PAGE_RIGHT", "RIGHT":
			if right_page_slot != null:
				return right_page_slot
			return get_node_or_null("SpreadHBox/BinderColumn/BinderSpread/RightPageFrame/RightPageViewport/RightPageSlot") as Control
		_:
			return get_node_or_null(slot_name) as Control