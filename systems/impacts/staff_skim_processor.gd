extends RefCounted

const RULES_PATH: String = "res://data_modules/core/impacts/staff_skim.json"
const _ConditionEvaluator = preload("res://systems/condition_evaluator.gd")
const _ActionPipelineHelpers = preload("res://systems/action_pipeline/action_pipeline_helpers.gd")

static var _rules_cache: Dictionary = {}

static func refresh_turn_willingness(world_state: Dictionary) -> void:
	var rules: Dictionary = _load_rules()
	var willingness_rules: Dictionary = rules.get("willingness", {})
	var loyalty_field: String = str(willingness_rules.get("loyalty_field", ""))
	var state_field: String = str(willingness_rules.get("state_field", ""))
	var scale: float = float(willingness_rules.get("scale", 0.0))
	if loyalty_field.is_empty() or state_field.is_empty() or scale <= 0.0:
		push_error("[StaffSkimProcessor] FAIL_LOUD: Invalid willingness settings in %s." % RULES_PATH)
		return

	var residents: Dictionary = world_state.get("residents", {})
	for resident_id in residents.keys():
		var resident: Variant = residents[resident_id]
		if not resident is Dictionary or not resident.has(loyalty_field):
			continue
		var loyalty: float = float(resident[loyalty_field])
		var likelihood: float = _ConditionEvaluator.calculate_inverse_ratio(loyalty)
		resident[state_field] = _ConditionEvaluator.ratio_to_scale(likelihood, scale)

static func process_action(
	world_state: Dictionary,
	directive: Dictionary,
	verb_token: String,
	action_result: Dictionary
) -> Dictionary:
	var rules: Dictionary = _load_rules()
	var action_rules: Dictionary = rules.get("actions", {})
	var rule: Variant = action_rules.get(verb_token.to_upper().strip_edges())
	if not rule is Dictionary:
		return {}
	if not action_result.get("success", false):
		return {}

	var actor_id: String = str(directive.get(
		"assigned_to",
		directive.get("assigned_agent", directive.get("initiator_id", "PLAYER"))
	))
	var actor_key: Variant = _ActionPipelineHelpers.normalize_entity_key(actor_id)
	var residents: Dictionary = world_state.get("residents", {})
	var actor: Variant = residents.get(actor_key, residents.get(actor_id))
	if not actor is Dictionary:
		return {"attempted": false, "reason": "actor_not_resident"}

	var willingness_rules: Dictionary = rules.get("willingness", {})
	var loyalty_field: String = str(willingness_rules.get("loyalty_field", "loyalty"))
	var state_field: String = str(willingness_rules.get("state_field", "skim_willingness"))
	var scale: float = float(willingness_rules.get("scale", 100.0))
	if not actor.has(loyalty_field):
		return {"attempted": false, "reason": "loyalty_unavailable"}
	var loyalty: float = float(actor[loyalty_field])
	var willingness: float = float(actor.get(
		state_field,
		_ConditionEvaluator.ratio_to_scale(
			_ConditionEvaluator.calculate_inverse_ratio(loyalty),
			scale
		)
	))
	var probability: float = _ConditionEvaluator.scale_to_ratio(willingness, scale)
	if not _ConditionEvaluator.roll_probability(probability):
		return {"attempted": true, "did_skim": false, "probability": probability}

	var calculation_rules: Dictionary = rules.get("calculation", {})
	var fraction: float = _ConditionEvaluator.calculate_log_threshold_fraction(
		loyalty,
		float(calculation_rules.get("threshold_loyalty", 0.0)),
		float(calculation_rules.get("maximum_fraction", 0.0)),
		float(calculation_rules.get("curve_scale", 0.0))
	)
	var volume: float = _resolve_volume(rule, directive, action_result)
	if volume <= 0.0 or fraction <= 0.0:
		return {
			"attempted": true,
			"did_skim": false,
			"probability": probability,
			"fraction": fraction
		}

	var item_id: String = str(rule.get("item_id", ""))
	if item_id.is_empty():
		var item_field: String = str(rule.get("item_field", ""))
		item_id = str(directive.get(item_field, "")) if not item_field.is_empty() else ""
	if item_id.is_empty():
		push_error("[StaffSkimProcessor] FAIL_LOUD: No item configured for %s." % verb_token)
		return {"attempted": true, "did_skim": false, "reason": "item_unavailable"}
	item_id = item_id.to_upper().strip_edges()

	var flow: String = str(rule.get("flow", ""))
	var skimmed_amount: float = 0.0
	match flow:
		"TAKE_FROM_SOURCE", "RECOVER_FROM_RECIPIENT":
			skimmed_amount = _transfer_from_entity(
				world_state,
				directive,
				actor_id,
				rule,
				item_id,
				volume,
				fraction
			)
		"SPLIT_ACTOR_CREDIT":
			skimmed_amount = _split_actor_credit(
				world_state,
				actor_id,
				actor,
				rule,
				item_id,
				volume,
				fraction
			)
		_:
			push_error("[StaffSkimProcessor] FAIL_LOUD: Unknown flow '%s' for %s." % [flow, verb_token])
			return {"attempted": true, "did_skim": false, "reason": "invalid_flow"}

	return {
		"attempted": true,
		"did_skim": skimmed_amount > 0.0,
		"probability": probability,
		"fraction": fraction,
		"amount": skimmed_amount,
		"item_id": item_id,
		"flow": flow
	}

