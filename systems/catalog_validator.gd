# res://systems/catalog_validator.gd
class_name CatalogValidator
extends RefCounted

const FileSystemCrawlerScript = preload("res://systems/file_system_crawler.gd")
const ImpactCalculatorScript = preload("res://systems/impacts/impact_calculator.gd")
const COMMODITIES_ROOT = "res://data_modules/core/commodities/"
const MANIFEST_MGR = preload("res://systems/scenario_manifest_manager.gd")

## Returns supported impact calculation models directly from ImpactCalculator (single source of truth)
static func get_discovered_models() -> Array:
	assert(ImpactCalculatorScript != null,
		"FATAL: [CatalogValidator] ImpactCalculator script unavailable.")
	var models: Array[String] = ImpactCalculatorScript.get_supported_models()
	assert(not models.is_empty(),
		"FATAL: [CatalogValidator] ImpactCalculator returned no supported models.")
	var out: Array = []
	for m in models:
		out.append(m)
	return out

## Dynamically discovers valid categories across core and active flavour module chains
static func get_discovered_categories(root_path: String = "") -> Array:
	var roots_to_scan: Array[String] = []
	if not root_path.strip_edges().is_empty():
		roots_to_scan.append(root_path)
	else:
		for mod_slug in MANIFEST_MGR.get_active_module_chain():
			var mod_comm_root: String = "res://data_modules/%s/commodities/" % mod_slug
			if mod_slug == "core":
				assert(DirAccess.dir_exists_absolute(mod_comm_root),
					"FATAL: [CatalogValidator] Core commodities directory missing on disk: %s" % mod_comm_root)
				roots_to_scan.append(mod_comm_root)
			elif DirAccess.dir_exists_absolute(mod_comm_root):
				roots_to_scan.append(mod_comm_root)

	var categories: Array = []
	for scan_root in roots_to_scan:
		var dir = DirAccess.open(scan_root)
		assert(dir != null, "FATAL: [CatalogValidator] Failed opening commodities directory: %s" % scan_root)

		dir.list_dir_begin()
		var entry_name = dir.get_next()
		while entry_name != "":
			if dir.current_is_dir() and not entry_name.begins_with("."):
				var raw_upper: String = entry_name.to_upper()
				var cat_token: String = raw_upper
				if cat_token.ends_with("S"):
					cat_token = cat_token.left(cat_token.length() - 1)
				if not categories.has(cat_token):
					categories.append(cat_token)
				if not categories.has(raw_upper):
					categories.append(raw_upper)
			entry_name = dir.get_next()
		dir.list_dir_end()

	return categories

## Resolves canonical demand_drivers and legality_classes from the registered 'demand_rules' module
static func _get_valid_demand_rules() -> Dictionary:
	assert(MANIFEST_MGR.has_module("demand_rules"),
		"FATAL: [CatalogValidator] Active scenario manifest missing mandatory 'demand_rules' module.")
	var cfg: Dictionary = MANIFEST_MGR.load_module("demand_rules")
	var drivers_dict: Dictionary = cfg.get("demand_drivers", {})
	var legalities: Array = cfg.get("legality_classes", [])
	assert(not drivers_dict.is_empty() and not legalities.is_empty(),
		"FATAL: [CatalogValidator] 'demand_rules' module missing 'demand_drivers' or 'legality_classes'.")
	var driver_keys: Array[String] = []
	for k in drivers_dict.keys():
		driver_keys.append(str(k).strip_edges().to_upper())
	var legality_keys: Array[String] = []
	for l in legalities:
		legality_keys.append(str(l).strip_edges().to_upper())
	return {
		"drivers": driver_keys,
		"legalities": legality_keys
	}

## Resolves canonical VAT tax_class keys from the registered 'fiscal_regimes' module
static func _get_valid_tax_classes() -> Array[String]:
	assert(MANIFEST_MGR.has_module("fiscal_regimes"),
		"FATAL: [CatalogValidator] Active scenario manifest missing mandatory 'fiscal_regimes' module.")
	var cfg: Dictionary = MANIFEST_MGR.load_module("fiscal_regimes")
	var rates: Dictionary = cfg.get("defaults", {}).get("vat", {}).get("rates", {})
	assert(not rates.is_empty(),
		"FATAL: [CatalogValidator] 'fiscal_regimes' module missing 'defaults.vat.rates'.")
	var tax_keys: Array[String] = []
	for k in rates.keys():
		tax_keys.append(str(k).strip_edges().to_upper())
	return tax_keys

# =============================================================================
# 1. COMMODITY & RECIPE VALIDATOR
# =============================================================================

