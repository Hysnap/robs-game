# res://tests/test_full_system_audit.gd
extends SceneTree

const DB_MANAGER = preload("res://systems/db_manager.gd")
const CATALOG_VALIDATOR = preload("res://systems/catalog_validator.gd")
const SYSTEM_AUDITOR = preload("res://systems/system_auditor.gd")
const COMMODITY_MGR = preload("res://systems/commodity_manager.gd")
const VERB_ROUTER = preload("res://systems/verb_router.gd")
const IMPACT_ROUTER = preload("res://systems/impacts/impact_router.gd")

const AUDIT_RADIUS: int = 2
const AUDIT_SEED: String = "test-full-system-audit-seed"

func _initialize() -> void:
	call_deferred("_run_audit")

func _run_audit() -> void:
	await process_frame

	print("\n=======================================================")
	print("       STARTING FULL SYSTEM & CATALOG AUDIT HARNESS    ")
	print("=======================================================")

	# -----------------------------------------------------------------
	# STAGE 1: CATALOG VALIDATOR (Commodities, Recipes & Hierarchy)
	# -----------------------------------------------------------------
	print("\n[STAGE 1] Running Catalog & Hierarchy Validator...")
	VERB_ROUTER.initialize()
	IMPACT_ROUTER.autoload_sinks("res://data_modules/core/impacts/")

	var commodities: Dictionary = COMMODITY_MGR.load_hierarchical_commodities("res://data_modules/core/commodities/")
	var recipes: Dictionary = COMMODITY_MGR.load_hierarchical_commodities("res://data_modules/core/recipes/")

	var catalog_world_state := {
		"commodity_registry": commodities,
		"recipe_registry": recipes
	}

	var catalog_report: Dictionary = CATALOG_VALIDATOR.validate_catalogs(catalog_world_state, true)
	print("  ✓ Commodities Surfaced: %d" % catalog_report.get("commodity_count", 0))
	print("  ✓ Recipes Surfaced:     %d" % catalog_report.get("recipe_count", 0))
	assert(catalog_report["is_clean"], "FAILED: CatalogValidator found corrupt commodities or recipes!")
	assert(catalog_report["errors"].is_empty(), "FAILED: CatalogValidator emitted unexpected errors!")
	print("  ✓ PASS: Catalog items and recipes are 100% clean.")

	# -----------------------------------------------------------------
	# STAGE 2: CROSS-MANIFEST SOCIETY TAXONOMY & LABELS AUDIT
	# -----------------------------------------------------------------
	print("\n[STAGE 2] Auditing Cross-Manifest Labels & Roster Taxonomies...")
	var society_manifest_report: Dictionary = CATALOG_VALIDATOR.validate_society_manifests()
	print("  ✓ Labels Baseline Scanned: ", society_manifest_report["labels_scanned"])
	print("  ✓ Job Roles Scanned:       ", society_manifest_report["jobs_scanned"])
	print("  ✓ Archetypes Scanned:      ", society_manifest_report["archetypes_scanned"])
	print("  ✓ Tenancies Scanned:       ", society_manifest_report["tenancies_scanned"])

	if not society_manifest_report["errors"].is_empty():
		for err in society_manifest_report["errors"]:
			push_error("  ❌ [Taxonomy Defect]: %s" % err)
	assert(society_manifest_report["is_clean"], "FAILED: Taxonomy/Manifest mismatch detected! Fix missing db_labels before proceeding.")
	print("  ✓ PASS: All job definitions, archetypes, tenancies, and labels cross-resolve cleanly.")

	# -----------------------------------------------------------------
	# STAGE 3: SHARED PIPELINE GENERATION VIA TEST_SOCIETY_FACTORY
	# -----------------------------------------------------------------
	print("\n[STAGE 3] Generating World & Society via TestSocietyFactory (radius=%d, force_rebuild=true)..." % AUDIT_RADIUS)
	var ws: Dictionary = await TestSocietyFactory.create_test_world(
		AUDIT_RADIUS, AUDIT_RADIUS, AUDIT_SEED, true
	)
	assert(not ws.is_empty(), "FAILED: TestSocietyFactory returned an empty world_state!")

	var metrics: Dictionary = TestSocietyFactory.get_last_build_metrics()
	print("  ✓ Districts Generated: %d (total build: %d ms)" % [
		int(metrics.get("district_count", ws.get("districts", {}).size())),
		int(metrics.get("total_ms", 0))
	])

	# -----------------------------------------------------------------
	# STAGE 4: SYSTEM AUDITOR RUNTIME & RELATIONAL HEALTH CHECK
	# -----------------------------------------------------------------
	print("\n[STAGE 4] Executing SystemAuditor...")
	var districts: Dictionary = ws.get("districts", {})
	for dist_id in districts.keys():
		var res_rows: Array = DB_MANAGER.query_rows(
			"SELECT COUNT(*) AS pop FROM residents r JOIN households h ON r.household_id = h.household_id JOIN establishments e ON h.establishment_id = e.establishment_id WHERE e.district_id = '%s';" % str(dist_id).replace("'", "''")
		)
		districts[dist_id]["population"] = int(res_rows[0]["pop"]) if not res_rows.is_empty() else 0

	var auditor_report: Dictionary = SYSTEM_AUDITOR.audit_generation_health(ws, DB_MANAGER)
	print("  ✓ Total Districts Audited:    %s" % str(auditor_report["metrics"].get("total_districts", 0)))
	print("  ✓ Total Living Population:    %s" % str(auditor_report["metrics"].get("active_population", 0)))
	print("  ✓ Total Establishments in DB: %s" % str(auditor_report["metrics"].get("total_establishments", 0)))
	print("  ✓ Total Households in DB:     %s" % str(auditor_report["metrics"].get("total_households", 0)))

	assert(auditor_report["is_healthy"], "FAILED: SystemAuditor detected fatal relational defects in SQLite!")

	# -----------------------------------------------------------------
	# STAGE 5: WORKPLACE JOB SLOTS SPECIFIC INTEGRITY
	# -----------------------------------------------------------------
	print("\n[STAGE 5] Checking workplace_job_slots Table & Views...")
	var unlinked_slots: Array = DB_MANAGER.query_rows("""
		SELECT COUNT(*) as count 
		FROM workplace_job_slots 
		WHERE is_filled = 1 AND active_resident_id IS NULL;
	""")
	assert(int(unlinked_slots[0]["count"]) == 0, "FAILED: Found filled job slots with no resident attached!")

	var invalid_worker_slots: Array = DB_MANAGER.query_rows("""
		SELECT COUNT(*) as count 
		FROM workplace_job_slots 
		WHERE active_resident_id IS NOT NULL 
		AND active_resident_id NOT IN (SELECT resident_id FROM residents);
	""")
	assert(int(invalid_worker_slots[0]["count"]) == 0, "FAILED: Job slots reference non-existent resident_id!")

	var view_check: Array = DB_MANAGER.query_rows("SELECT COUNT(*) as count FROM v_workplace_jobs;")
	assert(int(view_check[0]["count"]) > 0, "FAILED: v_workplace_jobs view returned 0 rows!")
	print("  ✓ v_workplace_jobs virtual view query operational (%d rows surfaced)." % int(view_check[0]["count"]))

	print("\n=======================================================")
	print("     ALL FULL-SYSTEM & AUDIT CHECKS PASSED (100%)      ")
	print("=======================================================")
	DB_MANAGER.close_database()
	quit(0)