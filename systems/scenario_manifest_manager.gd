# res://systems/scenario_manifest_manager.gd
class_name ScenarioManifestManager
extends RefCounted

const BUSINESS_RULES_PATH := "res://data_modules/core/business_rules.cfg"
const DATA_MODULES_ROOT := "res://data_modules/"
const ERA_MANIFEST_FILENAME := "era_manifest.json"
const FLAVOUR_MANIFEST_FILENAME := "flavour_manifest.json"
const ERA_RULES_FILENAME := "era_rules.cfg"
const FLAVOUR_RULES_FILENAME := "flavour_rules.cfg"
const VALID_MEMORY_TIERS: Array[String] = ["FINE_IN_MEMORY", "ACTIVE_KEY_ONLY", "SQLITE_BACKGROUND"]
const OVERRIDABLE_MANIFEST_KEYS: Array[String] = [
	"jurisdiction",
	"ui_shells",
	"market_rules",
	"inbox_rules"
]

static var _cached_manifest: Dictionary = {}
static var _cached_modules: Dictionary = {} # "module_key" -> parsed Dictionary
static var _active_manifest_path: String = ""
static var _active_era: String = ""
static var _active_flavour: String = ""
static var _active_flavours: Array[String] = [] # Canonical ordered non-core chain: [era, flavour]
static var _flavour_overlays: Dictionary = {} # "module_key" -> Array[String] of overlay paths
static var _cached_business_rules: ConfigFile = null
static var _cached_memory_priorities: Dictionary = {}

static func _resolve_default_layer(key: String) -> String:
	assert(FileAccess.file_exists(BUSINESS_RULES_PATH),
		"FATAL: [ScenarioManifestManager] business_rules.cfg missing at: %s" % BUSINESS_RULES_PATH)
	var cfg := ConfigFile.new()
	var err: int = cfg.load(BUSINESS_RULES_PATH)
	assert(err == OK,
		"FATAL: [ScenarioManifestManager] Failed to parse %s (Error code: %d)" % [BUSINESS_RULES_PATH, err])
	var raw_val: String = str(cfg.get_value("society", key, "")).strip_edges().to_lower()
	if raw_val == "core":
		return ""
	return raw_val

## Explicitly sets the active era (optional; empty = default_era from business_rules.cfg or CORE) and flavour (optional) in strict core -> era -> flavour order
static func set_active_layers(era_slug: String = "", flavour_slug: String = "") -> void:
	var norm_era: String = era_slug.strip_edges().to_lower()
	var norm_flavour: String = flavour_slug.strip_edges().to_lower()
	if norm_era == "core":
		norm_era = ""
	if norm_flavour == "core":
		norm_flavour = ""
	if norm_era.is_empty():
		norm_era = _resolve_default_layer("default_era")
	if norm_flavour.is_empty():
		norm_flavour = _resolve_default_layer("default_flavour")

	if not norm_era.is_empty():
		var era_dir: String = DATA_MODULES_ROOT.path_join(norm_era)
		assert(DirAccess.dir_exists_absolute(era_dir),
			"FATAL: [ScenarioManifestManager] Active era directory does not exist on disk: %s" % era_dir)
		var era_manifest: String = era_dir.path_join(ERA_MANIFEST_FILENAME)
		assert(FileAccess.file_exists(era_manifest),
			"FATAL: [ScenarioManifestManager] Active era '%s' missing mandatory %s at: %s" % [
				norm_era, ERA_MANIFEST_FILENAME, era_manifest
			])

	if not norm_flavour.is_empty():
		var flavour_dir: String = DATA_MODULES_ROOT.path_join(norm_flavour)
		assert(DirAccess.dir_exists_absolute(flavour_dir),
			"FATAL: [ScenarioManifestManager] Active flavour directory does not exist on disk: %s" % flavour_dir)
		var flavour_manifest: String = flavour_dir.path_join(FLAVOUR_MANIFEST_FILENAME)
		assert(FileAccess.file_exists(flavour_manifest),
			"FATAL: [ScenarioManifestManager] Active flavour '%s' missing mandatory %s at: %s" % [
				norm_flavour, FLAVOUR_MANIFEST_FILENAME, flavour_manifest
			])

	assert(norm_era.is_empty() or norm_era != norm_flavour,
		"FATAL: [ScenarioManifestManager] Era and flavour cannot share the same slug: '%s'." % norm_era)

	var ordered: Array[String] = []
	if not norm_era.is_empty():
		ordered.append(norm_era)
	if not norm_flavour.is_empty():
		ordered.append(norm_flavour)

	if norm_era == _active_era and norm_flavour == _active_flavour and not _cached_manifest.is_empty():
		return

	_active_era = norm_era
	_active_flavour = norm_flavour
	_active_flavours = ordered
	_invalidate_runtime_caches()