## Runs an end-to-end integrity audit across commodities, recipes, and verbs
static func validate_catalogs(world_state: Dictionary, write_to_disk: bool = true) -> Dictionary:
	var commodities: Dictionary = world_state.get("commodity_registry", {})
	var recipes: Dictionary = world_state.get("recipe_registry", {})
	var valid_categories: Array = get_discovered_categories()
	var valid_models: Array = get_discovered_models()
	var demand_rules_meta: Dictionary = _get_valid_demand_rules()
	var valid_drivers: Array[String] = demand_rules_meta["drivers"]
	var valid_legalities: Array[String] = demand_rules_meta["legalities"]
	var valid_tax_classes: Array[String] = _get_valid_tax_classes()

	var report: Dictionary = {
		"timestamp": Time.get_datetime_string_from_system(),
		"is_clean": true,
		"errors": [],
		"warnings": [],
		"commodity_count": commodities.size(),
		"recipe_count": recipes.size(),
		"raw_commodity_count": commodities.size(),
		"sanitized_commodity_count": commodities.size(),
		"raw_recipe_count": recipes.size(),
		"sanitized_recipe_count": recipes.size(),
		"discovered_categories": valid_categories,
		"discovered_models": valid_models
	}

	# -------------------------------------------------------------
	# 1. COMMODITY INTEGRITY AUDIT
	# -------------------------------------------------------------
	for item_id in commodities.keys():
		var item = commodities[item_id]
		if not item is Dictionary:
			report["errors"].append("Commodity '%s' is not a Dictionary." % item_id)
			report["is_clean"] = false
			continue

		# Category check against discovered directory tokens
		var cat: String = item.get("category", "").to_upper()
		if not valid_categories.has(cat):
			report["errors"].append("Commodity '%s' has unrecognised category '%s' (not found on disk)" % [item_id, cat])
			report["is_clean"] = false

		# Fiscal tax_class check against fiscal_regimes defaults.vat.rates
		if item.has("tax_class"):
			var tax_cls: String = str(item["tax_class"]).strip_edges().to_upper()
			if not valid_tax_classes.has(tax_cls):
				report["errors"].append("Commodity '%s' has invalid tax_class '%s' (allowed: %s)." % [item_id, tax_cls, str(valid_tax_classes)])
				report["is_clean"] = false

		# Demand profile integrity check against demand_rules module
		if item.has("demand_profile") and item["demand_profile"] is Dictionary:
			var dp: Dictionary = item["demand_profile"]
			var driver: String = str(dp.get("primary_driver", "")).strip_edges().to_upper()
			if not valid_drivers.has(driver):
				report["errors"].append("Commodity '%s' has unrecognised demand_profile.primary_driver '%s' (allowed: %s)." % [item_id, driver, str(valid_drivers)])
				report["is_clean"] = false
			var leg: String = str(dp.get("legality", "LEGAL")).strip_edges().to_upper()
			if not valid_legalities.has(leg):
				report["errors"].append("Commodity '%s' has invalid demand_profile.legality '%s' (allowed: %s)." % [item_id, leg, str(valid_legalities)])
				report["is_clean"] = false

		# Base cost check (warning only if present and non-positive)
		if item.has("base_cost") and float(item["base_cost"]) <= 0.0:
			report["warnings"].append("Commodity '%s' has zero or negative base_cost." % item_id)

		# Impact activations check against discovered models
		var activations = item.get("impact_activations", {})
		if activations is Dictionary:
			for verb_key in activations.keys():
				var act_list = activations[verb_key]
				if act_list is Array:
					for impact in act_list:
						if impact is Dictionary:
							var model: String = impact.get("model", "")
							if not valid_models.has(model):
								report["errors"].append("Commodity '%s' [%s] references unsupported model: '%s'" % [item_id, verb_key, model])
								report["is_clean"] = false

	# -------------------------------------------------------------
	# 2. RECIPE INTEGRITY AUDIT
	# -------------------------------------------------------------
	for recipe_id in recipes.keys():
		var recipe = recipes[recipe_id]
		if not recipe is Dictionary:
			report["errors"].append("Recipe '%s' is not a Dictionary." % recipe_id)
			report["is_clean"] = false
			continue

		var output_item: String = recipe.get("output_item", "")
		if output_item == "":
			report["errors"].append("Recipe '%s' defines no output_item." % recipe_id)
			report["is_clean"] = false
		elif not commodities.has(output_item):
			report["errors"].append("Recipe '%s' outputs '%s', which does not exist in commodity_registry!" % [recipe_id, output_item])
			report["is_clean"] = false

		if float(recipe.get("output_yield_units", 0.0)) <= 0.0:
			report["errors"].append("Recipe '%s' has zero or negative output_yield_units." % recipe_id)
			report["is_clean"] = false

		var inputs = recipe.get("inputs", {})
		if not inputs is Dictionary or inputs.is_empty():
			report["warnings"].append("Recipe '%s' defines no inputs." % recipe_id)
		else:
			for ing_id in inputs.keys():
				if not commodities.has(ing_id):
					report["errors"].append("Recipe '%s' requires input ingredient '%s', which is NOT in commodity_registry!" % [recipe_id, ing_id])
					report["is_clean"] = false
				elif float(inputs[ing_id]) <= 0.0:
					report["errors"].append("Recipe '%s' requires zero or negative quantity for ingredient '%s'." % [recipe_id, ing_id])
					report["is_clean"] = false

	_print_summary(report)
	if write_to_disk:
		_write_log_to_disk(report)

	return report

