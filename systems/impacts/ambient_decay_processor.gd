# res://systems/impacts/ambient_decay_processor.gd
class_name AmbientDecayProcessor
extends RefCounted

const CALCULATOR = preload("res://systems/impacts/impact_calculator.gd")
const PIPELINE_HELPERS = preload("res://systems/action_pipeline/action_pipeline_helpers.gd")

const CANONICAL_INVENTORY_POOLS: Array[String] = [
	"residents",
	"establishments",
	"caches"
]

## Evaluates natural commodity decay across all canonical entity inventories on ambient tick
static func process_inventory_decay(world_state: Dictionary) -> void:
	var commodity_registry: Dictionary = world_state.get("commodity_registry", {})
	if commodity_registry.is_empty():
		return

	for pool_name in CANONICAL_INVENTORY_POOLS:
		var pool: Variant = world_state.get(pool_name, {})
		if not (pool is Dictionary):
			continue
		for entity_id in pool.keys():
			var entity_record: Variant = pool[entity_id]
			if not (entity_record is Dictionary):
				continue
			var inv: Variant = entity_record.get("inventory", {})
			if not (inv is Dictionary) or inv.is_empty():
				continue
			_process_single_entity_inventory(world_state, entity_id, inv, commodity_registry)


static func _process_single_entity_inventory(
	world_state: Dictionary,
	entity_id: Variant,
	inv: Dictionary,
	commodity_registry: Dictionary
) -> void:
	# Snapshot pending mutations so dictionary keys are never altered during iteration
	var pending_deltas: Dictionary = {}

	for raw_item_key in inv.keys():
		var item_key: String = str(raw_item_key).to_upper().strip_edges()
		var current_qty: float = float(inv.get(raw_item_key, 0.0))
		if current_qty <= 0.0:
			continue

		var commodity: Variant = commodity_registry.get(item_key, {})
		if not (commodity is Dictionary) or commodity.is_empty():
			continue

		var decay_def: Variant = commodity.get("decay_properties", {})
		if not (decay_def is Dictionary) or not decay_def.has("impact"):
			continue

		var impact_def: Variant = decay_def.get("impact", {})
		if not (impact_def is Dictionary) or impact_def.is_empty():
			continue

		var model: String = str(impact_def.get("model", "LINEAR_PER_UNIT"))
		var factor: float = float(impact_def.get("factor", 0.0))
		var params: Dictionary = impact_def.get("params", {}).duplicate()

		var calculated_delta: float = CALCULATOR.calculate(model, current_qty, factor, params)
		var delta_lost: float = clampf(calculated_delta, -current_qty, 0.0)
		if is_zero_approx(delta_lost):
			continue

		pending_deltas[item_key] = float(pending_deltas.get(item_key, 0.0)) + delta_lost

		var degrades_to: String = str(decay_def.get("degrades_to", "")).to_upper().strip_edges()
		if not degrades_to.is_empty():
			pending_deltas[degrades_to] = float(pending_deltas.get(degrades_to, 0.0)) + absf(delta_lost)

	for target_item in pending_deltas.keys():
		var net_delta: float = float(pending_deltas[target_item])
		if not is_zero_approx(net_delta):
			PIPELINE_HELPERS.mutate_inventory_pool(world_state, entity_id, target_item, net_delta)