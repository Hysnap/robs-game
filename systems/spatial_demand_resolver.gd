# res://systems/spatial_demand_resolver.gd
class_name SpatialDemandResolver
extends RefCounted

# Education Tier Hierarchy Map
const EDU_TIER_RANK: Dictionary = {
	"EDUCATION_LEVEL_0": 0,
	"EDUCATION_LEVEL_1": 1,
	"EDUCATION_LEVEL_2": 2,
	"EDUCATION_LEVEL_3": 3,
	"EDUCATION_LEVEL_4": 4,
	"EDUCATION_LEVEL_5": 5,
	"EDUCATION_LEVEL_6": 6,
	"EDUCATION_LEVEL_7": 7,
	"EDUCATION_LEVEL_8": 8,
	"EDUCATION_LEVEL_9": 9,
	"EDUCATION_LEVEL_10": 10,
	"EDUCATION_LEVEL_11": 11,
	"EDUCATION_LEVEL_12": 12,
	"EDUCATION_LEVEL_13": 13,
	"EDUCATION_LEVEL_14": 14,
	"EDUCATION_LEVEL_15": 15,
	"EDUCATION_LEVEL_16": 16,
	"EDUCATION_LEVEL_17": 17
}

## Universal helper to resolve spatial coordinates regardless of whether they are Vector2, Vector2i, Array, or String
static func _resolve_vector2(val: Variant) -> Vector2:
	if val is Vector2:
		return val
	if val is Vector2i:
		return Vector2(float(val.x), float(val.y))
	if val is Array and val.size() >= 2:
		return Vector2(float(val[0]), float(val[1]))
	if val is String:
		var clean := (val as String).replace("(", "").replace(")", "").strip_edges()
		var parts := clean.split(",")
		if parts.size() >= 2:
			return Vector2(float(parts[0]), float(parts[1]))
	return Vector2.ZERO

## Evaluates whether a facility/tenancy can be supported at 'center_pos'.
## When exclusive_catchment is true, enforces non-overlapping catchments (dist >= 2 * travel_dist_m)
## and excludes districts already served by an existing instance of 'class_code'.
static func is_catchment_viable(
	center_pos: Vector2,
	existing_instance_positions: Array,
	districts: Dictionary,
	block_estimates: Dictionary,
	travel_dist_m: float,
	pop_ratio: float,
	exclusive_catchment: bool = false,
	class_code: String = ""
) -> bool:
	assert(travel_dist_m > 0.0, "FATAL: [SpatialDemandResolver] travel_dist_m must be positive.")
	assert(pop_ratio >= 0.0, "FATAL: [SpatialDemandResolver] pop_ratio must be non-negative.")

	var existing_count: int = 0
	for p in existing_instance_positions:
		var ex_pos: Vector2 = _resolve_vector2(p)
		var dist_m: float = ex_pos.distance_to(center_pos)
		if exclusive_catchment and dist_m < (travel_dist_m * 2.0):
			return false
		if dist_m <= travel_dist_m:
			existing_count += 1

	var local_pop: float = 0.0
	for d_id in districts.keys():
		var d: Dictionary = districts[d_id]
		if exclusive_catchment and not class_code.is_empty():
			var served_map: Dictionary = d.get("served_by_class", {})
			if bool(served_map.get(class_code, false)):
				continue
		var d_pos: Vector2 = _resolve_vector2(d.get("spatial_anchor", Vector2.ZERO))
		if center_pos.distance_to(d_pos) <= travel_dist_m:
			local_pop += float(block_estimates.get(d_id, 0.0))

	if existing_count == 0:
		return local_pop >= pop_ratio

	var required_pop: float = float(existing_count + 1) * pop_ratio
	return local_pop >= required_pop

## Tags all districts within 'travel_dist_m' of 'center_pos' as served by 'class_code'
## so no district is served by more than one exclusive building of that class.
static func mark_catchment_served_districts(
	center_pos: Vector2,
	districts: Dictionary,
	travel_dist_m: float,
	class_code: String
) -> Array[String]:
	assert(travel_dist_m > 0.0, "FATAL: [SpatialDemandResolver] travel_dist_m must be positive.")
	assert(not class_code.is_empty(), "FATAL: [SpatialDemandResolver] class_code must not be empty.")
	var served_ids: Array[String] = []
	for d_id in districts.keys():
		var d: Dictionary = districts[d_id]
		var d_pos: Vector2 = _resolve_vector2(d.get("spatial_anchor", Vector2.ZERO))
		if center_pos.distance_to(d_pos) <= travel_dist_m:
			if not d.has("served_by_class") or not (d["served_by_class"] is Dictionary):
				d["served_by_class"] = {}
			(d["served_by_class"] as Dictionary)[class_code] = true
			served_ids.append(str(d_id))
	return served_ids

