# res://tests/test_skim_processor.gd
extends SceneTree

const _SkimProcessor = preload("res://systems/impacts/skim_processor.gd")
const _ImpactRouter = preload("res://systems/impacts/impact_router.gd")
const _UniversalMetricSink = preload("res://systems/impacts/universal_metric_sink.gd")

const STAFF_SKIM_PROFILE_PATH := "res://data_modules/crime/impacts/staff_skim/profile.json"
const BUY_SKIM_RULE_PATH := "res://data_modules/crime/verbs/buy/impacts/staff_skim.json"
const SELL_SKIM_RULE_PATH := "res://data_modules/crime/verbs/sell/impacts/staff_skim.json"
const COLLECT_FROM_SKIM_RULE_PATH := "res://data_modules/crime/verbs/collect_from/impacts/staff_skim.json"

func _init() -> void:
	print("\n--- [Test] Verifying SkimProcessor & Per-Verb Skim Rules ---")
	var failures: int = 0

	failures += _test_profile_and_willingness_refresh()
	failures += _test_take_from_source_flow()
	failures += _test_split_actor_credit_flow()
	failures += _test_fail_loud_guards()

	if failures > 0:
		printerr("--- [Test] SKIM PROCESSOR TESTS FAILED (%d failure(s)) ---" % failures)
		quit(1)
		return

	print("--- [Test] ALL SKIM PROCESSOR TESTS PASSED ---")
	quit(0)

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var raw: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(raw)
	return parsed if parsed is Dictionary else {}

func _register_staff_skim_sink() -> bool:
	var profile: Dictionary = _load_json(STAFF_SKIM_PROFILE_PATH)
	if profile.is_empty():
		printerr("FAIL: Could not load profile from %s" % STAFF_SKIM_PROFILE_PATH)
		return false
	var sink := _UniversalMetricSink.new(profile)
	_ImpactRouter.register_sink("STAFF_SKIM", sink)
	return _SkimProcessor.is_skim_metric("STAFF_SKIM")

func _build_base_world() -> Dictionary:
	return {
		"residents": {
			101: {
				"resident_id": 101,
				"name": "Low Loyalty Operative",
				"loyalty": 0.20,
				"employer_establishment_id": 201,
				"inventory": {
					"CASH": 0.0,
					"GOODS": 0.0
				}
			},
			102: {
				"resident_id": 102,
				"name": "High Loyalty Operative",
				"loyalty": 0.90,
				"employer_establishment_id": 201,
				"inventory": {
					"CASH": 0.0,
					"GOODS": 0.0
				}
			}
		},
		"establishments": {
			201: {
				"establishment_id": 201,
				"name": "Midlands Depot",
				"inventory": {
					"CASH": 500.0,
					"GOODS": 200.0
				}
			},
			202: {
				"establishment_id": 202,
				"name": "Supplier Yard",
				"inventory": {
					"CASH": 300.0,
					"GOODS": 150.0
				}
			}
		},
		"caches": {},
		"organizations": {}
	}

func _test_profile_and_willingness_refresh() -> int:
	if not _register_staff_skim_sink():
		return 1

	var world: Dictionary = _build_base_world()
	_SkimProcessor.refresh_turn_willingness(world)

	var w_low: float = float(world["residents"][101].get("skim_willingness", -1.0))
	var w_high: float = float(world["residents"][102].get("skim_willingness", -1.0))

	if not is_equal_approx(w_low, 80.0):
		printerr("FAIL [Willingness]: Expected loyalty 0.20 -> willingness 80.0, got %.2f" % w_low)
		return 1
	if not is_equal_approx(w_high, 10.0):
		printerr("FAIL [Willingness]: Expected loyalty 0.90 -> willingness 10.0, got %.2f" % w_high)
		return 1

	var buy_rule: Dictionary = _load_json(BUY_SKIM_RULE_PATH)
	var collect_rule: Dictionary = _load_json(COLLECT_FROM_SKIM_RULE_PATH)
	if buy_rule.is_empty() or collect_rule.is_empty():
		printerr("FAIL [Verb Rules]: Missing buy or collect_from staff_skim.json")
		return 1

	print("  PASS [1/4]: STAFF_SKIM profile mounted and turn willingness hydrated (80.0 vs 10.0).")
	return 0

func _test_take_from_source_flow() -> int:
	if not _register_staff_skim_sink():
		return 1

	var rule: Dictionary = _load_json(COLLECT_FROM_SKIM_RULE_PATH)
	if rule.is_empty():
		printerr("FAIL [TAKE_FROM_SOURCE]: Could not load %s" % COLLECT_FROM_SKIM_RULE_PATH)
		return 1

	var skimmed_any: bool = false
	for _i in range(60):
		var world: Dictionary = _build_base_world()
		world["residents"][101]["loyalty"] = 0.05
		_SkimProcessor.refresh_turn_willingness(world)

		var directive := {
			"assigned_to": 101,
			"source_id": 202,
			"item_id": "GOODS",
			"amount": 100.0
		}
		var out: Dictionary = _SkimProcessor.process_verb_impact(world, directive, rule, {"success": true})
		if bool(out.get("did_skim", false)):
			var amt: float = float(out.get("amount", 0.0))
			var actor_goods: float = float(world["residents"][101]["inventory"].get("GOODS", 0.0))
			var source_goods: float = float(world["establishments"][202]["inventory"].get("GOODS", 0.0))
			if amt <= 0.0 or not is_equal_approx(actor_goods, amt) or not is_equal_approx(source_goods, 150.0 - amt):
				printerr("FAIL [TAKE_FROM_SOURCE]: Inventory mismatch amount=%.4f actor=%.4f source=%.4f" % [amt, actor_goods, source_goods])
				return 1
			skimmed_any = true
			break

	if not skimmed_any:
		printerr("FAIL [TAKE_FROM_SOURCE]: Expected skim to trigger across 60 trials with loyalty=0.05.")
		return 1

	print("  PASS [2/4]: TAKE_FROM_SOURCE deducts from source and credits actor inventory.")
	return 0

