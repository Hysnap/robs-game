# res://tests/test_demographic_fuzzing.gd
extends SceneTree

const FILTER = preload("res://systems/multilayer_info_loop/district_perception_filter.gd")
const CONDITION_EVALUATOR = preload("res://systems/condition_evaluator.gd")

func _init() -> void:
	print("\n=======================================================")
	print("   STARTING DEMOGRAPHIC FUZZING & PERCEPTION TEST      ")
	print("=======================================================")
	_test_signed_impact_fuzz()

	# 1. Setup Ground-Truth Raw District Data
	var raw_ward: Dictionary = {
		"district_id": "DISTRICT_NECHELLS_01",
		"display_name": "Nechells Green",
		"district_type": "RESIDENTIAL_TERRACES",
		"is_public_landmark": false,
		"active_population": 2847,
		"total_households": 1095,
		"formally_employed_count": 920,
		"street_informal_count": 180,
		"incarcerated_count": 12,
		"establishments_summary": [
			{"establishment_id": 101, "name": "Aston Scrap Yard", "worker_count": 42},
			{"establishment_id": 102, "name": "The Dog & Partridge", "worker_count": 4},
			{"establishment_id": 103, "name": "Midlands General Foundry", "worker_count": 312}
		]
	}

	# -------------------------------------------------------------
	# TEST SUITE 1: Unexplored Ward (Full Fog of War Masking)
	# -------------------------------------------------------------
	print("\n--- [SUITE 1] Testing Unexplored Ward Masking ---")
	var unk_context: Dictionary = {
		"intel_scores": {},
		"home_district_id": "DISTRICT_DIGBETH_01",
		"current_sim_day": 10
	}

	var masked_view: Dictionary = FILTER.filter_district_view(raw_ward, unk_context)
	
	# Verify spatial identity survives
	assert(masked_view.get("district_id") == "DISTRICT_NECHELLS_01", "FAILED: district_id must survive.")
	assert(masked_view.get("display_name") == "Nechells Green", "FAILED: display_name must survive.")
	assert(masked_view.get("is_known") == false, "FAILED: is_known must be false.")
	assert(masked_view.get("intel_status") == "INTEL_STATUS_UNEXPLORED", "FAILED: Status must be UNEXPLORED.")

	# Verify sensitive census metrics are completely suppressed
	assert(masked_view.get("active_population") == null, "FAILED: active_population leaked in unexplored ward.")
	assert(masked_view.get("total_households") == null, "FAILED: total_households leaked in unexplored ward.")
	assert(masked_view.get("establishments_summary").is_empty(), "FAILED: establishments_summary leaked in unexplored ward.")
	print("  ✓ PASS: Unexplored ward correctly masked all private census and business telemetry.")

	# -------------------------------------------------------------
	# TEST SUITE 2: Surveyed Remote Ward (General Perception)
	# -------------------------------------------------------------
	print("\n--- [SUITE 2] Testing Surveyed Ward Transformation ---")
	var known_context: Dictionary = {
		"intel_scores": {
			"DISTRICT:DISTRICT_NECHELLS_01": 65.0,
			"ESTABLISHMENT:101": 35.0,
			"ESTABLISHMENT:102": 35.0,
			"ESTABLISHMENT:103": 35.0
		},
		"home_district_id": "DISTRICT_DIGBETH_01",
		"current_sim_day": 15
	}

	var surveyed_view: Dictionary = FILTER.filter_district_view(raw_ward, known_context)
	assert(surveyed_view.get("is_known") == true, "FAILED: is_known must be true.")
	assert(surveyed_view.get("is_home_turf") == false, "FAILED: is_home_turf must be false.")
	assert(surveyed_view.get("intel_status") == "INTEL_STATUS_VERIFIED", "FAILED: Status must be VERIFIED.")

	# Verify establishments are hydrated and workforce headcounts processed
	var estabs: Array = surveyed_view.get("establishments_summary", [])
	assert(estabs.size() == 3, "FAILED: Establishments summary must be hydrated for known ward.")
	print("  Surveyed establishments count: %d" % estabs.size())
	for e in estabs:
		print("    - %s: workforce=%s" % [e.get("name"), str(e.get("worker_count"))])
	print("  ✓ PASS: Surveyed ward transformed telemetry and hydrated establishments.")

	# -------------------------------------------------------------
	# TEST SUITE 3: Home Turf Ward (Sharpened Perception)
	# -------------------------------------------------------------
	print("\n--- [SUITE 3] Testing Home Turf Perception ---")
	var home_context: Dictionary = {
		"intel_scores": {
			"DISTRICT:DISTRICT_NECHELLS_01": 85.0
		},
		"home_district_id": "DISTRICT_NECHELLS_01",
		"current_sim_day": 15
	}

	var home_view: Dictionary = FILTER.filter_district_view(raw_ward, home_context)
	assert(home_view.get("is_home_turf") == true, "FAILED: is_home_turf must be true.")
	print("  ✓ PASS: Home turf flag cleanly propagated.")

	# -------------------------------------------------------------
	# TEST SUITE 4: Low-Confidence / Decayed Intel Tiering
	# -------------------------------------------------------------
	print("\n--- [SUITE 4] Testing Low-Confidence / Decayed Intel Tier ---")
	var stale_context: Dictionary = {
		"intel_scores": {
			"DISTRICT:DISTRICT_NECHELLS_01": 25.0
		},
		"home_district_id": "DISTRICT_DIGBETH_01",
		"current_sim_day": 100
	}

	var stale_view: Dictionary = FILTER.filter_district_view(raw_ward, stale_context)
	print("  Score 25.0 -> Intel status: %s" % stale_view.get("intel_status"))
	assert(stale_view.get("intel_status") == "INTEL_STATUS_STALE", "FAILED: Expected INTEL_STATUS_STALE.")
	assert(stale_view.get("active_population") == null, "FAILED: active_population (60.0 tier) must be withheld at score 25.0.")
	print("  ✓ PASS: Low-confidence score accurately flagged stale status and masked high-tier census fields.")

	print("\n=======================================================")
	print("   ALL DEMOGRAPHIC FUZZING TESTS PASSED CLEANLY!       ")
	print("=======================================================\n")
	quit(0)

func _test_signed_impact_fuzz() -> void:
	var negative_value: float = CONDITION_EVALUATOR.calculate_fuzzed_ratio(
		-50.0, false, -0.1, 0.1, 0.0, 0.0
	)
	assert(negative_value < 0.0, "FAILED: Fuzzing must preserve negative signed impacts.")

	var negative_bucket: Variant = CONDITION_EVALUATOR.transform_measure(-50.0, {
		"mode": "N_BUCKET",
		"fuzz_jitter_min": -0.1,
		"fuzz_jitter_max": 0.1,
		"buckets": [
			{"max": -20.0, "token": "NEGATIVE"},
			{"max": 20.0, "token": "NEUTRAL"},
			{"token": "POSITIVE"}
		]
	})
	assert(negative_bucket == "NEGATIVE", "FAILED: Negative impacts must map to their negative perception bucket.")
	print("  PASS: Fuzzing and bucketing preserve signed negative impacts.")