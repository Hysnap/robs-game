# res://systems/impacts/skim_processor.gd
class_name SkimProcessor
extends RefCounted

const _ImpactRouter = preload("res://systems/impacts/impact_router.gd")
const _ConditionEvaluator = preload("res://systems/condition_evaluator.gd")
const _ActionPipelineHelpers = preload("res://systems/action_pipeline/action_pipeline_helpers.gd")

const CANONICAL_POOLS: Array[String] = ["residents", "establishments", "caches", "organizations"]

## Returns true when metric_id is backed by a mounted sink declaring 'skim_config'
static func is_skim_metric(metric_id: String) -> bool:
	var sink: Variant = _ImpactRouter.get_sink(metric_id.to_upper().strip_edges())
	if sink == null or not sink.has_method("get_profile"):
		return false
	var profile: Dictionary = sink.get_profile()
	return profile.has("skim_config") and profile["skim_config"] is Dictionary

## Refreshes turn-start willingness (inverse loyalty) for every mounted skim metric profile
static func refresh_turn_willingness(world_state: Dictionary) -> void:
	var sinks: Dictionary = _ImpactRouter.get_all_sinks()
	if sinks.is_empty():
		return

	var residents: Dictionary = world_state.get("residents", {})
	if residents.is_empty():
		return

	for metric_key in sinks.keys():
		var sink: Variant = sinks[metric_key]
		if sink == null or not sink.has_method("get_profile"):
			continue
		var profile: Dictionary = sink.get_profile()
		var skim_cfg: Variant = profile.get("skim_config", null)
		if not (skim_cfg is Dictionary):
			continue

		var willingness_rules: Dictionary = skim_cfg.get("willingness", {})
		var loyalty_field: String = str(willingness_rules.get("loyalty_field", "")).strip_edges()
		var state_field: String = str(willingness_rules.get("state_field", profile.get("state_field", ""))).strip_edges()
		var scale: float = float(willingness_rules.get("scale", 0.0))
		if loyalty_field.is_empty() or state_field.is_empty() or scale <= 0.0:
			push_error("[SkimProcessor] FAIL_LOUD: Invalid willingness settings in profile '%s'." % str(metric_key))
			continue

		var elig_filter: Dictionary = skim_cfg.get("eligibility_filter", {})
		for resident_key in residents.keys():
			var resident: Variant = residents[resident_key]
			if not (resident is Dictionary) or not resident.has(loyalty_field):
				continue
			if not _matches_actor_eligibility(resident, elig_filter):
				continue
			var loyalty: float = float(resident[loyalty_field])
			var likelihood: float = _ConditionEvaluator.calculate_inverse_ratio(loyalty)
			resident[state_field] = _ConditionEvaluator.ratio_to_scale(likelihood, scale)