static func _transfer_from_entity(
	world_state: Dictionary,
	directive: Dictionary,
	actor_id: String,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var entity_field: String = str(rule.get("entity_field", ""))
	var entity_id: Variant = directive.get(entity_field, null)
	if entity_field.is_empty() or entity_id == null or str(entity_id).is_empty():
		push_error("[StaffSkimProcessor] FAIL_LOUD: Missing source entity '%s'." % entity_field)
		return 0.0
	if str(entity_id) == actor_id:
		return 0.0

	var source_inventory: Dictionary = _ActionPipelineHelpers.get_entity_inventory(world_state, entity_id)
	if not _entity_exists(world_state, entity_id) or not _entity_exists(world_state, actor_id):
		return 0.0
	var available: float = float(source_inventory.get(item_id, 0.0))
	var amount: float = _ConditionEvaluator.calculate_ratio_amount(volume, fraction, available)
	if amount <= 0.0:
		return 0.0
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, entity_id, item_id, -amount)
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, actor_id, item_id, amount)
	return amount

static func _split_actor_credit(
	world_state: Dictionary,
	actor_id: String,
	actor: Dictionary,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var destination_id: Variant = null
	var destination: String = str(rule.get("destination", ""))
	if destination == "ACTOR_EMPLOYER":
		for employer_field in ["employer_establishment_id", "primary_employer_establishment_id", "work_establishment_id"]:
			var employer_id: Variant = actor.get(employer_field, null)
			if employer_id != null and not str(employer_id).is_empty() and str(employer_id) != "0":
				destination_id = employer_id
				break
	elif not destination.is_empty():
		destination_id = actor.get(destination)
	if destination_id == null or str(destination_id).is_empty() or str(destination_id) == "0":
		return 0.0
	if str(destination_id) == actor_id:
		return 0.0

	var actor_inventory: Dictionary = _ActionPipelineHelpers.get_entity_inventory(world_state, actor_id)
	_ActionPipelineHelpers.get_entity_inventory(world_state, destination_id)
	if not _entity_exists(world_state, actor_id) or not _entity_exists(world_state, destination_id):
		return 0.0
	var skim_amount: float = _ConditionEvaluator.calculate_ratio_amount(volume, fraction)
	var net_amount: float = _ConditionEvaluator.calculate_remainder(volume, skim_amount)
	var transfer_amount: float = _ConditionEvaluator.calculate_ratio_amount(
		net_amount,
		1.0,
		float(actor_inventory.get(item_id, 0.0))
	)
	if transfer_amount <= 0.0:
		return 0.0
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, actor_id, item_id, -transfer_amount)
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, destination_id, item_id, transfer_amount)
	return _ConditionEvaluator.calculate_remainder(volume, transfer_amount)

static func _resolve_volume(rule: Dictionary, directive: Dictionary, action_result: Dictionary) -> float:
	if rule.get("result_path") is Array:
		var current: Variant = action_result
		for key in rule["result_path"]:
			if not current is Dictionary or not current.has(key):
				push_error("[StaffSkimProcessor] FAIL_LOUD: Missing result value at %s." % str(rule["result_path"]))
				return 0.0
			current = current[key]
		var result_volume: float = float(current)
		if result_volume < 0.0:
			push_error("[StaffSkimProcessor] FAIL_LOUD: Result volume cannot be negative.")
			return 0.0
		return result_volume

	var fields: Variant = rule.get("volume_fields", [])
	if not fields is Array or fields.is_empty():
		push_error("[StaffSkimProcessor] FAIL_LOUD: Missing volume configuration.")
		return 0.0
	var values: Array = []
	var defaults: Dictionary = rule.get("volume_defaults", {})
	for field in fields:
		var field_name: String = str(field)
		if directive.has(field_name):
			values.append(directive[field_name])
		elif defaults.has(field_name):
			values.append(defaults[field_name])
		else:
			push_error("[StaffSkimProcessor] FAIL_LOUD: Missing volume parameter '%s'." % str(field))
			return 0.0
	return _ConditionEvaluator.multiply_non_negative_values(values)

static func _entity_exists(world_state: Dictionary, entity_id: Variant) -> bool:
	var key: Variant = _ActionPipelineHelpers.normalize_entity_key(entity_id)
	for pool_name in ["residents", "establishments", "caches"]:
		var pool: Dictionary = world_state.get(pool_name, {})
		if pool.has(key) or pool.has(str(key)):
			return true
	return false

static func _load_rules() -> Dictionary:
	if not _rules_cache.is_empty():
		return _rules_cache
	if not FileAccess.file_exists(RULES_PATH):
		push_error("[StaffSkimProcessor] FAIL_LOUD: Missing rules file %s." % RULES_PATH)
		return {}
	var file := FileAccess.open(RULES_PATH, FileAccess.READ)
	if file == null:
		push_error("[StaffSkimProcessor] FAIL_LOUD: Could not read %s." % RULES_PATH)
		return {}
	var parser := JSON.new()
	var parse_error: Error = parser.parse(file.get_as_text())
	if parse_error != OK or not parser.data is Dictionary:
		push_error(
			"[StaffSkimProcessor] FAIL_LOUD: Invalid rules JSON in %s at line %d: %s" %
			[RULES_PATH, parser.get_error_line(), parser.get_error_message()]
		)
		return {}
	var parsed_rules: Dictionary = parser.data
	_rules_cache = parsed_rules
	return _rules_cache