## Sets active non-core module slugs (at most 1 era + 1 flavour), classifies them by manifest file, and locks core -> era -> flavour order
static func set_active_flavours(flavours: Array) -> void:
	var resolved_era: String = ""
	var resolved_flavour: String = ""
	var seen: Array[String] = []

	for raw_f in flavours:
		var slug: String = str(raw_f).strip_edges().to_lower()
		if slug.is_empty() or slug == "core" or seen.has(slug):
			continue
		seen.append(slug)

		var mod_dir: String = DATA_MODULES_ROOT.path_join(slug)
		assert(DirAccess.dir_exists_absolute(mod_dir),
			"FATAL: [ScenarioManifestManager] Active module directory does not exist on disk: %s" % mod_dir)

		var has_era_manifest: bool = FileAccess.file_exists(mod_dir.path_join(ERA_MANIFEST_FILENAME))
		var has_flavour_manifest: bool = FileAccess.file_exists(mod_dir.path_join(FLAVOUR_MANIFEST_FILENAME))
		assert(has_era_manifest != has_flavour_manifest,
			"FATAL: [ScenarioManifestManager] Module '%s' must declare exactly one of '%s' or '%s' in: %s" % [
				slug, ERA_MANIFEST_FILENAME, FLAVOUR_MANIFEST_FILENAME, mod_dir
			])

		if has_era_manifest:
			assert(resolved_era.is_empty(),
				"FATAL: [ScenarioManifestManager] Multiple eras supplied ('%s' and '%s'). At most 1 era may be active." % [
					resolved_era, slug
				])
			resolved_era = slug
		else:
			assert(resolved_flavour.is_empty(),
				"FATAL: [ScenarioManifestManager] Multiple flavours supplied ('%s' and '%s'). At most 1 flavour may be active." % [
					resolved_flavour, slug
				])
			resolved_flavour = slug

	set_active_layers(resolved_era, resolved_flavour)

static func _invalidate_runtime_caches() -> void:
	_active_manifest_path = ""
	_cached_manifest.clear()
	_cached_modules.clear()
	_flavour_overlays.clear()
	_cached_business_rules = null
	_cached_memory_priorities.clear()
	if DBManager.is_database_open():
		DBManager.populate_core_system_labels()

static func get_active_era() -> String:
	return _active_era

static func get_active_flavour() -> String:
	return _active_flavour

static func get_active_flavours() -> Array[String]:
	return _active_flavours.duplicate()

## Returns the ordered module chain: ["core"] followed by active era (if any) and active flavour (if any)
static func get_active_module_chain() -> Array[String]:
	var chain: Array[String] = ["core"]
	if not _active_era.is_empty():
		chain.append(_active_era)
	if not _active_flavour.is_empty():
		chain.append(_active_flavour)
	return chain

## Resolves all existing paths for a module-relative subpath across ["core"] + era + flavour in mount order
static func resolve_layered_paths(relative_subpath: String, require_core: bool = false) -> Array[String]:
	var clean_rel: String = relative_subpath.strip_edges()
	while clean_rel.begins_with("/"):
		clean_rel = clean_rel.substr(1)
	assert(not clean_rel.is_empty(), "FATAL: [ScenarioManifestManager] relative_subpath cannot be empty.")

	var resolved: Array[String] = []
	for layer_slug in get_active_module_chain():
		var candidate: String = DATA_MODULES_ROOT.path_join(layer_slug).path_join(clean_rel)
		var exists: bool = FileAccess.file_exists(candidate) or DirAccess.dir_exists_absolute(candidate)
		if layer_slug == "core" and require_core:
			assert(exists, "FATAL: [ScenarioManifestManager] Required core path missing on disk: %s" % candidate)
		if exists and not resolved.has(candidate):
			resolved.append(candidate)
	return resolved

