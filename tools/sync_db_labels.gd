# res://tools/sync_db_labels.gd
extends SceneTree

const MANIFEST_MANAGER = preload("res://systems/scenario_manifest_manager.gd")
const TAXONOMY_HARVESTER = preload("res://systems/taxonomy_harvester.gd")

func _init() -> void:
	var era_arg: String = ""
	var flavours: Array[String] = []
	var target_layer: String = ""
	var prune_unharvested: bool = false

	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--era="):
			era_arg = arg.substr("--era=".length()).strip_edges().to_lower()
		elif arg.begins_with("--flavours="):
			var raw: String = arg.substr("--flavours=".length()).strip_edges()
			for part in raw.split(","):
				var slug: String = part.strip_edges().to_lower()
				if not slug.is_empty() and slug != "core" and not flavours.has(slug):
					flavours.append(slug)
		elif arg.begins_with("--target-flavour="):
			target_layer = arg.substr("--target-flavour=".length()).strip_edges().to_lower()
		elif arg.begins_with("--target-era="):
			target_layer = arg.substr("--target-era=".length()).strip_edges().to_lower()
		elif arg.begins_with("--target-layer="):
			target_layer = arg.substr("--target-layer=".length()).strip_edges().to_lower()
		elif arg == "--prune-unharvested" or arg == "--prune-unharvested=true":
			prune_unharvested = true
		elif arg == "--prune-unharvested=false":
			prune_unharvested = false

	if not era_arg.is_empty() and era_arg != "core" and not flavours.has(era_arg):
		flavours.append(era_arg)
	if not target_layer.is_empty() and target_layer != "core" and not flavours.has(target_layer):
		flavours.append(target_layer)

	MANIFEST_MANAGER.reset_cache()
	MANIFEST_MANAGER.set_active_flavours(flavours)
	var active_manifest: Dictionary = MANIFEST_MANAGER.get_manifest()
	assert(not active_manifest.is_empty(), "FATAL: [sync_db_labels] Failed to load active scenario manifest.")
	assert(MANIFEST_MANAGER.has_module("db_labels"), "FATAL: [sync_db_labels] Scenario manifest missing 'db_labels' module!")

	var core_labels_path: String = MANIFEST_MANAGER.get_module_path("db_labels").strip_edges()
	assert(not core_labels_path.is_empty(), "FATAL: [sync_db_labels] Resolved 'db_labels' path is empty.")
	var labels_filename: String = core_labels_path.get_file()
	var data_modules_root: String = MANIFEST_MANAGER.DATA_MODULES_ROOT

	var all_label_files: Array[String] = [core_labels_path]
	var active_layers: Array[String] = MANIFEST_MANAGER.get_active_flavours()

	for layer_slug in active_layers:
		var layer_kind: String = _validate_layer_manifest(data_modules_root, layer_slug)
		assert(not layer_kind.is_empty(),
			"FATAL: [sync_db_labels] Active layer '%s' missing valid era_manifest.json or flavour_manifest.json in: %s" % [
				layer_slug, data_modules_root.path_join(layer_slug)
			])
		var layer_labels_path: String = data_modules_root.path_join(layer_slug).path_join("localization").path_join(labels_filename)
		if FileAccess.file_exists(layer_labels_path) and not all_label_files.has(layer_labels_path):
			all_label_files.append(layer_labels_path)

	# 1. Load existing db_labels files and normalize entries (domain, code, title)
	var known_signatures: Dictionary = {} # "DOMAIN:CODE" -> source_path
	var file_payloads: Dictionary = {} # path -> Dictionary

	for f_path in all_label_files:
		var payload: Dictionary = _read_labels_json(f_path)
		var cleaned_list: Array[Dictionary] = []
		for item in payload.get("labels", []):
			if not (item is Dictionary):
				continue
			var dom: String = str(item.get("domain", "")).strip_edges().to_upper()
			var code: String = str(item.get("code", "")).strip_edges().to_upper()
			var title: String = str(item.get("title", "")).strip_edges()
			if dom.is_empty() or code.is_empty():
				continue
			if title.is_empty():
				title = code.capitalize().replace("_", " ")
			var sig := "%s:%s" % [dom, code]
			known_signatures[sig] = f_path
			cleaned_list.append({
				"domain": dom,
				"code": code,
				"title": title
			})
		payload["labels"] = cleaned_list
		file_payloads[f_path] = payload

	# 2. Harvest current scenario taxonomies dynamically from active manifest modules
	var harvested: Array[Dictionary] = TAXONOMY_HARVESTER.harvest_all_taxonomies()
	assert(not harvested.is_empty(), "FATAL: [sync_db_labels] TaxonomyHarvester returned zero entries for active manifest.")
	var harvested_signatures: Dictionary = {}

	var write_target_path: String = core_labels_path
	if not target_layer.is_empty() and target_layer != "core":
		var target_kind: String = _validate_layer_manifest(data_modules_root, target_layer)
		assert(not target_kind.is_empty(),
			"FATAL: [sync_db_labels] Target layer '%s' missing valid era_manifest.json or flavour_manifest.json in: %s" % [
				target_layer, data_modules_root.path_join(target_layer)
			])
		var target_dir: String = data_modules_root.path_join(target_layer)
		write_target_path = target_dir.path_join("localization").path_join(labels_filename)
		if not file_payloads.has(write_target_path):
			var meta_block: Dictionary = {
				"description": "Synchronized taxonomy labels for %s '%s'." % [target_kind, target_layer]
			}
			meta_block[target_kind] = target_layer
			file_payloads[write_target_path] = {
				"_meta": meta_block,
				"labels": []
			}

	var added_count: int = 0
	for h_item in harvested:
		var dom: String = str(h_item.get("domain", "")).strip_edges().to_upper()
		var code: String = str(h_item.get("code", "")).strip_edges().to_upper()
		var title: String = str(h_item.get("title", "")).strip_edges()
		if dom.is_empty() or code.is_empty():
			continue
		var sig := "%s:%s" % [dom, code]
		harvested_signatures[sig] = true
		if not known_signatures.has(sig):
			known_signatures[sig] = write_target_path
			file_payloads[write_target_path]["labels"].append({
				"domain": dom,
				"code": code,
				"title": title
			})
			added_count += 1
			print("[sync_db_labels] + Added [%s:%s] ('%s') -> %s" % [dom, code, title, write_target_path])

	# 3. Handle unharvested non-core labels: single count line by default, or prune when explicitly triggered
	var harvester_rules: Dictionary = TAXONOMY_HARVESTER.load_harvester_rules()
	var static_core_domains: Array[String] = harvester_rules["static_core_domains"]
	var unharvested_count: int = 0
	var pruned_count: int = 0

	for sig in known_signatures.keys():
		var parts: PackedStringArray = str(sig).split(":")
		var dom: String = parts[0]
		if static_core_domains.has(dom):
			continue
		if not harvested_signatures.has(sig):
			unharvested_count += 1

	if prune_unharvested and unharvested_count > 0:
		for out_path in file_payloads.keys():
			var filtered: Array[Dictionary] = []
			for item in file_payloads[out_path]["labels"]:
				var dom: String = str(item.get("domain", "")).to_upper()
				var code: String = str(item.get("code", "")).to_upper()
				var sig := "%s:%s" % [dom, code]
				if not static_core_domains.has(dom) and not harvested_signatures.has(sig):
					pruned_count += 1
					print("[sync_db_labels] - Pruned [%s] from %s" % [sig, out_path])
					continue
				filtered.append(item)
			file_payloads[out_path]["labels"] = filtered
	elif unharvested_count > 0:
		print("[sync_db_labels] Unharvested non-core labels preserved (count=%d; pass --prune-unharvested to remove)." % unharvested_count)

	# 4. Sort deterministically, write cleaned db_labels JSONs, and sync matching ui_strings.csv
	var core_ui_csv_path: String = core_labels_path.get_base_dir().path_join("ui_strings.csv")
	var ui_added_total: int = 0
	for out_path in file_payloads.keys():
		var payload: Dictionary = file_payloads[out_path]
		var arr: Array = payload["labels"]
		arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a["domain"] != b["domain"]:
				return a["domain"] < b["domain"]
			return a["code"] < b["code"]
		)
		payload["labels"] = arr
		_write_labels_json(out_path, payload)

		var ui_csv_path: String = out_path.get_base_dir().path_join("ui_strings.csv")
		ui_added_total += _sync_ui_strings_csv(ui_csv_path, arr, core_ui_csv_path)

	print("[sync_db_labels] Complete. Added %d new label(s), pruned %d label(s), added %d UI string(s), unharvested=%d across %d file(s)." % [
		added_count, pruned_count, ui_added_total, unharvested_count, file_payloads.size()
	])
	quit(0)

