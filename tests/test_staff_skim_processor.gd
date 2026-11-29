extends SceneTree

const ConditionEvaluatorScript = preload("res://systems/condition_evaluator.gd")
const StaffSkimProcessorScript = preload("res://systems/impacts/staff_skim_processor.gd")

func _init() -> void:
	var passed: bool = true
	passed = passed and test_calculation_rules()
	passed = passed and test_turn_start_willingness()
	passed = passed and test_action_rule_coverage()
	passed = passed and test_source_and_recipient_flows()
	passed = passed and test_actor_credit_split()
	if passed:
		print("--- STAFF SKIM PROCESSOR TESTS PASSED ---")
		quit(0)
	else:
		printerr("--- STAFF SKIM PROCESSOR TESTS FAILED ---")
		quit(1)

func test_calculation_rules() -> bool:
	var max_fraction: float = ConditionEvaluatorScript.calculate_log_threshold_fraction(0.0, 0.6, 0.25, 9.0)
	var threshold_fraction: float = ConditionEvaluatorScript.calculate_log_threshold_fraction(0.6, 0.6, 0.25, 9.0)
	var mid_fraction: float = ConditionEvaluatorScript.calculate_log_threshold_fraction(0.3, 0.6, 0.25, 9.0)
	var expected_mid: float = 0.25 * log(5.5) / log(10.0)
	if not is_equal_approx(max_fraction, 0.25) or threshold_fraction != 0.0:
		printerr("FAIL: Skim fraction did not respect the maximum and loyalty threshold.")
		return false
	if not is_equal_approx(mid_fraction, expected_mid):
		printerr("FAIL: Logarithmic skim fraction is incorrect.")
		return false
	if not ConditionEvaluatorScript.roll_probability(1.0) or ConditionEvaluatorScript.roll_probability(0.0):
		printerr("FAIL: Probability endpoints are not deterministic.")
		return false
	print("PASS: Inverse loyalty, logarithmic fraction, and probability endpoints.")
	return true

func test_turn_start_willingness() -> bool:
	var world_state: Dictionary = {
		"residents": {
			"low_loyalty": {"loyalty": 0.25, "inventory": {}},
			"high_loyalty": {"loyalty": 0.8, "inventory": {}}
		}
	}
	StaffSkimProcessorScript.refresh_turn_willingness(world_state)
	if not is_equal_approx(float(world_state["residents"]["low_loyalty"]["skim_willingness"]), 75.0):
		printerr("FAIL: Low loyalty did not map to 75% skim willingness.")
		return false
	if not is_equal_approx(float(world_state["residents"]["high_loyalty"]["skim_willingness"]), 20.0):
		printerr("FAIL: High loyalty did not map to 20% skim willingness.")
		return false
	print("PASS: Turn-start willingness is the inverse of loyalty on a 0-100 scale.")
	return true

func test_action_rule_coverage() -> bool:
	var file := FileAccess.open("res://data_modules/core/impacts/staff_skim.json", FileAccess.READ)
	if file == null:
		printerr("FAIL: Could not read staff_skim.json.")
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		printerr("FAIL: staff_skim.json is not a JSON object.")
		return false
	var actions: Dictionary = parsed.get("actions", {})
	for verb in [
		"BUY", "COLLECT_FROM", "COLLECT_OBLIGATION", "ENCASH_INSTRUMENT",
		"MAKE", "GIVE", "RECEIVE", "RETRIEVE_ITEMS", "SECRETE_ITEMS",
		"SELL", "STORE_ITEMS", "WITHDRAW_ITEMS"
	]:
		if not actions.has(verb):
			printerr("FAIL: No staff-skim action rule configured for %s." % verb)
			return false
	print("PASS: All twelve eligible action rules are configured.")
	return true