## Executes a per-verb skim impact rule (e.g. data_modules/crime/verbs/<verb>/impacts/staff_skim.json)
static func process_verb_impact(
	world_state: Dictionary,
	directive: Dictionary,
	impact_cfg: Dictionary,
	action_result: Dictionary
) -> Dictionary:
	if not bool(action_result.get("success", false)):
		return {}

	var metric_id: String = str(impact_cfg.get("metric_id", "")).to_upper().strip_edges()
	var sink: Variant = _ImpactRouter.get_sink(metric_id)
	if sink == null or not sink.has_method("get_profile"):
		push_error("[SkimProcessor] FAIL_LOUD: Skim metric '%s' is not mounted in ImpactRouter." % metric_id)
		return {"attempted": false, "reason": "unmounted_skim_metric"}

	var profile: Dictionary = sink.get_profile()
	var skim_cfg: Variant = profile.get("skim_config", null)
	if not (skim_cfg is Dictionary):
		push_error("[SkimProcessor] FAIL_LOUD: Profile '%s' missing 'skim_config'." % metric_id)
		return {"attempted": false, "reason": "missing_skim_config"}

	var raw_actor: Variant = directive.get(
		"assigned_to",
		directive.get("assigned_agent", directive.get("initiator_id", null))
	)
	var actor_id: int = _to_entity_int_key(raw_actor)
	if actor_id < 0:
		push_error("[SkimProcessor] FAIL_LOUD: Invalid or missing numeric actor id '%s'." % str(raw_actor))
		return {"attempted": false, "reason": "invalid_actor_id"}

	var residents: Dictionary = world_state.get("residents", {})
	if not residents.has(actor_id) or not (residents[actor_id] is Dictionary):
		return {"attempted": false, "reason": "actor_not_resident"}
	var actor: Dictionary = residents[actor_id]

	var elig_filter: Dictionary = skim_cfg.get("eligibility_filter", {})
	if not _matches_actor_eligibility(actor, elig_filter):
		return {"attempted": false, "reason": "actor_ineligible"}

	var willingness_rules: Dictionary = skim_cfg.get("willingness", {})
	var loyalty_field: String = str(willingness_rules.get("loyalty_field", "")).strip_edges()
	var state_field: String = str(willingness_rules.get("state_field", profile.get("state_field", ""))).strip_edges()
	var scale: float = float(willingness_rules.get("scale", 0.0))
	if loyalty_field.is_empty() or state_field.is_empty() or scale <= 0.0:
		push_error("[SkimProcessor] FAIL_LOUD: Invalid willingness config on profile '%s'." % metric_id)
		return {"attempted": false, "reason": "invalid_willingness_config"}

	if not actor.has(loyalty_field):
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%d' missing loyalty field '%s'." % [actor_id, loyalty_field])
		return {"attempted": false, "reason": "loyalty_unavailable"}
	if not actor.has(state_field):
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%d' missing hydrated willingness field '%s'." % [actor_id, state_field])
		return {"attempted": false, "reason": "willingness_unhydrated"}

	var loyalty: float = float(actor[loyalty_field])
	var willingness: float = float(actor[state_field])
	var probability: float = _ConditionEvaluator.scale_to_ratio(willingness, scale)
	if not _ConditionEvaluator.roll_probability(probability):
		return {"attempted": true, "did_skim": false, "metric_id": metric_id, "probability": probability}

	var calculation_rules: Dictionary = skim_cfg.get("calculation", {})
	var fraction: float = _ConditionEvaluator.calculate_log_threshold_fraction(
		loyalty,
		float(calculation_rules.get("threshold_loyalty", 0.0)),
		float(calculation_rules.get("maximum_fraction", 0.0)),
		float(calculation_rules.get("curve_scale", 0.0))
	)
	var volume: float = _resolve_volume(impact_cfg, directive, action_result)
	if volume <= 0.0 or fraction <= 0.0:
		return {
			"attempted": true,
			"did_skim": false,
			"metric_id": metric_id,
			"probability": probability,
			"fraction": fraction
		}

	var item_id: String = str(impact_cfg.get("item_id", "")).strip_edges()
	if item_id.is_empty():
		var item_field: String = str(impact_cfg.get("item_field", "")).strip_edges()
		item_id = str(directive.get(item_field, "")).strip_edges() if not item_field.is_empty() else ""
	if item_id.is_empty():
		push_error("[SkimProcessor] FAIL_LOUD: No item configured or provided for '%s'." % metric_id)
		return {"attempted": true, "did_skim": false, "metric_id": metric_id, "reason": "item_unavailable"}
	item_id = item_id.to_upper()

	var flow: String = str(impact_cfg.get("flow", "")).strip_edges()
	var skimmed_amount: float = 0.0
	match flow:
		"TAKE_FROM_SOURCE", "RECOVER_FROM_RECIPIENT":
			skimmed_amount = _transfer_from_entity(
				world_state,
				directive,
				actor_id,
				impact_cfg,
				item_id,
				volume,
				fraction
			)
		"SPLIT_ACTOR_CREDIT":
			skimmed_amount = _split_actor_credit(
				world_state,
				actor_id,
				actor,
				impact_cfg,
				item_id,
				volume,
				fraction
			)
		_:
			push_error("[SkimProcessor] FAIL_LOUD: Unknown flow '%s' on '%s'." % [flow, metric_id])
			return {"attempted": true, "did_skim": false, "metric_id": metric_id, "reason": "invalid_flow"}

	return {
		"attempted": true,
		"did_skim": skimmed_amount > 0.0,
		"metric_id": metric_id,
		"probability": probability,
		"fraction": fraction,
		"amount": skimmed_amount,
		"item_id": item_id,
		"flow": flow
	}

static func _to_entity_int_key(raw_id: Variant) -> int:
	if raw_id == null:
		return -1
	if typeof(raw_id) == TYPE_INT:
		return int(raw_id)
	if typeof(raw_id) == TYPE_FLOAT:
		var f: float = float(raw_id)
		return int(f) if is_equal_approx(f, floor(f)) else -1
	if typeof(raw_id) == TYPE_STRING:
		var s: String = str(raw_id).strip_edges()
		if s.is_valid_int():
			return s.to_int()
	return -1

static func _matches_actor_eligibility(actor: Dictionary, elig_filter: Dictionary) -> bool:
	if elig_filter.is_empty():
		return true
	for k in elig_filter.keys():
		var field_name := str(k)
		if not actor.has(field_name):
			return false
		var expected: Variant = elig_filter[k]
		var actual: Variant = actor[field_name]
		if expected is Array:
			if not expected.has(actual) and not expected.has(str(actual)):
				return false
		elif str(actual) != str(expected):
			return false
	return true