## Loads core business_rules.cfg and overlays era_rules.cfg then flavour_rules.cfg in strict core -> era -> flavour order
static func get_business_rules_config() -> ConfigFile:
	if _cached_business_rules != null:
		return _cached_business_rules

	assert(FileAccess.file_exists(BUSINESS_RULES_PATH), "FATAL: business_rules.cfg missing at: %s" % BUSINESS_RULES_PATH)
	var merged := ConfigFile.new()
	var err: int = merged.load(BUSINESS_RULES_PATH)
	assert(err == OK, "FATAL: Failed to parse %s (Error code: %d)" % [BUSINESS_RULES_PATH, err])

	if not _active_era.is_empty():
		_merge_rules_overlay(merged, DATA_MODULES_ROOT.path_join(_active_era).path_join(ERA_RULES_FILENAME))
	if not _active_flavour.is_empty():
		_merge_rules_overlay(merged, DATA_MODULES_ROOT.path_join(_active_flavour).path_join(FLAVOUR_RULES_FILENAME))

	_cached_business_rules = merged
	return _cached_business_rules

static func _merge_rules_overlay(merged: ConfigFile, cfg_path: String) -> void:
	if not FileAccess.file_exists(cfg_path):
		return
	var overlay := ConfigFile.new()
	var err: int = overlay.load(cfg_path)
	assert(err == OK, "FATAL: Failed to parse rules overlay at %s (Error code: %d)" % [cfg_path, err])
	for section in overlay.get_sections():
		for key in overlay.get_section_keys(section):
			merged.set_value(section, key, overlay.get_value(section, key))

## Returns the validated [memory_priorities] map across core -> era -> flavour
static func get_memory_priorities() -> Dictionary:
	if not _cached_memory_priorities.is_empty():
		return _cached_memory_priorities.duplicate()

	var cfg: ConfigFile = get_business_rules_config()
	assert(cfg.has_section("memory_priorities"),
		"FATAL: [ScenarioManifestManager] Missing '[memory_priorities]' section in layered business_rules.cfg.")

	var resolved: Dictionary = {}
	for raw_key in cfg.get_section_keys("memory_priorities"):
		var domain_key: String = str(raw_key).strip_edges().to_lower()
		var tier: String = str(cfg.get_value("memory_priorities", raw_key, "")).strip_edges().to_upper()
		assert(VALID_MEMORY_TIERS.has(tier),
			"FATAL: [ScenarioManifestManager] Invalid memory priority tier '%s' for domain '%s'. Expected one of %s." % [
				tier, domain_key, str(VALID_MEMORY_TIERS)
			])
		resolved[domain_key] = tier

	_cached_memory_priorities = resolved
	return _cached_memory_priorities.duplicate()

## Returns the canonical retention tier for a single simulation domain, failing loudly if unconfigured
static func get_memory_priority(domain: String) -> String:
	var norm_domain: String = domain.strip_edges().to_lower()
	var priorities: Dictionary = get_memory_priorities()
	assert(priorities.has(norm_domain),
		"FATAL: [ScenarioManifestManager] Unconfigured memory priority domain '%s' in [memory_priorities]." % norm_domain)
	return str(priorities[norm_domain])

## Resolves the scenario manifest path from layered rules config
static func get_manifest_path() -> String:
	if not _active_manifest_path.is_empty():
		return _active_manifest_path

	var config: ConfigFile = get_business_rules_config()
	var path: String = str(config.get_value("society", "manifest_path", "")).strip_edges()
	assert(not path.is_empty(), "FATAL: Section [society] 'manifest_path' is missing or empty in layered rules config")
	assert(FileAccess.file_exists(path), "FATAL: Scenario manifest file declared in rules config does not exist: %s" % path)

	_active_manifest_path = path
	SystemLogger.log_info("[ScenarioManifestManager] Active manifest resolved: %s" % path)
	return _active_manifest_path