## Sanitizes registry by stripping invalid entries
static func sanitize_and_audit(world_state: Dictionary, write_to_disk: bool = true) -> Dictionary:
	var raw_commodities: Dictionary = world_state.get("commodity_registry", {})
	var raw_recipes: Dictionary = world_state.get("recipe_registry", {})
	var valid_categories: Array = get_discovered_categories()
	var valid_models: Array = get_discovered_models()
	var demand_rules_meta: Dictionary = _get_valid_demand_rules()
	var valid_drivers: Array[String] = demand_rules_meta["drivers"]
	var valid_legalities: Array[String] = demand_rules_meta["legalities"]
	var valid_tax_classes: Array[String] = _get_valid_tax_classes()

	var valid_commodities: Dictionary = {}
	var valid_recipes: Dictionary = {}

	var report: Dictionary = {
		"timestamp": Time.get_datetime_string_from_system(),
		"is_clean": true,
		"errors": [],
		"warnings": [],
		"commodity_count": raw_commodities.size(),
		"recipe_count": raw_recipes.size(),
		"raw_commodity_count": raw_commodities.size(),
		"raw_recipe_count": raw_recipes.size(),
		"sanitized_commodity_count": 0,
		"sanitized_recipe_count": 0,
		"discovered_categories": valid_categories,
		"discovered_models": valid_models
	}

	# 1. Sanitize Commodities
	for item_id in raw_commodities.keys():
		var item = raw_commodities[item_id]
		var is_valid = true

		var cat: String = item.get("category", "").to_upper()
		if not valid_categories.has(cat):
			report["errors"].append("Commodity '%s' omitted: category '%s' not found on disk." % [item_id, cat])
			is_valid = false

		if item.has("tax_class"):
			var tax_cls: String = str(item["tax_class"]).strip_edges().to_upper()
			if not valid_tax_classes.has(tax_cls):
				report["errors"].append("Commodity '%s' omitted: invalid tax_class '%s'." % [item_id, tax_cls])
				is_valid = false

		if item.has("demand_profile") and item["demand_profile"] is Dictionary:
			var dp: Dictionary = item["demand_profile"]
			var driver: String = str(dp.get("primary_driver", "")).strip_edges().to_upper()
			if not valid_drivers.has(driver):
				report["errors"].append("Commodity '%s' omitted: invalid demand_profile.primary_driver '%s'." % [item_id, driver])
				is_valid = false
			var leg: String = str(dp.get("legality", "LEGAL")).strip_edges().to_upper()
			if not valid_legalities.has(leg):
				report["errors"].append("Commodity '%s' omitted: invalid demand_profile.legality '%s'." % [item_id, leg])
				is_valid = false

		var activations = item.get("impact_activations", {})
		if activations is Dictionary:
			for verb_key in activations.keys():
				var act_list = activations[verb_key]
				if act_list is Array:
					for impact in act_list:
						if impact is Dictionary:
							var model: String = impact.get("model", "")
							if not valid_models.has(model):
								report["errors"].append("Commodity '%s' omitted: unsupported model '%s'" % [item_id, model])
								is_valid = false

		if is_valid:
			valid_commodities[item_id] = item
		else:
			report["is_clean"] = false

	# 2. Sanitize Recipes
	for recipe_id in raw_recipes.keys():
		var recipe = raw_recipes[recipe_id]
		var is_valid = true

		var output_item: String = recipe.get("output_item", "")
		if output_item == "" or not valid_commodities.has(output_item):
			report["errors"].append("Recipe '%s' omitted: output '%s' not in valid commodities." % [recipe_id, output_item])
			is_valid = false

		if float(recipe.get("output_yield_units", 0.0)) <= 0.0:
			report["errors"].append("Recipe '%s' omitted: non-positive yield." % recipe_id)
			is_valid = false

		var inputs = recipe.get("inputs", {})
		if not inputs is Dictionary or inputs.is_empty():
			report["warnings"].append("Recipe '%s' has no inputs." % recipe_id)
		else:
			for ing_id in inputs.keys():
				if not valid_commodities.has(ing_id):
					report["errors"].append("Recipe '%s' omitted: input '%s' not in valid commodities." % [recipe_id, ing_id])
					is_valid = false
				elif float(inputs[ing_id]) <= 0.0:
					report["errors"].append("Recipe '%s' omitted: non-positive quantity for '%s'." % [recipe_id, ing_id])
					is_valid = false

		if is_valid:
			valid_recipes[recipe_id] = recipe
		else:
			report["is_clean"] = false

	report["sanitized_commodity_count"] = valid_commodities.size()
	report["sanitized_recipe_count"] = valid_recipes.size()

	world_state["commodity_registry"] = valid_commodities
	world_state["recipe_registry"] = valid_recipes

	_print_summary(report)
	if write_to_disk:
		_write_log_to_disk(report)

	return report

