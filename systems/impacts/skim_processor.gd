# res://systems/impacts/skim_processor.gd
class_name SkimProcessor
extends RefCounted

const _ImpactRouter = preload("res://systems/impacts/impact_router.gd")
const _ConditionEvaluator = preload("res://systems/condition_evaluator.gd")
const _ActionPipelineHelpers = preload("res://systems/action_pipeline/action_pipeline_helpers.gd")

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
		for resident_id in residents.keys():
			var resident: Variant = residents[resident_id]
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

	var actor_id: String = str(directive.get(
		"assigned_to",
		directive.get("assigned_agent", directive.get("initiator_id", "PLAYER"))
	)).strip_edges()
	var actor_key: Variant = _ActionPipelineHelpers.normalize_entity_key(actor_id)
	var residents: Dictionary = world_state.get("residents", {})
	var actor: Variant = residents.get(actor_key, residents.get(actor_id))
	if not (actor is Dictionary):
		return {"attempted": false, "reason": "actor_not_resident"}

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
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%s' missing loyalty field '%s'." % [actor_id, loyalty_field])
		return {"attempted": false, "reason": "loyalty_unavailable"}
	if not actor.has(state_field):
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%s' missing hydrated willingness field '%s'." % [actor_id, state_field])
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
	actor_id: String,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var entity_field: String = str(rule.get("entity_field", "")).strip_edges()
	var entity_id: Variant = directive.get(entity_field, null)
	if entity_field.is_empty() or entity_id == null or str(entity_id).is_empty():
		push_error("[SkimProcessor] FAIL_LOUD: Missing source entity '%s'." % entity_field)
		return 0.0
	if str(entity_id) == actor_id:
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
	actor_id: String,
	actor: Dictionary,
	rule: Dictionary,
	item_id: String,
	volume: float,
	fraction: float
) -> float:
	var destination_id: Variant = null
	var destination: String = str(rule.get("destination", "")).strip_edges()
	if destination == "ACTOR_EMPLOYER":
		for employer_field in ["employer_establishment_id", "primary_employer_establishment_id", "work_establishment_id"]:
			var employer_id: Variant = actor.get(employer_field, null)
			if employer_id != null and not str(employer_id).is_empty() and str(employer_id) != "0":
				destination_id = employer_id
				break
	elif destination == "ACTOR_ORG":
		for org_field in ["employer_org_id", "org_id", "primary_org_id"]:
			var org_id: Variant = actor.get(org_field, null)
			if org_id != null and not str(org_id).is_empty():
				destination_id = org_id
				break
	elif not destination.is_empty():
		destination_id = actor.get(destination)

	if destination_id == null or str(destination_id).is_empty() or str(destination_id) == "0":
		return 0.0
	if str(destination_id) == actor_id:
		return 0.0

	if not _entity_exists(world_state, actor_id) or not _entity_exists(world_state, destination_id):
		return 0.0
	var actor_inventory: Dictionary = _ActionPipelineHelpers.get_entity_inventory(world_state, actor_id)
	var available: float = float(actor_inventory.get(item_id, 0.0))
	if available < volume:
		push_error("[SkimProcessor] FAIL_LOUD: Actor '%s' holds %.2f of '%s' (expected >= %.2f post-action credit)." % [actor_id, available, item_id, volume])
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

static func _entity_exists(world_state: Dictionary, entity_id: Variant) -> bool:
	var key: Variant = _ActionPipelineHelpers.normalize_entity_key(entity_id)
	for pool_name in ["residents", "establishments", "caches", "organizations"]:
		var pool: Dictionary = world_state.get(pool_name, {})
		if pool.has(key) or pool.has(str(key)):
			return true
	return false