func test_source_and_recipient_flows() -> bool:
	var world_state: Dictionary = {
		"residents": {
			"worker": {
				"loyalty": 0.0,
				"skim_willingness": 100.0,
				"inventory": {"WHEAT": 8.0, "TOOLS": 0.0}
			}
		},
		"establishments": {
			"supplier": {"inventory": {"WHEAT": 12.0}},
			"recipient": {"inventory": {"TOOLS": 10.0}}
		},
		"caches": {}
	}
	var buy_result: Dictionary = StaffSkimProcessorScript.process_action(
		world_state,
		{"assigned_to": "worker", "supplier_id": "supplier", "item_id": "WHEAT", "amount": 8.0},
		"BUY",
		{"success": true}
	)
	if not buy_result.get("did_skim", false):
		printerr("FAIL: BUY did not skim from configured source stock.")
		return false
	if not is_equal_approx(float(world_state["residents"]["worker"]["inventory"]["WHEAT"]), 10.0):
		printerr("FAIL: BUY source-stock flow did not credit the worker.")
		return false
	if not is_equal_approx(float(world_state["establishments"]["supplier"]["inventory"]["WHEAT"]), 10.0):
		printerr("FAIL: BUY source-stock flow did not debit the supplier.")
		return false

	var give_result: Dictionary = StaffSkimProcessorScript.process_action(
		world_state,
		{"assigned_to": "worker", "recipient_id": "recipient", "item_id": "TOOLS", "amount": 10.0},
		"GIVE",
		{"success": true}
	)
	if not give_result.get("did_skim", false):
		printerr("FAIL: GIVE did not recover the configured recipient share.")
		return false
	if not is_equal_approx(float(world_state["residents"]["worker"]["inventory"]["TOOLS"]), 2.5):
		printerr("FAIL: GIVE recipient-share flow did not credit the worker.")
		return false
	if not is_equal_approx(float(world_state["establishments"]["recipient"]["inventory"]["TOOLS"]), 7.5):
		printerr("FAIL: GIVE recipient-share flow did not reduce the recipient transfer.")
		return false
	print("PASS: Source-stock and recipient-share actions transfer no more than 25% of declared volume.")
	return true

func test_actor_credit_split() -> bool:
	var world_state: Dictionary = {
		"residents": {
			"worker": {
				"loyalty": 0.0,
				"skim_willingness": 100.0,
				"employer_establishment_id": "employer",
				"inventory": {"ROLLUP": 1.0, "CASH": 10.0}
			}
		},
		"establishments": {
			"employer": {"inventory": {"ROLLUP": 0.0, "CASH": 0.0}}
		},
		"caches": {}
	}
	var make_result: Dictionary = StaffSkimProcessorScript.process_action(
		world_state,
		{"assigned_to": "worker", "target_item": "ROLLUP", "amount": 1.0},
		"MAKE",
		{"success": true}
	)
	if not make_result.get("did_skim", false):
		printerr("FAIL: MAKE output was not split between worker and employer.")
		return false
	if not is_equal_approx(float(world_state["residents"]["worker"]["inventory"]["ROLLUP"]), 0.25):
		printerr("FAIL: MAKE did not retain the 25% skim for the worker.")
		return false
	if not is_equal_approx(float(world_state["establishments"]["employer"]["inventory"]["ROLLUP"]), 0.75):
		printerr("FAIL: MAKE did not send the remaining output to the employer.")
		return false

	var sell_result: Dictionary = StaffSkimProcessorScript.process_action(
		world_state,
		{"assigned_to": "worker", "amount": 2.0, "unit_cost": 5.0},
		"SELL",
		{"success": true}
	)
	if not sell_result.get("did_skim", false):
		printerr("FAIL: SELL revenue was not split between worker and employer.")
		return false
	if not is_equal_approx(float(world_state["residents"]["worker"]["inventory"]["CASH"]), 2.5):
		printerr("FAIL: SELL did not retain 25% of the declared revenue for the worker.")
		return false
	if not is_equal_approx(float(world_state["establishments"]["employer"]["inventory"]["CASH"]), 7.5):
		printerr("FAIL: SELL did not send the remaining revenue to the employer.")
		return false

	world_state["residents"]["worker"]["inventory"]["CASH"] = 22.5
	var encash_result: Dictionary = StaffSkimProcessorScript.process_action(
		world_state,
		{"assigned_to": "worker", "mail_id": 25},
		"ENCASH_INSTRUMENT",
		{
			"success": true,
			"verb_impacts": {"OBLIGATION": {"encashed_amount": 20.0}}
		}
	)
	if not encash_result.get("did_skim", false):
		printerr("FAIL: ENCASH_INSTRUMENT cash was not split.")
		return false
	if not is_equal_approx(float(world_state["residents"]["worker"]["inventory"]["CASH"]), 7.5):
		printerr("FAIL: ENCASH_INSTRUMENT did not retain the 25% skim for the worker.")
		return false
	if not is_equal_approx(float(world_state["establishments"]["employer"]["inventory"]["CASH"]), 22.5):
		printerr("FAIL: ENCASH_INSTRUMENT did not send the remainder to the employer.")
		return false
	print("PASS: MAKE output, SELL revenue, and encashments are split by the configured rules.")
	return true