static func _print_summary(report: Dictionary) -> void:
	SystemLogger.log_info("\n=======================================================")
	SystemLogger.log_info("       SYSTEM CATALOG AUDIT & SANITIZATION             ")
	SystemLogger.log_info("=======================================================")
	var raw_c = report.get("raw_commodity_count", report.get("commodity_count", 0))
	var san_c = report.get("sanitized_commodity_count", raw_c)
	var raw_r = report.get("raw_recipe_count", report.get("recipe_count", 0))
	var san_r = report.get("sanitized_recipe_count", raw_r)

	SystemLogger.log_info("  Discovered Categories: ", report.get("discovered_categories", []))
	SystemLogger.log_info("  Discovered Models:     ", report.get("discovered_models", []))
	SystemLogger.log_info("  Commodities: %d on disk  ->  %d surfaced to player" % [raw_c, san_c])
	SystemLogger.log_info("  Recipes:     %d on disk  ->  %d surfaced to player" % [raw_r, san_r])
	SystemLogger.log_info("  Status:      ", "100% CLEAN" if report["is_clean"] else "ISSUES DETECTED & ISOLATED")

	if not report["errors"].is_empty():
		SystemLogger.log_info("\n  [!] ISOLATED ITEMS (Hidden from player):")
		for err in report["errors"]:
			SystemLogger.log_info("    ⚠️  ", err)

	SystemLogger.log_info("=======================================================\n")

static func _write_log_to_disk(report: Dictionary) -> void:
	var file = FileAccess.open("user://catalog_audit.log", FileAccess.WRITE)
	assert(file != null, "FATAL: [CatalogValidator] Failed writing audit log to user://catalog_audit.log")
	var raw_c = report.get("raw_commodity_count", report.get("commodity_count", 0))
	var san_c = report.get("sanitized_commodity_count", raw_c)
	var raw_r = report.get("raw_recipe_count", report.get("recipe_count", 0))
	var san_r = report.get("sanitized_recipe_count", raw_r)

	file.store_line("CATALOG INTEGRITY AUDIT - " + report.get("timestamp", ""))
	file.store_line("Clean: " + str(report.get("is_clean", false)))
	file.store_line("Categories Found: " + str(report.get("discovered_categories", [])))
	file.store_line("Models Discovered: " + str(report.get("discovered_models", [])))
	file.store_line("Commodities Surfaced: %d / %d" % [san_c, raw_c])
	file.store_line("Recipes Surfaced: %d / %d" % [san_r, raw_r])
	file.store_line("\nISOLATED DEFECTS:")
	for err in report.get("errors", []):
		file.store_line("- " + err)
	file.close()

# =============================================================================
# 2. N-TIER HIERARCHY PROPERTY AUDITOR
# =============================================================================

## Audits all N-tier structures and traces property settings to their defining files
static func audit_hierarchy_properties(
	root_dir: String = COMMODITIES_ROOT,
	write_to_disk: bool = true
) -> Dictionary:
	assert(DirAccess.dir_exists_absolute(root_dir),
		"FATAL: [CatalogValidator] Hierarchy audit root directory missing: %s" % root_dir)

	var report: Dictionary = {
		"timestamp": Time.get_datetime_string_from_system(),
		"root_dir": root_dir,
		"total_files_scanned": 0,
		"unique_properties_discovered": [],
		"property_distribution": {},
		"directory_tree": {}
	}

	_audit_node_recursive(root_dir, [], report["directory_tree"], report)
	report["unique_properties_discovered"].sort()

	_print_hierarchy_property_summary(report)

	if write_to_disk:
		_write_hierarchy_log_to_disk(report)

	return report

static func _audit_node_recursive(
	current_path: String,
	parent_inherited_keys: Array,
	out_tree_node: Dictionary,
	report: Dictionary
) -> void:
	var dir = DirAccess.open(current_path)
	assert(dir != null, "FATAL: [CatalogValidator] Failed opening directory during hierarchy audit: %s" % current_path)

	var folder_name: String = current_path.get_file()
	if folder_name == "":
		folder_name = "ROOT"

	out_tree_node["folder"] = folder_name
	out_tree_node["path"] = current_path
	out_tree_node["files"] = {}
	out_tree_node["subfolders"] = {}

	var local_keys: Array = []
	var cumulative_keys: Array = parent_inherited_keys.duplicate()

	# 1. Scan JSON files in this directory tier
	dir.list_dir_begin()
	var file_name = dir.get_next()
	while file_name != "":
		var full_file_path = current_path.path_join(file_name)
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			var content: Dictionary = _read_json_file(full_file_path)
			report["total_files_scanned"] += 1
			var file_defined_keys = _extract_flattened_keys(content)

			# Identify which properties override ancestral settings
			var overrides = []
			for k in file_defined_keys:
				if parent_inherited_keys.has(k):
					overrides.append(k)
				if not local_keys.has(k):
					local_keys.append(k)
				if not cumulative_keys.has(k):
					cumulative_keys.append(k)
				if not report["unique_properties_discovered"].has(k):
					report["unique_properties_discovered"].append(k)

				if not report["property_distribution"].has(k):
					report["property_distribution"][k] = []
				report["property_distribution"][k].append(full_file_path)

			out_tree_node["files"][file_name] = {
				"keys": file_defined_keys,
				"overrides": overrides
			}
		file_name = dir.get_next()
	dir.list_dir_end()

	# 2. Recurse down subdirectories passing accumulated keys
	dir.list_dir_begin()
	var sub_entry = dir.get_next()
	while sub_entry != "":
		var sub_path = current_path.path_join(sub_entry)
		if dir.current_is_dir() and not sub_entry.begins_with("."):
			var child_node: Dictionary = {}
			out_tree_node["subfolders"][sub_entry] = child_node
			_audit_node_recursive(sub_path, cumulative_keys, child_node, report)
		sub_entry = dir.get_next()
	dir.list_dir_end()