## Scores and picks the best host district from world_state for a given placement rule
static func find_best_host_district(
	districts: Dictionary,
	block_estimates: Dictionary,
	placed_coords_for_this_type: Array,
	spec: Dictionary,
	max_city_radius_m: float
) -> Dictionary:
	var candidates: Array[Dictionary] = []
	var travel_dist: float = float(spec.get("travel_dist_m", 750.0))
	var pop_ratio: float = float(spec.get("pop_ratio", 1500.0))
	var min_sep: float = float(spec.get("min_sep_m", 0.0))
	var dist_range: Array = spec.get("norm_dist_range", [0.0, 1.0])
	var allowed_sectors: Array = spec.get("allowed_sectors", [])
	var forbidden_types: Array = spec.get("forbidden_types", [])
	var prefer_vacant: bool = bool(spec.get("prefer_vacant", true))
	var type_code: String = str(spec.get("code", ""))

	var cfg = ScenarioManifestManager.get_city_configuration()
	var default_area: float = 40000.0
	if cfg and "block_size" in cfg:
		var bs: float = float(cfg.get("block_size"))
		default_area = bs * bs

	for dist_id in districts.keys():
		var d: Dictionary = districts[dist_id]
		var dtype: String = str(d.get("district_type", ""))
		var sector: String = str(d.get("initial_sector", d.get("sector_class", ""))).to_upper()

		if dtype in forbidden_types or bool(d.get("is_repurposed_civic", false)):
			continue
		if d.has("embedded_civics") and type_code in d["embedded_civics"]:
			continue

		var is_vacant: bool = bool(d.get("is_initially_vacant", false)) or int(d.get("actual_building_count", 0)) == 0

		if not is_vacant:
			if not allowed_sectors.is_empty() and not allowed_sectors.has(sector):
				continue

		var center: Vector2 = _resolve_vector2(d.get("spatial_anchor", Vector2.ZERO))
		var norm_d: float = center.length() / max(1.0, max_city_radius_m)
		if norm_d < float(dist_range[0]) or norm_d > float(dist_range[1]):
			continue

		if min_sep > 0.0:
			var too_close := false
			for c in placed_coords_for_this_type:
				if center.distance_to(c) < min_sep:
					too_close = true
					break
			if too_close:
				continue

		if not is_catchment_viable(center, placed_coords_for_this_type, districts, block_estimates, travel_dist, pop_ratio):
			continue

		var b_count: int = int(d.get("actual_building_count", 0))
		var est_p: float = float(block_estimates.get(dist_id, 0.0))
		var dev_score: float = -1000.0 if (is_vacant and prefer_vacant) else (float(b_count * 10) + est_p)

		candidates.append({
			"dist_id": dist_id,
			"dev_score": dev_score,
			"center": center,
			"is_vacant": is_vacant,
			"est_pop": est_p,
			"area_sqm": float(d.get("area_sqm", default_area))
		})

	if candidates.is_empty():
		return {}

	candidates.sort_custom(func(a, b): return a["dev_score"] < b["dev_score"])
	return candidates[0]

## Calculates the true minimum distance from a point to the nearest perimeter edge of a district block
static func distance_to_district_edge(from_pos: Vector2, district_data: Dictionary) -> float:
	var center: Vector2 = _resolve_vector2(district_data.get("spatial_anchor", district_data.get("center", Vector2.ZERO)))
	
	var cfg = ScenarioManifestManager.get_city_configuration()
	var default_half: float = (float(cfg.get("block_size")) * 0.5) if (cfg and "block_size" in cfg) else 100.0
	var half_w: float = default_half
	var half_h: float = default_half

	if district_data.has("size"):
		var sz = district_data["size"]
		if sz is Array and sz.size() >= 2:
			half_w = float(sz[0]) * 0.5
			half_h = float(sz[1]) * 0.5
		elif sz is Vector2:
			half_w = sz.x * 0.5
			half_h = sz.y * 0.5

	var closest_x: float = clampf(from_pos.x, center.x - half_w, center.x + half_w)
	var closest_z: float = clampf(from_pos.y, center.y - half_h, center.y + half_h)
	return from_pos.distance_to(Vector2(closest_x, closest_z))