## Parses and caches the root scenario manifest JSON, applying era_manifest.json then flavour_manifest.json
static func get_manifest() -> Dictionary:
	if not _cached_manifest.is_empty():
		return _cached_manifest

	var manifest_path: String = get_manifest_path()
	var parsed: Dictionary = load_json_file(manifest_path).duplicate(true)

	assert(parsed.has("modules"), "FATAL: Scenario manifest missing 'modules' block: %s" % manifest_path)
	assert(parsed["modules"] is Dictionary, "FATAL: 'modules' in manifest must be a Dictionary: %s" % manifest_path)

	_flavour_overlays.clear()
	var modules: Dictionary = parsed["modules"]
	for base_key in modules.keys():
		var base_path: String = str(modules[base_key]).strip_edges()
		assert(not base_path.is_empty(), "FATAL: Empty module path for '%s' in %s" % [base_key, manifest_path])
		var base_exists: bool = FileAccess.file_exists(base_path) or DirAccess.dir_exists_absolute(base_path)
		assert(base_exists, "FATAL: Module '%s' declared in %s does not exist on disk: %s" % [base_key, manifest_path, base_path])

	if not _active_era.is_empty():
		_apply_layer_manifest(parsed, modules, _active_era, ERA_MANIFEST_FILENAME)
	if not _active_flavour.is_empty():
		_apply_layer_manifest(parsed, modules, _active_flavour, FLAVOUR_MANIFEST_FILENAME)

	_cached_manifest = parsed
	SystemLogger.log_info("[ScenarioManifestManager] Scenario manifest loaded with %d modules (era: '%s', flavour: '%s')." % [
		modules.size(), _active_era if not _active_era.is_empty() else "core", _active_flavour
	])
	return _cached_manifest

static func _apply_layer_manifest(parsed: Dictionary, modules: Dictionary, layer_slug: String, manifest_filename: String) -> void:
	var layer_dir: String = DATA_MODULES_ROOT.path_join(layer_slug)
	assert(DirAccess.dir_exists_absolute(layer_dir),
		"FATAL: Active layer directory does not exist on disk: %s" % layer_dir)
	var layer_manifest_path: String = layer_dir.path_join(manifest_filename)
	assert(FileAccess.file_exists(layer_manifest_path),
		"FATAL: Active layer '%s' missing mandatory %s at: %s" % [layer_slug, manifest_filename, layer_manifest_path])
	var layer_data: Dictionary = load_json_file(layer_manifest_path)

	var has_replace: bool = layer_data.has("replace_modules")
	var has_additive: bool = layer_data.has("modules")
	var has_overrides: bool = layer_data.has("manifest_overrides")
	assert(has_replace or has_additive or has_overrides,
		"FATAL: Layer manifest must define 'replace_modules', 'modules', or 'manifest_overrides': %s" % layer_manifest_path)

	if has_overrides:
		assert(layer_data["manifest_overrides"] is Dictionary,
			"FATAL: 'manifest_overrides' must be a Dictionary in %s" % layer_manifest_path)
		var overrides: Dictionary = layer_data["manifest_overrides"]
		for o_key in overrides.keys():
			assert(OVERRIDABLE_MANIFEST_KEYS.has(o_key),
				"FATAL: Unsupported manifest_overrides key '%s' in %s. Allowed: %s" % [
					o_key, layer_manifest_path, str(OVERRIDABLE_MANIFEST_KEYS)
				])
			var o_val = overrides[o_key]
			parsed[o_key] = o_val.duplicate(true) if (o_val is Dictionary or o_val is Array) else o_val

	if has_replace:
		assert(layer_data["replace_modules"] is Dictionary,
			"FATAL: 'replace_modules' must be a Dictionary in %s" % layer_manifest_path)
		var r_modules: Dictionary = layer_data["replace_modules"]
		for mod_key in r_modules.keys():
			var mod_path: String = str(r_modules[mod_key]).strip_edges()
			assert(not mod_path.is_empty(), "FATAL: Empty replace_modules path for '%s' in %s" % [mod_key, layer_manifest_path])
			var r_exists: bool = FileAccess.file_exists(mod_path) or DirAccess.dir_exists_absolute(mod_path)
			assert(r_exists, "FATAL: replace_modules '%s' declared in %s not found on disk: %s" % [mod_key, layer_manifest_path, mod_path])
			modules[mod_key] = mod_path
			_flavour_overlays.erase(mod_key)

	if has_additive:
		assert(layer_data["modules"] is Dictionary,
			"FATAL: 'modules' must be a Dictionary in %s" % layer_manifest_path)
		var f_modules: Dictionary = layer_data["modules"]
		for mod_key in f_modules.keys():
			var mod_path: String = str(f_modules[mod_key]).strip_edges()
			assert(not mod_path.is_empty(), "FATAL: Empty module path for '%s' in %s" % [mod_key, layer_manifest_path])
			var f_exists: bool = FileAccess.file_exists(mod_path) or DirAccess.dir_exists_absolute(mod_path)
			assert(f_exists, "FATAL: Module '%s' declared in %s not found on disk: %s" % [mod_key, layer_manifest_path, mod_path])
			if not modules.has(mod_key):
				modules[mod_key] = mod_path
			else:
				if not _flavour_overlays.has(mod_key):
					_flavour_overlays[mod_key] = []
				_flavour_overlays[mod_key].append(mod_path)