## Flattens nested dictionary keys (e.g. decay_properties.shelf_life_ticks)
static func _extract_flattened_keys(data: Dictionary, prefix: String = "") -> Array:
	var keys: Array = []
	for k in data.keys():
		var full_key = (prefix + "." + str(k)) if prefix != "" else str(k)
		keys.append(full_key)
		if data[k] is Dictionary and k != "_meta":
			keys.append_array(_extract_flattened_keys(data[k], full_key))
	return keys

static func _read_json_file(file_path: String) -> Dictionary:
	return MANIFEST_MGR.load_json_file(file_path)

static func _print_hierarchy_property_summary(report: Dictionary) -> void:
	SystemLogger.log_info("\n=======================================================")
	SystemLogger.log_info("       N-TIER HIERARCHY PROPERTY AUDIT                 ")
	SystemLogger.log_info("=======================================================")
	SystemLogger.log_info("  Root Scanned:         ", report["root_dir"])
	SystemLogger.log_info("  Files Analyzed:       ", report["total_files_scanned"])
	SystemLogger.log_info("  Unique Properties:    ", report["unique_properties_discovered"].size())
	SystemLogger.log_info("\n  [PROPERTY CATALOG & DEFINITION SOURCES]")

	for prop in report["unique_properties_discovered"]:
		var sources: Array = report["property_distribution"].get(prop, [])
		SystemLogger.log_info("    • %-32s (Set in %d file%s)" % [prop, sources.size(), "s" if sources.size() != 1 else ""])
		for src in sources:
			var short_path = src.replace("res://data_modules/core/", "")
			SystemLogger.log_info("        └─ %s" % short_path)

	SystemLogger.log_info("\n  [TIER STRUCTURE TREE]")
	_print_tree_node_console(report["directory_tree"], 0)
	SystemLogger.log_info("=======================================================")

static func _print_tree_node_console(node: Dictionary, depth: int) -> void:
	var indent = "  ".repeat(depth)
	SystemLogger.log_info("%s📂 %s/" % [indent, node.get("folder", "")])

	var files: Dictionary = node.get("files", {})
	for f in files.keys():
		var f_info = files[f]
		var keys_count = f_info["keys"].size()
		var override_count = f_info["overrides"].size()
		var extra = ""
		if override_count > 0:
			extra = " [OVERRIDES: %s]" % ", ".join(f_info["overrides"])
		SystemLogger.log_info("%s   📄 %s -> %d properties%s" % [indent, f, keys_count, extra])

	var subfolders: Dictionary = node.get("subfolders", {})
	for sf in subfolders.keys():
		_print_tree_node_console(subfolders[sf], depth + 1)

static func _write_hierarchy_log_to_disk(report: Dictionary) -> void:
	var file = FileAccess.open("user://n_tier_hierarchy_audit.log", FileAccess.WRITE)
	assert(file != null, "FATAL: [CatalogValidator] Failed writing hierarchy log to user://n_tier_hierarchy_audit.log")

	file.store_line("N-TIER HIERARCHY AUDIT REPORT - " + report["timestamp"])
	file.store_line("Root: " + report["root_dir"])
	file.store_line("Total Files: " + str(report["total_files_scanned"]))
	file.store_line("Unique Properties: " + str(report["unique_properties_discovered"].size()))
	file.store_line("\n=======================================================")
	file.store_line("PROPERTY SETTINGS AND LOCATIONS")
	file.store_line("=======================================================")

	for prop in report["unique_properties_discovered"]:
		var sources: Array = report["property_distribution"].get(prop, [])
		file.store_line("\nPROPERTY: " + prop)
		for src in sources:
			file.store_line("  - " + src)

	file.close()

# =============================================================================
# 3. CODEBASE PROPERTY USAGE AUDITOR
# =============================================================================

