# res://systems/taxonomy_harvester.gd
class_name TaxonomyHarvester
extends RefCounted

const MANIFEST_MANAGER = preload("res://systems/scenario_manifest_manager.gd")
const HARVESTER_SECTION := "taxonomy_harvester"

## Loads and validates [taxonomy_harvester] rules from core/business_rules.cfg (fail-loud).
static func load_harvester_rules() -> Dictionary:
	var cfg: ConfigFile = MANIFEST_MANAGER.get_business_rules_config()
	assert(cfg != null, "FATAL: [TaxonomyHarvester] Failed to load business_rules.cfg!")
	assert(cfg.has_section(HARVESTER_SECTION), "FATAL: [TaxonomyHarvester] Missing [%s] section in business_rules.cfg!" % HARVESTER_SECTION)

	var required_keys: Array[String] = [
		"excluded_modules",
		"static_core_domains",
		"map_domains",
		"suffix_domains",
		"scalar_fields",
		"array_fields",
		"scoped_fields",
		"bond_map_keys",
		"bond_map_domain",
		"bond_ignored_keys",
		"ignored_scalar_values"
	]
	for req_key in required_keys:
		assert(cfg.has_section_key(HARVESTER_SECTION, req_key), "FATAL: [TaxonomyHarvester] Missing key '%s' in [%s]!" % [req_key, HARVESTER_SECTION])

	var excluded_modules: Array[String] = []
	for raw_mod in cfg.get_value(HARVESTER_SECTION, "excluded_modules", []):
		var m_str: String = str(raw_mod).strip_edges()
		if not m_str.is_empty():
			excluded_modules.append(m_str)

	var static_core_domains: Array[String] = []
	for raw_dom in cfg.get_value(HARVESTER_SECTION, "static_core_domains", []):
		var d_str: String = str(raw_dom).strip_edges().to_upper()
		if not d_str.is_empty():
			static_core_domains.append(d_str)

	var map_domains: Dictionary = {}
	var raw_maps: Variant = cfg.get_value(HARVESTER_SECTION, "map_domains", {})
	assert(raw_maps is Dictionary, "FATAL: [TaxonomyHarvester] 'map_domains' must be a Dictionary!")
	for k in raw_maps.keys():
		map_domains[str(k).strip_edges().to_lower()] = str(raw_maps[k]).strip_edges().to_upper()

	var suffix_domains: Dictionary = {}
	var raw_suffixes: Variant = cfg.get_value(HARVESTER_SECTION, "suffix_domains", {})
	assert(raw_suffixes is Dictionary, "FATAL: [TaxonomyHarvester] 'suffix_domains' must be a Dictionary!")
	for k in raw_suffixes.keys():
		suffix_domains[str(k).strip_edges().to_lower()] = str(raw_suffixes[k]).strip_edges().to_upper()

	var scalar_fields: Dictionary = {}
	var raw_scalars: Variant = cfg.get_value(HARVESTER_SECTION, "scalar_fields", {})
	assert(raw_scalars is Dictionary, "FATAL: [TaxonomyHarvester] 'scalar_fields' must be a Dictionary!")
	for k in raw_scalars.keys():
		scalar_fields[str(k).strip_edges()] = str(raw_scalars[k]).strip_edges().to_upper()

	var array_fields: Dictionary = {}
	var raw_arrays: Variant = cfg.get_value(HARVESTER_SECTION, "array_fields", {})
	assert(raw_arrays is Dictionary, "FATAL: [TaxonomyHarvester] 'array_fields' must be a Dictionary!")
	for k in raw_arrays.keys():
		array_fields[str(k).strip_edges()] = str(raw_arrays[k]).strip_edges().to_upper()

	var scoped_fields: Dictionary = {}
	var raw_scoped: Variant = cfg.get_value(HARVESTER_SECTION, "scoped_fields", {})
	assert(raw_scoped is Dictionary, "FATAL: [TaxonomyHarvester] 'scoped_fields' must be a Dictionary!")
	for parent_k in raw_scoped.keys():
		var sub_map: Variant = raw_scoped[parent_k]
		if sub_map is Dictionary:
			var norm_sub: Dictionary = {}
			for fld_k in sub_map.keys():
				norm_sub[str(fld_k).strip_edges()] = str(sub_map[fld_k]).strip_edges().to_upper()
			scoped_fields[str(parent_k).strip_edges().to_lower()] = norm_sub

	var bond_map_keys: Array[String] = []
	for raw_bk in cfg.get_value(HARVESTER_SECTION, "bond_map_keys", []):
		var bk_str: String = str(raw_bk).strip_edges().to_lower()
		if not bk_str.is_empty():
			bond_map_keys.append(bk_str)

	var bond_ignored_keys: Array[String] = []
	for raw_ik in cfg.get_value(HARVESTER_SECTION, "bond_ignored_keys", []):
		var ik_str: String = str(raw_ik).strip_edges().to_lower()
		if not ik_str.is_empty():
			bond_ignored_keys.append(ik_str)

	var ignored_scalar_values: Array[String] = []
	for raw_iv in cfg.get_value(HARVESTER_SECTION, "ignored_scalar_values", []):
		var iv_str: String = str(raw_iv).strip_edges().to_upper()
		if not iv_str.is_empty():
			ignored_scalar_values.append(iv_str)

	return {
		"excluded_modules": excluded_modules,
		"static_core_domains": static_core_domains,
		"map_domains": map_domains,
		"suffix_domains": suffix_domains,
		"scalar_fields": scalar_fields,
		"array_fields": array_fields,
		"scoped_fields": scoped_fields,
		"bond_map_keys": bond_map_keys,
		"bond_map_domain": str(cfg.get_value(HARVESTER_SECTION, "bond_map_domain", "")).strip_edges().to_upper(),
		"bond_ignored_keys": bond_ignored_keys,
		"ignored_scalar_values": ignored_scalar_values
	}

