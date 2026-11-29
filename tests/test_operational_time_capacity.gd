# res://tests/test_operational_time_capacity.gd
extends SceneTree

const CalendarHelperScript = preload("res://systems/calendar_helper.gd")
const ImpactRouterScript = preload("res://systems/impacts/impact_router.gd")
const OrgMandateManagerScript = preload("res://systems/economy/org_mandate_manager.gd")
const SimControllerScript = preload("res://systems/sim_controller.gd")

func _init() -> void:
	print("\n--- [Test] Verifying 15-Minute Lot Capacity, Day Modifiers & Fail-Loud Guards ---")
	CalendarHelperScript.initialize({
		"epoch_date": "1900-01-01",
		"simulation_start_date": "1975-01-01",
		"days_per_tick": 1,
		"jurisdiction": "UK_ENG_WALES"
	})
	var passed: bool = true
	passed = passed and _test_labor_and_machine_capacity()
	passed = passed and _test_day_modifier_disruption_and_ambient_drift()
	passed = passed and _test_fail_loud_missing_parameters()
	passed = passed and _test_org_rollup_and_overcommit_cascade()

	if passed:
		print("--- [Test] ALL OPERATIONAL TIME & CAPACITY TESTS PASSED ---\n")
		quit(0)
	else:
		printerr("--- [Test] OPERATIONAL TIME & CAPACITY TESTS FAILED ---\n")
		quit(1)

func _test_labor_and_machine_capacity() -> bool:
	var sim_day: int = 27393 # Wednesday (day_of_week == 3)
	var ws: Dictionary = {
		"metadata": {"current_sim_day": sim_day},
		"districts": {"D_NORTH": {"district_id": "D_NORTH"}},
		"residents": {
			101: {"resident_id": 101, "available_hours_week": "mo32tu32we32th32fr32sa00su00"}
		},
		"recipe_registry": {
			"BAKE_BREAD": {"recipe_id": "BAKE_BREAD", "duration_hours": 1.0}
		},
		"establishments": {
			1: {
				"establishment_id": 1,
				"district_id": "D_NORTH",
				"owner_org_id": "ORG:MIDLANDS_COOP",
				"manned_workers": 3,
				"assigned_worker_ids": [101],
				"active_recipe_id": "BAKE_BREAD",
				"manager_mod": 1.10
			},
			2: {
				"establishment_id": 2,
				"district_id": "D_NORTH",
				"owner_org_id": "ORG:MIDLANDS_COOP",
				"manned_machines": 2,
				"machine_reliability": 0.90,
				"worker_skill_mod": 1.0,
				"manager_mod": 1.0,
				"shift_lots": 32,
				"lots_per_unit": 2
			}
		}
	}

	# Labor-driven: floor(3 * 32 * 1.10 * 1.0) = 105 lots -> floor(105 / 4) = 26 units
	var labor_cap: Dictionary = OrgMandateManagerScript.compute_establishment_daily_capacity(ws, 1, sim_day)
	if not bool(labor_cap.get("ok", false)) or int(labor_cap.get("effective_lots", 0)) != 105 or int(labor_cap.get("unit_capacity", 0)) != 26:
		printerr("FAIL [Labor Capacity]: Expected ok=true, effective_lots=105, unit_capacity=26; got %s" % str(labor_cap))
		return false

	# Machine-driven: floor(2 * 32 * 0.90 * 1.0 * 1.0 * 1.0) = 57 lots -> floor(57 / 2) = 28 units
	var mach_cap: Dictionary = OrgMandateManagerScript.compute_establishment_daily_capacity(ws, 2, sim_day)
	if not bool(mach_cap.get("ok", false)) or int(mach_cap.get("effective_lots", 0)) != 57 or int(mach_cap.get("unit_capacity", 0)) != 28:
		printerr("FAIL [Machine Capacity]: Expected ok=true, effective_lots=57, unit_capacity=28; got %s" % str(mach_cap))
		return false

	print("  PASS [1/4]: Labor-driven (105 lots / 26 units) and machine-driven (57 lots / 28 units) capacities verified.")
	return true

func _test_day_modifier_disruption_and_ambient_drift() -> bool:
	ImpactRouterScript.reset()
	ImpactRouterScript.autoload_sinks("res://data_modules/core/impacts/")

	if not ImpactRouterScript.has_sink("OPERATIONAL_TIME_MODIFIER"):
		printerr("FAIL [Day Modifier]: OPERATIONAL_TIME_MODIFIER sink not mounted.")
		return false

	var sim_day: int = 27393
	var ws: Dictionary = {
		"metadata": {"current_sim_day": sim_day},
		"districts": {"D_NORTH": {"district_id": "D_NORTH"}},
		"establishments": {
			1: {
				"establishment_id": 1,
				"district_id": "D_NORTH",
				"manned_workers": 3,
				"shift_lots": 32,
				"lots_per_unit": 4,
				"manager_mod": 1.10
			}
		}
	}

	# Apply -0.50 brownout/strike delta to D_NORTH (baseline 1.0 -> 0.50)
	ImpactRouterScript.dispatch_delta(ws, "D_NORTH", "OPERATIONAL_TIME_MODIFIER", -0.50)
	var mod_now: float = OrgMandateManagerScript.resolve_day_modifier(ws, 1)
	if not is_equal_approx(mod_now, 0.50):
		printerr("FAIL [Day Modifier]: Expected district day_modifier 0.50 after -0.50 impulse, got %.2f" % mod_now)
		return false

	# Disrupted capacity: floor(3 * 32 * 1.10 * 0.50) = 52 lots -> floor(52 / 4) = 13 units
	var disrupted: Dictionary = OrgMandateManagerScript.compute_establishment_daily_capacity(ws, 1, sim_day)
	if int(disrupted.get("effective_lots", 0)) != 52 or int(disrupted.get("unit_capacity", 0)) != 13:
		printerr("FAIL [Day Modifier]: Expected 52 lots / 13 units under 0.50x modifier; got %s" % str(disrupted))
		return false

	# Ambient tick drifts 0.50 back toward 1.0 (+0.10 -> 0.60)
	ImpactRouterScript.dispatch_ambient_tick(ws)
	var mod_after_drift: float = float(ws["districts"]["D_NORTH"].get("operational_time_modifier", 0.0))
	if not is_equal_approx(mod_after_drift, 0.60):
		printerr("FAIL [Day Modifier]: Expected ambient drift to recover modifier to 0.60, got %.2f" % mod_after_drift)
		return false

	print("  PASS [2/4]: OPERATIONAL_TIME_MODIFIER scaled capacity (105 -> 52 lots) and recovered toward 1.0 via ambient tick.")
	return true