## Cross-references defined catalog properties against actual codebase usage
static func audit_property_usage(
	catalogs_root: String = COMMODITIES_ROOT,
	code_scan_roots: Array = ["res://systems/", "res://scenes/", "res://data_modules/"],
	write_to_disk: bool = true
) -> Dictionary:
	# 1. First, discover all properties declared across the catalogs
	var catalog_audit = audit_hierarchy_properties(catalogs_root, false)
	var defined_properties: Array = catalog_audit["unique_properties_discovered"]

	var property_tokens: Dictionary = {}
	for p in defined_properties:
		var parts = p.split(".")
		var leaf_token = parts[-1]
		if leaf_token != "_meta":
			property_tokens[leaf_token] = p

	# 2. Gather all codebase script/scene/data text via FileSystemCrawler
	var code_files: Dictionary = {}
	for root_dir in code_scan_roots:
		_gather_source_files(root_dir, code_files)

	var usage_report: Dictionary = {
		"timestamp": Time.get_datetime_string_from_system(),
		"total_defined_properties": property_tokens.size(),
		"total_source_files_scanned": code_files.size(),
		"referenced_properties": {},
		"orphaned_properties": []
	}

	# 3. Search codebase for references to each property token
	for token in property_tokens.keys():
		var occurrences: Array = []

		var pattern_get = ".get(\"%s\"" % token
		var pattern_bracket = "[\"%s\"]" % token
		var pattern_brace = "{%s}" % token
		var pattern_json_key = "\"%s\":" % token

		for file_path in code_files.keys():
			if file_path.begins_with(catalogs_root):
				continue

			var lines: PackedStringArray = code_files[file_path]
			for i in range(lines.size()):
				var line_text = lines[i]
				if line_text.contains(pattern_get) or line_text.contains(pattern_bracket) or line_text.contains(pattern_brace) or line_text.contains(pattern_json_key):
					occurrences.append({
						"file": file_path,
						"line": i + 1,
						"snippet": line_text.strip_edges()
					})

		if not occurrences.is_empty():
			usage_report["referenced_properties"][token] = {
				"full_property_path": property_tokens[token],
				"defined_in": catalog_audit["property_distribution"].get(property_tokens[token], []),
				"references": occurrences
			}
		else:
			usage_report["orphaned_properties"].append({
				"token": token,
				"full_property_path": property_tokens[token],
				"defined_in": catalog_audit["property_distribution"].get(property_tokens[token], [])
			})

	_print_usage_audit_summary(usage_report)
	if write_to_disk:
		_write_usage_log_to_disk(usage_report)

	return usage_report

## Discovers and reads all source text files across N-tiers using FileSystemCrawler
static func _gather_source_files(path: String, out_files: Dictionary) -> void:
	assert(DirAccess.dir_exists_absolute(path),
		"FATAL: [CatalogValidator] Code scan directory missing: %s" % path)

	var all_files: Array[String] = FileSystemCrawlerScript.find_files_recursive(path, "", "")
	for full_path in all_files:
		if full_path.ends_with(".gd") or full_path.ends_with(".tscn") or full_path.ends_with(".json"):
			var file = FileAccess.open(full_path, FileAccess.READ)
			assert(file != null, "FATAL: [CatalogValidator] Failed opening source file: %s" % full_path)
			out_files[full_path] = file.get_as_text().split("\n")
			file.close()

static func _print_usage_audit_summary(report: Dictionary) -> void:
	SystemLogger.log_info("\n=======================================================")
	SystemLogger.log_info("       CATALOG PROPERTY USAGE & CODE REFERENCE AUDIT   ")
	SystemLogger.log_info("=======================================================")
	SystemLogger.log_info("  Source Files Scanned:       ", report["total_source_files_scanned"])
	SystemLogger.log_info("  Total Properties Defined:   ", report["total_defined_properties"])
	SystemLogger.log_info("  Actively Consumed:          ", report["referenced_properties"].size())
	SystemLogger.log_info("  Orphaned / Unused:          ", report["orphaned_properties"].size())

	if not report["referenced_properties"].is_empty():
		SystemLogger.log_info("\n  [ACTIVE CONSUMPTION TRACE]")
		for token in report["referenced_properties"].keys():
			var info = report["referenced_properties"][token]
			SystemLogger.log_info("    • %s  (Referenced in %d locations)" % [token, info["references"].size()])
			for ref in info["references"]:
				SystemLogger.log_info("        └─ %s:%d -> %s" % [ref["file"].replace("res://", ""), ref["line"], ref["snippet"]])

	if not report["orphaned_properties"].is_empty():
		SystemLogger.log_info("\n  ⚠️  [ORPHANED / UNUSED PROPERTIES (Never read in code or UI)]:")
		for orphan in report["orphaned_properties"]:
			SystemLogger.log_info("    ❌ %-25s Defined in: %s" % [orphan["token"], orphan["defined_in"]])

	SystemLogger.log_info("=======================================================\n")

