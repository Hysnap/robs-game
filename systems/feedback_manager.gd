# res://systems/feedback_manager.gd
class_name FeedbackManager
extends RefCounted

const FileSystemCrawlerScript = preload("res://systems/file_system_crawler.gd")
const ScenarioManifestManagerScript = preload("res://systems/scenario_manifest_manager.gd")
const DATA_MODULES_ROOT := "res://data_modules/"

## Discovers and loads shared feedback dictionaries and verb feedback.json files across the active module chain
static func load_all_feedback(root_dir: String = DATA_MODULES_ROOT) -> Dictionary:
	assert(DirAccess.dir_exists_absolute(root_dir),
		"FATAL: [FeedbackManager] Feedback root directory missing on disk: %s" % root_dir)

	var matrix: Dictionary = {"shared": {}, "verbs": {}}
	var modules_to_scan: Array[String] = []

	if root_dir.rstrip("/") == DATA_MODULES_ROOT.rstrip("/"):
		for mod_slug in ScenarioManifestManagerScript.get_active_module_chain():
			var mod_dir: String = root_dir.path_join(mod_slug)
			assert(DirAccess.dir_exists_absolute(mod_dir),
				"FATAL: [FeedbackManager] Active module directory missing on disk: %s" % mod_dir)
			modules_to_scan.append(mod_dir)
	else:
		modules_to_scan.append(root_dir)

	for scan_root in modules_to_scan:
		var all_json: Array[String] = FileSystemCrawlerScript.find_files_recursive(scan_root, "", ".json")
		for full_path in all_json:
			if full_path.contains("/feedback/"):
				var content: Dictionary = ScenarioManifestManagerScript.load_json_file(full_path)
				for code in content.keys():
					if code == "_meta":
						continue
					if not matrix["shared"].has(code):
						matrix["shared"][code] = []
					assert(content[code] is Array,
						"FATAL: [FeedbackManager] Shared feedback entry '%s' in %s must be an Array." % [str(code), full_path])
					matrix["shared"][code].append_array(content[code])
			elif full_path.ends_with("/feedback.json") and full_path.contains("/verbs/"):
				var verb_content: Dictionary = ScenarioManifestManagerScript.load_json_file(full_path)
				assert(not verb_content.is_empty(),
					"FATAL: [FeedbackManager] Empty verb feedback.json at: %s" % full_path)
				var verb_token: String = ""
				var replace_core: bool = false
				if verb_content.has("_meta") and verb_content["_meta"] is Dictionary:
					verb_token = str(verb_content["_meta"].get("verb_token", "")).strip_edges().to_upper()
					replace_core = bool(verb_content["_meta"].get("replace_core", false))
				if verb_token.is_empty():
					verb_token = full_path.get_base_dir().get_file().strip_edges().to_upper()
				assert(not verb_token.is_empty(),
					"FATAL: [FeedbackManager] Could not resolve verb token for feedback.json at: %s" % full_path)

				if not matrix["verbs"].has(verb_token) or replace_core:
					matrix["verbs"][verb_token] = {}

				for code in verb_content.keys():
					if code == "_meta":
						continue
					assert(verb_content[code] is Array,
						"FATAL: [FeedbackManager] Verb feedback entry '%s' in %s must be an Array." % [str(code), full_path])
					if not matrix["verbs"][verb_token].has(code):
						matrix["verbs"][verb_token][code] = []
					matrix["verbs"][verb_token][code].append_array(verb_content[code])

	return matrix