func _test_fail_loud_missing_parameters() -> bool:
	var sim_day: int = 27393
	var ws: Dictionary = {
		"metadata": {"current_sim_day": sim_day},
		"establishments": {
			10: {
				"establishment_id": 10,
				"district_id": "D_NORTH",
				"manned_workers": 2
				# Intentionally missing shift_lots and lots_per_unit
			}
		}
	}

	var res: Dictionary = OrgMandateManagerScript.compute_establishment_daily_capacity(ws, 10, sim_day)
	if bool(res.get("ok", true)):
		printerr("FAIL [Fail Loud]: Expected ok=false when shift_lots is unconfigured.")
		return false
	if not str(res.get("error", "")).contains("cannot be done due to lack of information"):
		printerr("FAIL [Fail Loud]: Expected explicit 'cannot be done due to lack of information' error, got: %s" % str(res.get("error", "")))
		return false

	ws["establishments"][10]["shift_lots"] = 32
	var res2: Dictionary = OrgMandateManagerScript.compute_establishment_daily_capacity(ws, 10, sim_day)
	if bool(res2.get("ok", true)) or not str(res2.get("error", "")).contains("cannot be done due to lack of information"):
		printerr("FAIL [Fail Loud]: Expected explicit 'cannot be done due to lack of information' error for missing lots_per_unit, got: %s" % str(res2))
		return false

	print("  PASS [3/4]: Unconfigured shift_lots / lots_per_unit halted cleanly with 'cannot be done due to lack of information'.")
	return true

func _test_org_rollup_and_overcommit_cascade() -> bool:
	ImpactRouterScript.reset()
	ImpactRouterScript.autoload_sinks("res://data_modules/core/impacts/")

	var sim_day: int = 27393
	var ws: Dictionary = {
		"metadata": {"current_sim_day": sim_day},
		"operations": {"leader_resident_id": "PLAYER"},
		"organizations": {
			"ORG:MIDLANDS_COOP": {"org_id": "ORG:MIDLANDS_COOP", "shift_time_spent": 0.0}
		},
		"districts": {"D_NORTH": {"district_id": "D_NORTH"}},
		"residents": {
			"101": {
				"resident_id": 101,
				"available_hours_week": "mo32tu32we32th32fr32sa00su00",
				"shift_time_spent": 40.0, # Exceeds 32 available lots on Wednesday
				"fatigue": 0.0
			}
		},
		"establishments": {
			1: {
				"establishment_id": 1,
				"district_id": "D_NORTH",
				"owner_org_id": "ORG:MIDLANDS_COOP",
				"manned_workers": 2,
				"shift_lots": 32,
				"lots_per_unit": 4
			},
			2: {
				"establishment_id": 2,
				"district_id": "D_NORTH",
				"owner_org_id": "ORG:MIDLANDS_COOP",
				"manned_workers": 1,
				"shift_lots": 32,
				"lots_per_unit": 4
			}
		}
	}

	var org_cap: Dictionary = OrgMandateManagerScript.compute_organization_daily_capacity(ws, "ORG:MIDLANDS_COOP", sim_day)
	if not bool(org_cap.get("ok", false)) or int(org_cap.get("effective_lots", 0)) != 96 or int(org_cap.get("unit_capacity", 0)) != 24:
		printerr("FAIL [Org Rollup]: Expected 96 lots / 24 units across 2 establishments, got %s" % str(org_cap))
		return false

	# Verify over-commitment triggers TIME_OVERCOMMITTED_FATIGUE_FALLOUT via cascade_impacts.json
	var events: Array = []
	var memos: Array[String] = []
	SimControllerScript._evaluate_cascade_impacts(ws, sim_day, "day", 1, events, memos)
	var fatigue_after: float = float(ws["residents"]["101"].get("fatigue", 0.0))
	if fatigue_after <= 0.0:
		printerr("FAIL [Overcommit Cascade]: Expected WORKER_FATIGUE > 0 when shift_time_spent (40) > available_lots_today (32), got %.2f" % fatigue_after)
		return false

	print("  PASS [4/4]: Organization lot rollup (96 lots / 24 units) and over-commitment fatigue cascade (fatigue=%.1f) verified." % fatigue_after)
	return true