static func _write_usage_log_to_disk(report: Dictionary) -> void:
	var file = FileAccess.open("user://catalog_property_usage.log", FileAccess.WRITE)
	assert(file != null, "FATAL: [CatalogValidator] Failed writing property usage log to user://catalog_property_usage.log")

	file.store_line("CATALOG PROPERTY USAGE AUDIT - " + report["timestamp"])
	file.store_line("Files Scanned: " + str(report["total_source_files_scanned"]))
	file.store_line("Referenced: " + str(report["referenced_properties"].size()))
	file.store_line("Orphaned: " + str(report["orphaned_properties"].size()))

	file.store_line("\n--- ACTIVE CODE REFERENCES ---")
	for token in report["referenced_properties"].keys():
		var info = report["referenced_properties"][token]
		file.store_line("\nPROPERTY: " + token + " (" + info["full_property_path"] + ")")
		for ref in info["references"]:
			file.store_line("  - %s:%d | %s" % [ref["file"], ref["line"], ref["snippet"]])

	file.store_line("\n--- ORPHANED / UNREFERENCED PROPERTIES ---")
	for orphan in report["orphaned_properties"]:
		file.store_line("UNUSED: " + orphan["token"] + " | Defined in: " + str(orphan["defined_in"]))

	file.close()

# =============================================================================
# 4. SOCIETY & MANIFEST CROSS-REFERENCE AUDITOR
# =============================================================================

## Audits all inter-manifest relationships (jobs, labels, archetypes, tenancies, education)
static func validate_society_manifests() -> Dictionary:
	var report: Dictionary = {
		"timestamp": Time.get_datetime_string_from_system(),
		"is_clean": true,
		"errors": [],
		"warnings": [],
		"jobs_scanned": 0,
		"archetypes_scanned": 0,
		"tenancies_scanned": 0,
		"labels_scanned": 0
	}

	# 1. Harvest Core + Active Flavour System Labels via active module chain
	var labels_dict: Dictionary = {} # domain -> Set of codes
	if not MANIFEST_MGR.has_module("db_labels"):
		report["errors"].append("Scenario manifest missing 'db_labels' module declaration!")
		report["is_clean"] = false
		return report

	var db_labels_path: String = MANIFEST_MGR.get_module_path("db_labels").strip_edges()
	var labels_filename: String = db_labels_path.get_file()
	var label_files: Array[String] = MANIFEST_MGR.resolve_layered_paths("localization".path_join(labels_filename))
	if not label_files.has(db_labels_path):
		label_files.push_front(db_labels_path)

	assert(not label_files.is_empty(),
		"FATAL: [CatalogValidator] No db_labels files resolved across active module chain.")

	for lbl_path in label_files:
		assert(FileAccess.file_exists(lbl_path),
			"FATAL: [CatalogValidator] Missing labels file at: %s" % lbl_path)
		var raw_labels = MANIFEST_MGR.load_json_file(lbl_path)
		for entry in raw_labels.get("labels", []):
			var d: String = str(entry.get("domain", "")).to_upper()
			var c: String = str(entry.get("code", "")).to_upper()
			if d.is_empty() or c.is_empty():
				continue
			if not labels_dict.has(d):
				labels_dict[d] = {}
			if not labels_dict[d].has(c):
				labels_dict[d][c] = true
				report["labels_scanned"] += 1

	var has_label := func(domain: String, code: String) -> bool:
		return labels_dict.has(domain.to_upper()) and labels_dict[domain.to_upper()].has(code.to_upper())

	# 2. Audit Job Definitions
	var job_defs: Dictionary = {}
	if MANIFEST_MGR.has_module("job_definitions"):
		var raw_jobs = MANIFEST_MGR.load_module("job_definitions")
		job_defs = raw_jobs.get("roles", {})
		report["jobs_scanned"] = job_defs.size()

		for job_code in job_defs.keys():
			var job: Dictionary = job_defs[job_code]

			if not has_label.call("ROLE_TITLE", job_code):
				report["errors"].append("job_definitions role '%s' is missing from db_labels under 'ROLE_TITLE'!" % job_code)
				report["is_clean"] = false

			var c_cls: String = str(job.get("contract_class", "FORMAL_LEGAL"))
			if not has_label.call("CONTRACT_CLASS", c_cls):
				report["errors"].append("job_definitions role '%s' references unknown CONTRACT_CLASS '%s'!" % [job_code, c_cls])
				report["is_clean"] = false

			var edu: String = str(job.get("education_required", "EDUCATION_LEVEL_1"))
			if not has_label.call("EDUCATION_LEVEL", edu):
				report["errors"].append("job_definitions role '%s' references unknown EDUCATION_LEVEL '%s'!" % [job_code, edu])
				report["is_clean"] = false

			if job.has("hourly_rate_range"):
				var r: Array = job["hourly_rate_range"]
				if r.size() < 2 or float(r[0]) > float(r[1]) or float(r[0]) <= 0.0:
					report["errors"].append("job_definitions role '%s' has invalid hourly_rate_range %s!" % [job_code, str(r)])
					report["is_clean"] = false
	else:
		report["errors"].append("Scenario manifest missing 'job_definitions' module declaration!")
		report["is_clean"] = false

	# 3. Audit Archetypes against Job Definitions & System Labels
	if MANIFEST_MGR.has_module("archetypes"):
		var archetypes: Dictionary = MANIFEST_MGR.load_module("archetypes")
		for arch_key in archetypes.keys():
			if arch_key in ["_meta", "setup"]:
				continue
			report["archetypes_scanned"] += 1
			var arch: Dictionary = archetypes[arch_key]

			# Normalize housing profiles (can be Dictionary or Array of Dictionaries)
			var raw_housing = arch.get("housing_profile", {})
			var housing_list: Array = []
			if raw_housing is Dictionary and not raw_housing.is_empty():
				housing_list.append(raw_housing)
			elif raw_housing is Array:
				housing_list.append_array(raw_housing)

			for housing in housing_list:
				if housing is Dictionary:
					var res_type: String = str(housing.get("residence_type", "NONE"))
					if res_type != "NONE" and not has_label.call("RESIDENCE_TYPE", res_type):
						report["errors"].append("Archetype '%s' references unknown RESIDENCE_TYPE '%s'!" % [arch_key, res_type])
						report["is_clean"] = false

					var tenure: String = str(housing.get("tenure_type", "NONE"))
					if tenure != "NONE" and not has_label.call("TENURE_TYPE", tenure):
						report["errors"].append("Archetype '%s' references unknown TENURE_TYPE '%s'!" % [arch_key, tenure])
						report["is_clean"] = false

			if arch.has("institution_profile"):
				var inst: Dictionary = arch["institution_profile"]
				for slot in inst.get("staffing_roster", []):
					var j_id: String = str(slot.get("job_id", ""))
					if not job_defs.has(j_id):
						report["errors"].append("Archetype '%s' roster references unknown job_id '%s' (not in job_definitions.json)!" % [arch_key, j_id])
						report["is_clean"] = false

				var serves: String = str(inst.get("serves_role", ""))
				if not serves.is_empty() and not has_label.call("ROLE_TITLE", serves):
					report["warnings"].append("Archetype '%s' serves_role '%s' not explicitly in db_labels ROLE_TITLE." % [arch_key, serves])

	# 4. Audit Building Classes against Job Definitions
	if MANIFEST_MGR.has_module("building_classes"):
		var b_classes: Dictionary = MANIFEST_MGR.load_module("building_classes")
		for group_key in ["commercial_tenants", "industrial_tenants", "civic_tenants"]:
			var group: Dictionary = b_classes.get(group_key, {})
			for ten_key in group.keys():
				report["tenancies_scanned"] += 1
				var tenancy: Dictionary = group[ten_key]

				if not has_label.call("ESTABLISHMENT_CATEGORY", ten_key):
					report["warnings"].append("Building tenancy '%s' has no matching ESTABLISHMENT_CATEGORY in db_labels." % ten_key)

				for slot in tenancy.get("staffing_roster", []):
					var j_id: String = str(slot.get("job_id", ""))
					if not job_defs.has(j_id):
						report["errors"].append("Tenancy '%s' roster references unknown job_id '%s'!" % [ten_key, j_id])
						report["is_clean"] = false
	else:
		report["errors"].append("Scenario manifest missing 'building_classes' module declaration!")
		report["is_clean"] = false

	# 5. Audit Education Model in Demographics
	if MANIFEST_MGR.has_module("demographics"):
		var demo: Dictionary = MANIFEST_MGR.load_module("demographics")
		var edu_model: Dictionary = demo.get("education_attainment_model", {})
		for tier in edu_model.get("tiers", []):
			var code: String = str(tier.get("code", ""))
			if not has_label.call("EDUCATION_LEVEL", code):
				report["errors"].append("demographics education_attainment_model tier '%s' missing from db_labels!" % code)
				report["is_clean"] = false
	else:
		report["errors"].append("Scenario manifest missing 'demographics' module declaration!")
		report["is_clean"] = false

	_print_society_summary(report)
	return report

