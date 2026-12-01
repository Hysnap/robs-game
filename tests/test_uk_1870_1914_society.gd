# res://tests/test_uk_1870_1914_society.gd
extends SceneTree

const DB_MANAGER = preload("res://systems/db_manager.gd")
const CATALOG_VALIDATOR = preload("res://systems/catalog_validator.gd")
const SYSTEM_AUDITOR = preload("res://systems/system_auditor.gd")
const MANIFEST_MGR = preload("res://systems/scenario_manifest_manager.gd")
const TEST_SOCIETY_FACTORY = preload("res://tests/test_society_factory.gd")

var _frame_count: int = 0
var _executed: bool = false

func _init() -> void:
	print("\n==========================================================================")
	print("   HEADLESS VERIFICATION: UK 1870-1914 VICTORIAN & EDWARDIAN MODULE")
	print("==========================================================================")

func _process(_delta: float) -> bool:
	if _executed:
		return false
	_frame_count += 1
	if _frame_count < 2:
		return false
	_executed = true
	_run_audit_async()
	return false

func _run_audit_async() -> void:
	# 1. Mount uk_1870_1914 flavour & validate cross-manifest taxonomies
	print("\n[STEP 1] Mounting ['uk_1870_1914'] & Auditing Society Manifests...")
	MANIFEST_MGR.reset_cache()
	MANIFEST_MGR.set_active_flavours(["uk_1870_1914"])
	var manifest: Dictionary = MANIFEST_MGR.get_manifest()
	var jurisdiction: String = str(manifest.get("jurisdiction", ""))
	assert(jurisdiction == "UK_ENG_WALES", "FAIL: Expected jurisdiction 'UK_ENG_WALES', got '%s'." % jurisdiction)

	var manifest_report: Dictionary = CATALOG_VALIDATOR.validate_society_manifests()
	if not manifest_report["errors"].is_empty():
		for err in manifest_report["errors"]:
			push_error("  [Taxonomy Defect]: %s" % err)
	assert(manifest_report["is_clean"], "FAIL: CatalogValidator found taxonomy/label mismatches in uk_1870_1914!")
	print("  PASS: Cross-manifest taxonomies & db_labels 100%% clean (jurisdiction=%s)." % jurisdiction)

	# 2. Generate full radial city with starting crew in 1885
	print("\n[STEP 2] Generating Radial City & Society (1885 Startpoint)...")
	var ws: Dictionary = await TEST_SOCIETY_FACTORY.create_test_world_with_crew(
		4, 4, "uk-1870-1914-audit-seed", "day", true, ["uk_1870_1914"]
	)

	var cal_year: int = int(ws.get("metadata", {}).get("calendar_year", 0))
	assert(cal_year == 1885, "FAIL: Expected calendar_year == 1885, got %d." % cal_year)
	assert(ws.get("residents", {}).size() == 3, "FAIL: Expected 3 starting crew operatives in world_state.")
	print("  PASS: Radial world generated at calendar_year=%d with 3 starting operatives." % cal_year)

	# 3. Verify Victorian Domestic Service Co-Location & Tied Servants' Quarters
	print("\n[STEP 3] Auditing Victorian Low-Density Houses & Live-In Domestic Service...")
	var vic_districts: Array = DB_MANAGER.query_rows("""
		SELECT d.district_id, d.display_name
		FROM districts d
		WHERE LOWER(d.district_type) = 'victorian_low_density'
		   OR UPPER(d.district_type) = 'VICTORIAN_LOW_DENSITY';
	""")
	assert(not vic_districts.is_empty(), "FAIL: Expected at least one VICTORIAN_LOW_DENSITY district in radial city.")
	print("  • VICTORIAN_LOW_DENSITY districts generated: %d" % vic_districts.size())

	var fam_res_rows: Array = DB_MANAGER.query_rows("""
		SELECT COUNT(*) AS cnt
		FROM establishments e
		JOIN system_labels l ON e.category_id = l.label_id
		WHERE l.code = 'VICTORIAN_FAMILY_RESIDENCE';
	""")
	var fam_res_count: int = int(fam_res_rows[0]["cnt"]) if not fam_res_rows.is_empty() else 0
	assert(fam_res_count > 0, "FAIL: Expected co-located VICTORIAN_FAMILY_RESIDENCE establishments on Victorian houses!")

	var sq_rows: Array = DB_MANAGER.query_rows("""
		SELECT COUNT(*) AS cnt
		FROM households h
		JOIN establishments e ON h.establishment_id = e.establishment_id
		JOIN system_labels l ON h.residence_type_id = l.label_id
		WHERE l.code = 'SERVANTS_QUARTERS';
	""")
	var sq_count: int = int(sq_rows[0]["cnt"]) if not sq_rows.is_empty() else 0
	assert(sq_count > 0, "FAIL: Expected SERVANTS_QUARTERS tied housing rows in households table (got %d)." % sq_count)

	var domestic_staff_rows: Array = DB_MANAGER.query_rows("""
		SELECT l_role.code AS role_code, COUNT(*) AS cnt
		FROM livelihood_contracts lc
		JOIN system_labels l_role ON lc.role_title_id = l_role.label_id
		JOIN establishments e ON lc.employer_establishment_id = e.establishment_id
		JOIN system_labels l_cat ON e.category_id = l_cat.label_id
		WHERE lc.valid_to IS NULL
		  AND l_cat.code = 'VICTORIAN_FAMILY_RESIDENCE'
		  AND l_role.code IN ('DOMESTIC_COOK', 'HOUSEMAID_PARLOURMAID', 'MANSERVANT_GROOM')
		GROUP BY l_role.code;
	""")
	var total_servants: int = 0
	for s_row in domestic_staff_rows:
		total_servants += int(s_row["cnt"])
		print("  • Live-in role %-22s: %d hired" % [str(s_row["role_code"]), int(s_row["cnt"])])
	assert(total_servants > 0, "FAIL: Expected live-in domestic servants hired into VICTORIAN_FAMILY_RESIDENCE slots!")
	print("  PASS: %d VICTORIAN_FAMILY_RESIDENCE establishments, %d SERVANTS_QUARTERS, %d live-in servants." % [
		fam_res_count, sq_count, total_servants
	])

	# 4. Verify Victorian Route Rounds (No 20th-Century Avon / Pools Rounds)
	print("\n[STEP 4] Auditing Victorian Delivery & Collection Rounds...")
	var rounds_cfg: Dictionary = MANIFEST_MGR.load_module("route_rounds").get("rounds", {})
	assert(rounds_cfg.has("MILK_ROUND") and rounds_cfg.has("COAL_ROUND") and rounds_cfg.has("INSURANCE_COLLECTION_ROUND"),
		"FAIL: Missing expected Victorian delivery/collection rounds.")
	assert(not rounds_cfg.has("AVON_REP_ROUND") and not rounds_cfg.has("POOLS_REP_ROUND"),
		"FAIL: Modern 20th-century rounds leaked into uk_1870_1914 route_rounds!")
	var seeded_route_rows: Array = DB_MANAGER.query_rows("SELECT COUNT(*) AS cnt FROM service_routes WHERE valid_to IS NULL;")
	var seeded_route_count: int = int(seeded_route_rows[0]["cnt"]) if not seeded_route_rows.is_empty() else 0
	assert(seeded_route_count > 0, "FAIL: Expected seeded Victorian service_routes in SQLite!")
	print("  PASS: Victorian rounds verified (%d definitions, %d SQLite service_routes seeded, zero 20th-century leakage)." % [
		rounds_cfg.size(), seeded_route_count
	])

	# 5. Run Full SystemAuditor Relational Integrity Check
	print("\n[STEP 5] Running SystemAuditor Relational & Population Health Audit...")
	var audit_report: Dictionary = SYSTEM_AUDITOR.audit_generation_health(ws, DB_MANAGER)
	print("  • Districts Audited    : %s" % str(audit_report["metrics"].get("total_districts", 0)))
	print("  • Living Population    : %s" % str(audit_report["metrics"].get("active_population", 0)))
	print("  • Total Establishments : %s" % str(audit_report["metrics"].get("total_establishments", 0)))
	print("  • Total Households     : %s" % str(audit_report["metrics"].get("total_households", 0)))
	assert(audit_report["is_healthy"], "FAIL: SystemAuditor reported relational defects in uk_1870_1914 SQLite DB!")

	DB_MANAGER.close_database()
	print("\n==========================================================================")
	print("   ALL UK 1870-1914 VICTORIAN & EDWARDIAN AUDIT CHECKS PASSED (100%)")
	print("==========================================================================\n")
	quit(0)