# res://systems/multilayer_info_loop/family_tree_graph_builder.gd
class_name FamilyTreeGraphBuilder
extends RefCounted

const STATIONERY_CARD_STANDARD := "res://data_modules/core/ui_schemas/stationary/definitions/index_card.json"
const STATIONERY_CARD_COMPACT := "res://data_modules/core/ui_schemas/stationary/definitions/index_card_small.json"

## Converts SocietyQueries.get_subject_family_tree(...) output into a NodeBoardCanvas snapshot
static func from_family_bible_data(bible_data: Dictionary) -> Dictionary:
	assert(bible_data is Dictionary, "FATAL: [FamilyTreeGraphBuilder] bible_data must be a Dictionary.")

	var subject_id: int = int(bible_data.get("subject_resident_id", 0))
	var subject_name: String = str(bible_data.get("subject_name", "")).strip_edges()
	var subject_summary: String = str(bible_data.get("subject_summary", "")).strip_edges()
	var subtitle: String = str(bible_data.get("enterprise_subtitle", "")).strip_edges()

	var nodes: Array[Dictionary] = []
	var edges: Array[Dictionary] = []

	if subject_id <= 0 or subject_name.is_empty():
		return {
			"title": subtitle,
			"layout_mode": "HIERARCHY_TOP_DOWN",
			"editable": false,
			"allow_drag": true,
			"nodes": nodes,
			"edges": edges
		}

	var subject_node_id: String = "SUBJ:%d" % subject_id
	nodes.append({
		"id": subject_node_id,
		"title": subject_name,
		"subtitle": subject_summary,
		"stationery_definition_path": STATIONERY_CARD_STANDARD,
		"status": "SUBJECT",
		"tier": 1,
		"order": 100,
		"meta": {
			"resident_id": subject_id,
			"is_subject": true
		}
	})

	var parents: Array = bible_data.get("parents", [])
	var spouses: Array = bible_data.get("spouses", [])
	var siblings: Array = bible_data.get("siblings", [])
	var children: Array = bible_data.get("children", [])
	var extended_kin: Array = bible_data.get("extended_kin", [])

	# 1. Parents & Grandparents (Tier 0 / Tier -1)
	for i in range(parents.size()):
		var entry: Dictionary = parents[i]
		var rel_code: String = str(entry.get("relation_code", "PARENT")).to_upper()
		var tier_val: int = -1 if rel_code in ["GRANDFATHER", "GRANDMOTHER"] else 0
		var n_id: String = "PAR:%d:%d" % [int(entry.get("resident_id", 0)), i]
		nodes.append(_build_relative_node(n_id, entry, tier_val, i, STATIONERY_CARD_STANDARD))
		edges.append({
			"from_id": n_id,
			"to_id": subject_node_id,
			"label": _relation_token(rel_code),
			"style": "SOLID",
			"directed": true
		})

	# 2. Siblings (Tier 1, ordered left of Subject)
	for i in range(siblings.size()):
		var entry: Dictionary = siblings[i]
		var rel_code: String = str(entry.get("relation_code", "SIBLING")).to_upper()
		var n_id: String = "SIB:%d:%d" % [int(entry.get("resident_id", 0)), i]
		nodes.append(_build_relative_node(n_id, entry, 1, i, STATIONERY_CARD_STANDARD))
		edges.append({
			"from_id": n_id,
			"to_id": subject_node_id,
			"label": _relation_token(rel_code),
			"style": "SOLID",
			"directed": false
		})

	# 3. Spouses / Partners (Tier 1, ordered right of Subject)
	for i in range(spouses.size()):
		var entry: Dictionary = spouses[i]
		var rel_code: String = str(entry.get("relation_code", "SPOUSE")).to_upper()
		var n_id: String = "SPO:%d:%d" % [int(entry.get("resident_id", 0)), i]
		nodes.append(_build_relative_node(n_id, entry, 1, 200 + i, STATIONERY_CARD_STANDARD))
		edges.append({
			"from_id": subject_node_id,
			"to_id": n_id,
			"label": _relation_token(rel_code),
			"style": "DOUBLE",
			"directed": false
		})

	# 4. Children & Grandchildren (Tier 2 / Tier 3)
	for i in range(children.size()):
		var entry: Dictionary = children[i]
		var rel_code: String = str(entry.get("relation_code", "CHILD")).to_upper()
		var tier_val: int = 3 if rel_code in ["GRANDSON", "GRANDDAUGHTER"] else 2
		var n_id: String = "CHD:%d:%d" % [int(entry.get("resident_id", 0)), i]
		nodes.append(_build_relative_node(n_id, entry, tier_val, i, STATIONERY_CARD_STANDARD))
		edges.append({
			"from_id": subject_node_id,
			"to_id": n_id,
			"label": _relation_token(rel_code),
			"style": "SOLID",
			"directed": true
		})

	# 5. Extended Kin (Tier 2, ordered after Children, compact stationery + dashed connector)
	for i in range(extended_kin.size()):
		var entry: Dictionary = extended_kin[i]
		var rel_code: String = str(entry.get("relation_code", "EXTENDED_FAMILY")).to_upper()
		var n_id: String = "EXT:%d:%d" % [int(entry.get("resident_id", 0)), i]
		nodes.append(_build_relative_node(n_id, entry, 2, 200 + i, STATIONERY_CARD_COMPACT))
		edges.append({
			"from_id": subject_node_id,
			"to_id": n_id,
			"label": _relation_token(rel_code),
			"style": "DASHED",
			"directed": false
		})

	return {
		"title": subtitle,
		"layout_mode": "HIERARCHY_TOP_DOWN",
		"editable": false,
		"allow_drag": true,
		"nodes": nodes,
		"edges": edges
	}