## Returns the active scenario jurisdiction code (e.g. "NA_GENERIC", "UK_ENG_WALES"), or "" if unset
static func get_active_jurisdiction() -> String:
	var manifest: Dictionary = get_manifest()
	return str(manifest.get("jurisdiction", "")).strip_edges().to_upper()

## Cascading temporal & jurisdictional gate: record fields override file_meta.availability_defaults (or file_meta)
## Omitted bounds are universal (always active).
static func is_record_active(record: Dictionary, file_meta: Dictionary, sim_year: int, jurisdiction: String = "") -> bool:
	var defaults: Dictionary = file_meta.get("availability_defaults", file_meta) if file_meta.get("availability_defaults", null) is Dictionary else file_meta

	if sim_year > 0:
		var has_from: bool = record.has("valid_from_year") or defaults.has("valid_from_year")
		if has_from:
			var from_year: int = int(record["valid_from_year"]) if record.has("valid_from_year") else int(defaults["valid_from_year"])
			if sim_year < from_year:
				return false

		var has_to: bool = record.has("valid_to_year") or defaults.has("valid_to_year")
		if has_to:
			var to_year: int = int(record["valid_to_year"]) if record.has("valid_to_year") else int(defaults["valid_to_year"])
			if sim_year > to_year:
				return false

	var active_jurisdiction: String = jurisdiction.strip_edges().to_upper()
	if not active_jurisdiction.is_empty():
		var allowed_raw: Variant = null
		if record.has("jurisdictions"):
			allowed_raw = record["jurisdictions"]
		elif defaults.has("jurisdictions"):
			allowed_raw = defaults["jurisdictions"]

		if allowed_raw is Array and not allowed_raw.is_empty():
			var matched: bool = false
			for raw_j in allowed_raw:
				var j_str: String = str(raw_j).strip_edges().to_upper()
				if j_str == "*" or j_str == "ALL" or j_str == active_jurisdiction:
					matched = true
					break
			if not matched:
				return false

	return true

## Checks whether a named module key is registered in the active manifest (or active overlays)
static func has_module(module_key: String) -> bool:
	var manifest: Dictionary = get_manifest()
	var modules: Dictionary = manifest.get("modules", {})
	return modules.has(module_key)

## Resolves the file or directory path for a named module declared in the manifest
static func get_module_path(module_key: String) -> String:
	var manifest: Dictionary = get_manifest()
	var modules: Dictionary = manifest.get("modules", {})
	assert(modules.has(module_key), "FATAL: Module '%s' is not registered in manifest: %s" % [module_key, _active_manifest_path])

	var path: String = str(modules[module_key]).strip_edges()
	assert(not path.is_empty(), "FATAL: Module path for '%s' is empty in manifest" % module_key)
	var exists_on_disk: bool = FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)
	assert(exists_on_disk, "FATAL: Module path on disk not found for '%s': %s" % [module_key, path])

	return path