## Matches a resident to the nearest available establishment in by_cat[category]
static func pick_nearest_anchor(by_cat: Dictionary, requested_category: String, resident_pos: Vector2, districts: Dictionary) -> int:
	var list: Array = by_cat.get(requested_category, [])
	if list.is_empty():
		list = by_cat.get("COMMERCIAL", [])
	if list.is_empty():
		return 1

	var best_id: int = int(list[0]["id"])
	var best_dist: float = 1e12

	for item in list:
		var est_dist_id: String = str(item.get("district_id", ""))
		var est_pos: Vector2 = Vector2.ZERO
		if districts.has(est_dist_id):
			est_pos = _resolve_vector2(districts[est_dist_id].get("spatial_anchor", Vector2.ZERO))
		
		var d: float = resident_pos.distance_to(est_pos)
		if d < best_dist:
			best_dist = d
			best_id = int(item["id"])

	return best_id

static func is_education_eligible(citizen_edu: String, required_edu: String) -> bool:
	var citizen_rank: int = int(EDU_TIER_RANK.get(citizen_edu, 0))
	var required_rank: int = int(EDU_TIER_RANK.get(required_edu, 0))
	return citizen_rank >= required_rank

## Fast sampling from pre-partitioned candidate slots with swap-and-pop O(1) removal
static func pick_commute_matched_slot(
	slots_array: Array,
	worker_home_pos: Vector2,
	citizen_edu_code: String,
	districts: Dictionary,
	job_defs: Dictionary,
	rng: RandomNumberGenerator,
	enable_commute_decay: bool = true,
	sample_size: int = 12
) -> Dictionary:
	var total_slots: int = slots_array.size()
	if total_slots == 0:
		return {}

	var citizen_rank: int = int(EDU_TIER_RANK.get(citizen_edu_code, 0))
	var candidate_indices: Array[int] = []

	# Direct stride sampling: samples evenly through the array to avoid hash-set overhead
	var max_checks: int = mini(total_slots, 32)
	var step: int = maxi(1, total_slots / max_checks)
	var offset: int = rng.randi() % step

	for i in range(max_checks):
		var idx: int = (offset + (i * step)) % total_slots
		var s: Dictionary = slots_array[idx]
		var req_edu: String = str(s.get("edu_req", "EDUCATION_LEVEL_1"))
		var req_rank: int = int(EDU_TIER_RANK.get(req_edu, 0))
		if citizen_rank >= req_rank:
			candidate_indices.append(idx)
			if candidate_indices.size() >= sample_size:
				break

	# Fast linear fallback if stride sampling found nothing
	if candidate_indices.is_empty():
		var linear_scan_limit: int = mini(total_slots, 40)
		var start_idx: int = rng.randi() % total_slots
		for j in range(linear_scan_limit):
			var idx: int = (start_idx + j) % total_slots
			var s: Dictionary = slots_array[idx]
			var req_edu: String = str(s.get("edu_req", "EDUCATION_LEVEL_1"))
			var req_rank: int = int(EDU_TIER_RANK.get(req_edu, 0))
			if citizen_rank >= req_rank:
				candidate_indices.append(idx)
				break

	if candidate_indices.is_empty():
		return {}

	var target_slot_idx: int = -1

	if not enable_commute_decay or candidate_indices.size() == 1:
		target_slot_idx = candidate_indices[rng.randi() % candidate_indices.size()]
	else:
		var weights: Array[float] = []
		var total_weight: float = 0.0

		for idx in candidate_indices:
			var slot: Dictionary = slots_array[idx]
			var job_code: String = str(slot.get("role", ""))
			var master_job: Dictionary = job_defs.get(job_code, {})
			var max_commute: float = float(master_job.get("max_commute", master_job.get("max_commute_m", 3000.0)))

			var est_dist_id: String = str(slot.get("district_id", ""))
			var d: float = 0.0
			if districts.has(est_dist_id):
				var center: Vector2 = _resolve_vector2(districts[est_dist_id].get("spatial_anchor", Vector2.ZERO))
				d = worker_home_pos.distance_to(center)

			var inv_dist: float = max_commute / max(100.0, d)
			var w: float = clampf(inv_dist, 0.05, 5.0)
			weights.append(w)
			total_weight += w

		var roll: float = rng.randf() * total_weight
		var accum: float = 0.0
		var chosen_sub: int = 0

		for w_idx in range(weights.size()):
			accum += weights[w_idx]
			if roll <= accum:
				chosen_sub = w_idx
				break

		target_slot_idx = candidate_indices[chosen_sub]

	# O(1) Swap-and-Pop
	var chosen_slot: Dictionary = slots_array[target_slot_idx]
	var last_idx: int = total_slots - 1
	slots_array[target_slot_idx] = slots_array[last_idx]
	slots_array.pop_back()
	return chosen_slot