func _test_split_actor_credit_flow() -> int:
	if not _register_staff_skim_sink():
		return 1

	var rule: Dictionary = _load_json(SELL_SKIM_RULE_PATH)
	if rule.is_empty():
		printerr("FAIL [SPLIT_ACTOR_CREDIT]: Could not load %s" % SELL_SKIM_RULE_PATH)
		return 1

	var split_verified: bool = false
	for _i in range(60):
		var world: Dictionary = _build_base_world()
		world["residents"][101]["loyalty"] = 0.05
		# Operative already holds 100.0 CASH post-sale before employer split
		world["residents"][101]["inventory"]["CASH"] = 100.0
		world["establishments"][201]["inventory"]["CASH"] = 500.0
		_SkimProcessor.refresh_turn_willingness(world)

		var directive := {
			"assigned_to": 101,
			"amount": 10.0,
			"unit_cost": 10.0
		}
		var out: Dictionary = _SkimProcessor.process_verb_impact(world, directive, rule, {"success": true})
		if bool(out.get("did_skim", false)):
			var skim_amt: float = float(out.get("amount", 0.0))
			var expected_employer_credit: float = 100.0 - skim_amt
			var actor_cash: float = float(world["residents"][101]["inventory"].get("CASH", 0.0))
			var emp_cash: float = float(world["establishments"][201]["inventory"].get("CASH", 0.0))
			if skim_amt <= 0.0 or not is_equal_approx(actor_cash, 100.0 - expected_employer_credit) or not is_equal_approx(emp_cash, 500.0 + expected_employer_credit):
				printerr("FAIL [SPLIT_ACTOR_CREDIT]: Split mismatch skim=%.4f actor_cash=%.4f emp_cash=%.4f" % [skim_amt, actor_cash, emp_cash])
				return 1
			split_verified = true
			break

	if not split_verified:
		printerr("FAIL [SPLIT_ACTOR_CREDIT]: Expected split skim to trigger across 60 trials with loyalty=0.05.")
		return 1

	print("  PASS [3/4]: SPLIT_ACTOR_CREDIT retains skimmed share for actor and transfers net remainder to employer.")
	return 0

func _test_fail_loud_guards() -> int:
	if not _register_staff_skim_sink():
		return 1

	var rule: Dictionary = _load_json(BUY_SKIM_RULE_PATH)
	if rule.is_empty():
		printerr("FAIL [Fail-Loud]: Could not load %s" % BUY_SKIM_RULE_PATH)
		return 1

	# 1. Missing required directive volume_fields ("amount") must fail loudly (0 skimmed)
	var world_missing_vol: Dictionary = _build_base_world()
	world_missing_vol["residents"][101]["loyalty"] = 0.0
	world_missing_vol["residents"][101]["skim_willingness"] = 100.0
	var out_missing_vol: Dictionary = _SkimProcessor.process_verb_impact(
		world_missing_vol,
		{"assigned_to": 101, "supplier_id": 202, "item_id": "GOODS"},
		rule,
		{"success": true}
	)
	if bool(out_missing_vol.get("did_skim", false)) or float(out_missing_vol.get("amount", 0.0)) > 0.0:
		printerr("FAIL [Fail-Loud]: Missing directive 'amount' should not silently skim.")
		return 1

	# 2. Unhydrated willingness field must fail loudly
	var world_unhydrated: Dictionary = _build_base_world()
	world_unhydrated["residents"][101]["loyalty"] = 0.0
	var out_unhydrated: Dictionary = _SkimProcessor.process_verb_impact(
		world_unhydrated,
		{"assigned_to": 101, "supplier_id": 202, "item_id": "GOODS", "amount": 50.0},
		rule,
		{"success": true}
	)
	if str(out_unhydrated.get("reason", "")) != "willingness_unhydrated":
		printerr("FAIL [Fail-Loud]: Expected reason 'willingness_unhydrated', got '%s'" % str(out_unhydrated.get("reason", "")))
		return 1

	# 3. SPLIT_ACTOR_CREDIT with insufficient post-action actor inventory must fail loudly
	var sell_rule: Dictionary = _load_json(SELL_SKIM_RULE_PATH)
	var world_short_credit: Dictionary = _build_base_world()
	world_short_credit["residents"][101]["loyalty"] = 0.0
	world_short_credit["residents"][101]["skim_willingness"] = 100.0
	world_short_credit["residents"][101]["inventory"]["CASH"] = 25.0
	var out_short_credit: Dictionary = _SkimProcessor.process_verb_impact(
		world_short_credit,
		{"assigned_to": 101, "amount": 10.0, "unit_cost": 10.0},
		sell_rule,
		{"success": true}
	)
	if bool(out_short_credit.get("did_skim", false)) or float(out_short_credit.get("amount", 0.0)) > 0.0:
		printerr("FAIL [Fail-Loud]: Insufficient post-action actor CASH should fail loudly without skimming.")
		return 1

	print("  PASS [4/4]: Fail-loud guards enforced for missing volume params, unhydrated willingness, and short credit.")
	return 0