func _read_labels_json(path: String) -> Dictionary:
	assert(FileAccess.file_exists(path), "FATAL: [sync_db_labels] Missing labels file: %s" % path)
	var f := FileAccess.open(path, FileAccess.READ)
	assert(f != null, "FATAL: [sync_db_labels] Failed opening labels file: %s" % path)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	assert(parsed is Dictionary and parsed.has("labels"), "FATAL: [sync_db_labels] Invalid JSON structure in: %s" % path)
	return parsed

func _write_labels_json(path: String, payload: Dictionary) -> void:
	var dir_path: String = path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		var mk_err := DirAccess.make_dir_recursive_absolute(dir_path)
		assert(mk_err == OK or mk_err == ERR_ALREADY_EXISTS,
			"FATAL: [sync_db_labels] Failed creating directory '%s' (err=%d)" % [dir_path, mk_err])
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "FATAL: [sync_db_labels] Failed writing labels file: %s" % path)
	f.store_string(JSON.stringify(payload, "  ") + "\n")
	f.close()

func _sync_ui_strings_csv(csv_path: String, labels: Array, template_csv_path: String = "") -> int:
	var dir_path: String = csv_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		var mk_err := DirAccess.make_dir_recursive_absolute(dir_path)
		assert(mk_err == OK or mk_err == ERR_ALREADY_EXISTS,
			"FATAL: [sync_db_labels] Failed creating directory '%s' (err=%d)" % [dir_path, mk_err])

	var existing_keys: Dictionary = {}
	var lines: PackedStringArray = PackedStringArray()
	var header_line: String = "\"keys\",\"en\",\"en_GB\",\"en_US\",\"de_DE\",\"fr_FR\",\"es_ES\",\"es_US\""

	if FileAccess.file_exists(csv_path):
		var f_read := FileAccess.open(csv_path, FileAccess.READ)
		assert(f_read != null, "FATAL: [sync_db_labels] Failed opening ui_strings.csv: %s" % csv_path)
		var is_first_line: bool = true
		while not f_read.eof_reached():
			var raw_line: String = f_read.get_line()
			if raw_line.strip_edges().is_empty() and f_read.eof_reached():
				break
			if is_first_line:
				is_first_line = false
				header_line = raw_line
				lines.append(raw_line)
				continue
			lines.append(raw_line)
			var parsed_key: String = _extract_first_csv_column(raw_line).strip_edges().to_upper()
			if not parsed_key.is_empty():
				existing_keys[parsed_key] = true
		f_read.close()
	else:
		if not template_csv_path.is_empty() and FileAccess.file_exists(template_csv_path):
			var f_tmpl := FileAccess.open(template_csv_path, FileAccess.READ)
			assert(f_tmpl != null, "FATAL: [sync_db_labels] Failed opening template ui_strings.csv: %s" % template_csv_path)
			var tmpl_hdr: String = f_tmpl.get_line().strip_edges()
			f_tmpl.close()
			assert(not tmpl_hdr.is_empty(), "FATAL: [sync_db_labels] Empty header in template ui_strings.csv: %s" % template_csv_path)
			header_line = tmpl_hdr
		lines.append(header_line)

	var header_locales: PackedStringArray = _parse_header_locales(header_line)
	var added: int = 0
	for item in labels:
		if not (item is Dictionary):
			continue
		var dom: String = str(item.get("domain", "")).strip_edges().to_upper()
		var code: String = str(item.get("code", "")).strip_edges().to_upper()
		var title: String = str(item.get("title", "")).strip_edges()
		if dom.is_empty() or code.is_empty():
			continue
		var ui_key: String = "UI_%s_%s" % [dom, code]
		if existing_keys.has(ui_key):
			continue
		existing_keys[ui_key] = true
		var safe_title: String = title.replace("\"", "\"\"")
		var row_cells: PackedStringArray = PackedStringArray()
		row_cells.append("\"%s\"" % ui_key)
		for col_idx in range(1, header_locales.size()):
			var loc: String = header_locales[col_idx]
			if loc == "en" or loc.begins_with("en_"):
				row_cells.append("\"%s\"" % safe_title)
			else:
				row_cells.append("\"\"")
		lines.append(",".join(row_cells))
		added += 1

	if added > 0 or not FileAccess.file_exists(csv_path):
		var f_write := FileAccess.open(csv_path, FileAccess.WRITE)
		assert(f_write != null, "FATAL: [sync_db_labels] Failed writing ui_strings.csv: %s" % csv_path)
		f_write.store_string("\n".join(lines) + "\n")
		f_write.close()

	return added