static func _print_society_summary(report: Dictionary) -> void:
	SystemLogger.log_info("\n=======================================================")
	SystemLogger.log_info("     SOCIETY MANIFEST & CROSS-REFERENCE AUDIT         ")
	SystemLogger.log_info("=======================================================")
	SystemLogger.log_info("  Labels Baseline Scanned: ", report["labels_scanned"])
	SystemLogger.log_info("  Job Definitions Scanned: ", report["jobs_scanned"])
	SystemLogger.log_info("  Archetypes Scanned:      ", report["archetypes_scanned"])
	SystemLogger.log_info("  Tenancies Scanned:       ", report["tenancies_scanned"])
	SystemLogger.log_info("  Integrity Status:        ", "100% CLEAN" if report["is_clean"] else "INTEGRITY DEFECTS FOUND")

	if not report["errors"].is_empty():
		SystemLogger.log_info("\n  [!] CRITICAL DEFECTS (%d):" % report["errors"].size())
		for err in report["errors"]:
			SystemLogger.log_info("    ❌ ", err)

	if not report["warnings"].is_empty():
		SystemLogger.log_info("\n  [*] WARNINGS (%d):" % report["warnings"].size())
		for warn in report["warnings"]:
			SystemLogger.log_info("    ⚠️  ", warn)

	SystemLogger.log_info("=======================================================\n")