## Loads and caches a module JSON directly by its registered key, deep-merging any active overlays
static func load_module(module_key: String) -> Dictionary:
	if _cached_modules.has(module_key):
		return _cached_modules[module_key]

	var path: String = get_module_path(module_key)
	var merged: Dictionary = load_json_file(path).duplicate(true)

	if _flavour_overlays.has(module_key):
		for overlay_path in _flavour_overlays[module_key]:
			var overlay_dict: Dictionary = load_json_file(overlay_path)
			_deep_merge_dictionary(merged, overlay_dict)

	_cached_modules[module_key] = merged
	SystemLogger.log_debug("[ScenarioManifestManager] Loaded module '%s'." % module_key)
	return _cached_modules[module_key]

static func _deep_merge_dictionary(target: Dictionary, overlay: Dictionary) -> void:
	for key in overlay.keys():
		if key == "_meta":
			continue
		var val = overlay[key]
		if target.has(key) and target[key] is Dictionary and val is Dictionary:
			_deep_merge_dictionary(target[key], val)
		else:
			target[key] = val.duplicate(true) if (val is Dictionary or val is Array) else val

## Universal JSON Reader enforcing strict syntax validation and hard assertions
static func load_json_file(file_path: String) -> Dictionary:
	assert(FileAccess.file_exists(file_path), "FATAL: JSON file does not exist: %s" % file_path)

	var file := FileAccess.open(file_path, FileAccess.READ)
	assert(file != null, "FATAL: Unable to open file for read access: %s" % file_path)

	var raw_text := file.get_as_text()
	file.close()

	var json := JSON.new()
	var parse_err := json.parse(raw_text)
	if parse_err != OK:
		SystemLogger.log_critical("[ScenarioManifestManager CRITICAL] JSON syntax error in %s at line %d: %s" % [
			file_path, json.get_error_line(), json.get_error_message()
		])
		push_error("[ScenarioManifestManager CRITICAL] JSON syntax error in %s at line %d: %s" % [
			file_path, json.get_error_line(), json.get_error_message()
		])
		assert(false, "FATAL: Corrupted JSON at: %s" % file_path)

	assert(json.data is Dictionary, "FATAL: JSON root element must be a Dictionary: %s" % file_path)
	return json.data

## Flushes cached dictionaries (used during testing or when switching scenarios)
static func reset_cache() -> void:
	_cached_manifest.clear()
	_cached_modules.clear()
	_active_manifest_path = ""
	_active_era = ""
	_active_flavour = ""
	_active_flavours.clear()
	_flavour_overlays.clear()
	_cached_business_rules = null
	_cached_memory_priorities.clear()

## Universal module loader: Dispatches to JSON parser or Engine Resource loader based on extension
static func load_resource_module(module_key: String) -> Resource:
	var path: String = get_module_path(module_key)
	assert(ResourceLoader.exists(path), "FATAL: Engine resource missing on disk: %s" % path)
	var res = load(path)
	assert(res != null, "FATAL: Failed to instantiate engine resource at: %s" % path)
	return res

## Smart loader that detects file extension
static func load_any(module_key: String) -> Variant:
	var path: String = get_module_path(module_key)
	if path.ends_with(".tres") or path.ends_with(".res"):
		return load_resource_module(module_key)
	else:
		return load_module(module_key)

## Typed accessor returning the manifest-selected CustomCityConfiguration / CityConfiguration resource
static func get_city_configuration() -> Resource:
	assert(has_module("city_configuration"),
		"FATAL: Scenario manifest missing 'city_configuration' registration: %s" % _active_manifest_path)
	var res = load_resource_module("city_configuration")
	assert(res != null, "FATAL: Failed to resolve city_configuration resource.")
	return res

## Centralized system accessor: safely resolves the active GameState node
## Works across editor runtime, live play, and headless test harnesses without compile errors
static func get_game_state() -> Node:
	var main_loop = Engine.get_main_loop()
	if main_loop is SceneTree and main_loop.root and main_loop.root.has_node("GameState"):
		return main_loop.root.get_node("GameState")
	return null