func _parse_header_locales(header_line: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for raw_col in header_line.split(","):
		var cleaned: String = raw_col.strip_edges().trim_prefix("\"").trim_suffix("\"").strip_edges().to_lower()
		result.append(cleaned)
	if result.size() < 2:
		return PackedStringArray(["keys", "en", "en_gb", "en_us", "de_de", "fr_fr", "es_es", "es_us"])
	return result

func _validate_layer_manifest(data_modules_root: String, layer_slug: String) -> String:
	var layer_dir: String = data_modules_root.path_join(layer_slug)
	if not DirAccess.dir_exists_absolute(layer_dir):
		return ""
	var has_era: bool = FileAccess.file_exists(layer_dir.path_join(MANIFEST_MANAGER.ERA_MANIFEST_FILENAME))
	var has_flavour: bool = FileAccess.file_exists(layer_dir.path_join(MANIFEST_MANAGER.FLAVOUR_MANIFEST_FILENAME))
	if has_era and not has_flavour:
		return "era"
	if has_flavour and not has_era:
		return "flavour"
	return ""

func _extract_first_csv_column(line: String) -> String:
	var trimmed: String = line.strip_edges()
	if trimmed.begins_with("\""):
		var end_quote: int = trimmed.find("\"", 1)
		if end_quote > 1:
			return trimmed.substr(1, end_quote - 1)
	var comma_idx: int = trimmed.find(",")
	if comma_idx > 0:
		return trimmed.substr(0, comma_idx)
	return trimmed