## Harvests all domain taxonomies dynamically from every JSON module registered in the active manifest.
## Returns: Array[Dictionary] where each element is { "domain": String, "code": String, "title": String }
static func harvest_all_taxonomies() -> Array[Dictionary]:
	var rules: Dictionary = load_harvester_rules()
	var excluded_modules: Array[String] = rules["excluded_modules"]

	var harvested: Array[Dictionary] = []
	var seen_keys: Dictionary = {} # "DOMAIN:CODE" -> true

	var manifest: Dictionary = MANIFEST_MANAGER.get_manifest()
	var modules: Dictionary = manifest.get("modules", {})

	for mod_key_raw in modules.keys():
		var mod_key: String = str(mod_key_raw).strip_edges()
		if mod_key.is_empty() or excluded_modules.has(mod_key):
			continue

		var mod_path: String = str(modules[mod_key]).strip_edges()
		if not mod_path.to_lower().ends_with(".json"):
			continue

		var mod_data: Dictionary = MANIFEST_MANAGER.load_module(mod_key)
		_harvest_module_node(mod_data, "", rules, harvested, seen_keys)

	return harvested

static func _harvest_module_node(node: Variant, parent_key: String, rules: Dictionary, out_list: Array[Dictionary], seen: Dictionary) -> void:
	if node is Dictionary:
		var dict: Dictionary = node
		var norm_parent: String = parent_key.strip_edges().to_lower()
		var map_domains: Dictionary = rules["map_domains"]
		var suffix_domains: Dictionary = rules["suffix_domains"]
		var scalar_fields: Dictionary = rules["scalar_fields"]
		var array_fields: Dictionary = rules["array_fields"]
		var scoped_fields: Dictionary = rules["scoped_fields"]
		var bond_map_keys: Array[String] = rules["bond_map_keys"]
		var ignored_scalar_values: Array[String] = rules["ignored_scalar_values"]

		# 1. Self-describing inline "_label_domain" tag on any JSON dictionary map
		if dict.has("_label_domain") and dict["_label_domain"] is String:
			var inline_domain: String = str(dict["_label_domain"]).strip_edges().to_upper()
			if not inline_domain.is_empty():
				_harvest_map_keys(dict, inline_domain, out_list, seen)

		# 2. Exact parent-key map rule from [taxonomy_harvester].map_domains
		if map_domains.has(norm_parent):
			_harvest_map_keys(dict, str(map_domains[norm_parent]), out_list, seen)

		# 3. Parent-key suffix map rule from [taxonomy_harvester].suffix_domains (e.g. *_tenants)
		for suffix_str in suffix_domains.keys():
			if norm_parent.ends_with(str(suffix_str)):
				_harvest_map_keys(dict, str(suffix_domains[suffix_str]), out_list, seen)

		# 4. Relationship bond map extraction from [taxonomy_harvester].bond_map_keys
		if bond_map_keys.has(norm_parent):
			var bond_domain: String = str(rules["bond_map_domain"])
			var bond_ignored: Array[String] = rules["bond_ignored_keys"]
			for bond_key in dict.keys():
				var bond_def: Variant = dict[bond_key]
				if bond_def is Dictionary:
					for sub_key in bond_def.keys():
						if bond_ignored.has(str(sub_key).strip_edges().to_lower()):
							continue
						var rel_code: String = str(bond_def[sub_key]).strip_edges()
						if not rel_code.is_empty():
							_add_token(out_list, seen, bond_domain, rel_code, rel_code.capitalize().replace("_", " "))

		# 5. Globally unambiguous scalar fields from [taxonomy_harvester].scalar_fields
		for fld_key in scalar_fields.keys():
			if dict.has(fld_key) and dict[fld_key] is String:
				var val_code: String = str(dict[fld_key]).strip_edges()
				var val_upper: String = val_code.to_upper()
				if val_code.is_empty() or ignored_scalar_values.has(val_upper):
					continue
				var dom_name: String = str(scalar_fields[fld_key])
				var title_val: String = val_code.capitalize().replace("_", " ")
				_add_token(out_list, seen, dom_name, val_code, title_val)

		# 6. Array-of-strings fields from [taxonomy_harvester].array_fields
		for arr_key in array_fields.keys():
			if dict.has(arr_key) and dict[arr_key] is Array:
				var arr_dom: String = str(array_fields[arr_key])
				for item_val in dict[arr_key]:
					var item_code: String = str(item_val).strip_edges()
					if not item_code.is_empty() and not ignored_scalar_values.has(item_code.to_upper()):
						_add_token(out_list, seen, arr_dom, item_code, item_code.capitalize().replace("_", " "))

		# 7. Parent-scoped fields from [taxonomy_harvester].scoped_fields (checks direct scalar & child array dicts)
		if scoped_fields.has(norm_parent):
			var scope_map: Dictionary = scoped_fields[norm_parent]
			for s_fld in scope_map.keys():
				var s_dom: String = str(scope_map[s_fld])
				if dict.has(s_fld) and dict[s_fld] is String:
					var direct_code: String = str(dict[s_fld]).strip_edges()
					if not direct_code.is_empty() and not ignored_scalar_values.has(direct_code.to_upper()):
						_add_token(out_list, seen, s_dom, direct_code, direct_code.capitalize().replace("_", " "))
			for child_val in dict.values():
				if child_val is Array:
					for elem_dict in child_val:
						if elem_dict is Dictionary:
							for s_fld in scope_map.keys():
								if elem_dict.has(s_fld) and elem_dict[s_fld] is String:
									var elem_code: String = str(elem_dict[s_fld]).strip_edges()
									if not elem_code.is_empty() and not ignored_scalar_values.has(elem_code.to_upper()):
										_add_token(out_list, seen, str(scope_map[s_fld]), elem_code, elem_code.capitalize().replace("_", " "))

		# Recurse into child keys (skipping _* metadata keys)
		for child_key in dict.keys():
			var ck_str: String = str(child_key)
			if ck_str.begins_with("_"):
				continue
			_harvest_module_node(dict[child_key], ck_str, rules, out_list, seen)

	elif node is Array:
		for elem in node:
			_harvest_module_node(elem, parent_key, rules, out_list, seen)

static func _harvest_map_keys(dict: Dictionary, domain: String, out_list: Array[Dictionary], seen: Dictionary) -> void:
	for k in dict.keys():
		var code_str: String = str(k).strip_edges()
		if code_str.is_empty() or code_str.begins_with("_"):
			continue
		var entry: Variant = dict[k]
		var title_str: String = code_str.capitalize().replace("_", " ")
		if entry is Dictionary and entry.has("display_name"):
			var raw_title: String = str(entry["display_name"]).strip_edges()
			if not raw_title.is_empty():
				title_str = raw_title
		_add_token(out_list, seen, domain, code_str, title_str)

static func _add_token(out_list: Array[Dictionary], seen: Dictionary, domain: String, code: String, title: String) -> void:
	var d_clean := domain.strip_edges().to_upper()
	var c_clean := code.strip_edges().to_upper()
	if d_clean.is_empty() or c_clean.is_empty():
		return

	var signature := "%s:%s" % [d_clean, c_clean]
	if seen.has(signature):
		return

	seen[signature] = true
	out_list.append({
		"domain": d_clean,
		"code": c_clean,
		"title": title
	})