## Converts a recursive HierarchyTreeProjector root node into a NodeBoardCanvas snapshot
static func from_hierarchy_tree(root_node: Dictionary, title: String = "") -> Dictionary:
	assert(root_node is Dictionary, "FATAL: [FamilyTreeGraphBuilder] root_node must be a Dictionary.")

	var nodes: Array[Dictionary] = []
	var edges: Array[Dictionary] = []
	var order_counter: Dictionary = {} # depth -> int

	if not root_node.is_empty():
		_collect_hierarchy_recursive(root_node, "", 0, nodes, edges, order_counter)

	return {
		"title": title,
		"layout_mode": "HIERARCHY_TOP_DOWN",
		"editable": false,
		"allow_drag": true,
		"nodes": nodes,
		"edges": edges
	}

static func _collect_hierarchy_recursive(
	node_dict: Dictionary,
	parent_id: String,
	depth: int,
	nodes_out: Array[Dictionary],
	edges_out: Array[Dictionary],
	order_counter: Dictionary
) -> void:
	var n_id: String = str(node_dict.get("node_id", "")).strip_edges()
	if n_id.is_empty():
		return

	var next_order: int = int(order_counter.get(depth, 0))
	order_counter[depth] = next_order + 1

	var node_type: String = str(node_dict.get("node_type", "KNOWN")).to_upper()
	var is_compact: bool = node_type in ["TBC_BRIDGE", "TBC_LEAF"]
	nodes_out.append({
		"id": n_id,
		"title": str(node_dict.get("label_text", n_id)),
		"subtitle": str(node_dict.get("sublabel_text", "")),
		"badge_token": str(node_dict.get("badge_token", "")),
		"stationery_definition_path": STATIONERY_CARD_COMPACT if is_compact else STATIONERY_CARD_STANDARD,
		"status": "SUBJECT" if depth == 0 else node_type,
		"tier": depth,
		"order": next_order,
		"meta": {
			"entity_scope": str(node_dict.get("entity_scope", "")),
			"entity_id": str(node_dict.get("entity_id", "")),
			"detail_route": str(node_dict.get("detail_route", "")),
			"drillable": bool(node_dict.get("drillable", false))
		}
	})

	if not parent_id.is_empty():
		var is_uncertain: bool = node_type in ["STALE", "TBC_BRIDGE", "TBC_LEAF"]
		edges_out.append({
			"from_id": parent_id,
			"to_id": n_id,
			"label": "",
			"style": "DASHED" if is_uncertain else "SOLID",
			"directed": true
		})

	var children: Array = node_dict.get("children", [])
	for child_raw in children:
		if child_raw is Dictionary:
			_collect_hierarchy_recursive(child_raw as Dictionary, n_id, depth + 1, nodes_out, edges_out, order_counter)

static func _build_relative_node(
	node_id: String,
	entry: Dictionary,
	tier: int,
	order_idx: int,
	stationery_path: String
) -> Dictionary:
	var res_id: int = int(entry.get("resident_id", 0))
	var estab_id: int = int(entry.get("establishment_id", 0))
	var rel_code: String = str(entry.get("relation_code", "")).to_upper()
	var is_deceased: bool = (res_id <= 0)

	return {
		"id": node_id,
		"title": str(entry.get("name", "")),
		"subtitle": str(entry.get("summary_line", "")),
		"badge_token": _relation_token(rel_code),
		"stationery_definition_path": stationery_path,
		"status": "STALE" if is_deceased else "KNOWN",
		"tier": tier,
		"order": order_idx,
		"meta": {
			"resident_id": res_id,
			"establishment_id": estab_id,
			"relation_code": rel_code,
			"is_subject": false
		}
	}

static func _relation_token(rel_code: String) -> String:
	if rel_code.is_empty():
		return ""
	return "UI_RELATIONSHIP_TYPE_%s" % rel_code