static func _transfer_from_entity(
	world_state: Dictionary,
	directive: Dictionary,
	actor_id: int,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var entity_field: String = str(rule.get("entity_field", "")).strip_edges()
	var raw_entity_id: Variant = directive.get(entity_field, null)
	var entity_id: int = _to_entity_int_key(raw_entity_id)
	if entity_field.is_empty() or entity_id < 0:
		push_error("[SkimProcessor] FAIL_LOUD: Missing or non-numeric source entity '%s' ('%s')." % [entity_field, str(raw_entity_id)])
		return 0.0
	if entity_id == actor_id:
		return 0.0

	if not _entity_exists(world_state, entity_id) or not _entity_exists(world_state, actor_id):
		return 0.0
	var source_inventory: Dictionary = _ActionPipelineHelpers.get_entity_inventory(world_state, entity_id)
	var available: float = float(source_inventory.get(item_id, 0.0))
	var amount: float = _ConditionEvaluator.calculate_ratio_amount(volume, fraction, available)
	if amount <= 0.0:
		return 0.0
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, entity_id, item_id, -amount)
	_ActionPipelineHelpers.mutate_inventory_pool(world_state, actor_id, item_id, amount)
	return amount

static func _split_actor_credit(
	world_state: Dictionary,
	actor_id: int,
	actor: Dictionary,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var destination_id: int = -1
	var destination: String = str(rule.get("destination", "")).strip_edges()
	if destination == "ACTOR_EMPLOYER":
		for employer_field in ["employer_establishment_id", "primary_employer_establishment_id", "work_establishment_id"]:
			var candidate_id: int = _to_entity_int_key(actor.get(employer_field, null))
			if candidate_id > 0:
				destination_id = candidate_id
				break
	elif destination == "ACTOR_ORG":
		for org_field in ["employer_org_id", "org_id", "primary_org_id"]:
			var candidate_id: int = _to_entity_int_key(actor.get(org_field, null))
			if candidate_id > 0:
				destination_id = candidate_id
				break
	elif not destination.is_empty():
		destination_id = _to_entity_int_key(actor.get(destination, null))

	if destination_id <= 0 or destination_id == actor_id:
		return 0.0

	if not _entity_exists(world_state, actor_id) or not _entity_exists(world_state, destination_id):
		return 0.0
	var actor_inventory: Dictionary = _ActionPipelineHelpers.get_entity_inventory(world_state, actor_id)
	var available: float = float(actor_inventory.get(item_id, 0.0))
	if available < volume:
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%d' holds %.2f of '%s' (expected >= %.2f post-action credit)." % [actor_id, available, item_id, volume])
		return 0.0

	var skim_amount: float = _ConditionEvaluator.calculate_ratio_amount(volume, fraction, available)
	var net_amount: float = _ConditionEvaluator.calculate_remainder(volume, skim_amount)
	if net_amount > 0.0:
		_ActionPipelineHelpers.mutate_inventory_pool(world_state, actor_id, item_id, -net_amount)
		_ActionPipelineHelpers.mutate_inventory_pool(world_state, destination_id, item_id, net_amount)
	return skim_amount

static func _resolve_volume(rule: Dictionary, directive: Dictionary, action_result: Dictionary) -> float:
	if rule.get("result_path") is Array:
		var current: Variant = action_result
		for key in rule["result_path"]:
			if not (current is Dictionary) or not current.has(key):
				push_error("[SkimProcessor] FAIL_LOUD: Missing result value at %s." % str(rule["result_path"]))
				return 0.0
			current = current[key]
		var result_volume: float = float(current)
		if result_volume < 0.0:
			push_error("[SkimProcessor] FAIL_LOUD: Result volume cannot be negative.")
			return 0.0
		return result_volume

	var fields: Variant = rule.get("volume_fields", [])
	if not (fields is Array) or fields.is_empty():
		push_error("[SkimProcessor] FAIL_LOUD: Missing volume configuration.")
		return 0.0
	var values: Array = []
	for field in fields:
		var field_name: String = str(field)
		if directive.has(field_name):
			values.append(directive[field_name])
		else:
			push_error("[SkimProcessor] FAIL_LOUD: Missing required directive volume parameter '%s'." % field_name)
			return 0.0
	return _ConditionEvaluator.multiply_non_negative_values(values)

static func _entity_exists(world_state: Dictionary, entity_id: int) -> bool:
	if entity_id < 0:
		return false
	for pool_name in CANONICAL_POOLS:
		var pool: Dictionary = world_state.get(pool_name, {})
		if pool.has(entity_id):
			return true
	return false