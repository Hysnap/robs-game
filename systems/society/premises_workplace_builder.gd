# res://systems/society/premises_workplace_builder.gd
class_name PremisesWorkplaceBuilder
extends RefCounted

const DB_MANAGER = preload("res://systems/db_manager.gd")
const CALENDAR_HELPER = preload("res://systems/calendar_helper.gd")
const SPATIAL_RESOLVER = preload("res://systems/spatial_demand_resolver.gd")
const MANIFEST_MANAGER = preload("res://systems/scenario_manifest_manager.gd")
const CONDITION_EVALUATOR = preload("res://systems/condition_evaluator.gd")

## Legacy single-call entry point (delegates to the 3 phased builders for zero duplication)
static func run(
	world_state: Dictionary,
	archetypes: Dictionary,
	building_classes: Dictionary,
	job_definitions: Dictionary,
	cultural: Dictionary,
	lexicon: Dictionary,
	rng: RandomNumberGenerator,
	on_progress: Callable
) -> Dictionary:
	var state: Dictionary = create_build_context(
		world_state, archetypes, building_classes, job_definitions, cultural, lexicon, rng
	)
	await build_districts_and_civics(state, on_progress)
	await build_residential_and_households(state, on_progress)
	await build_commercial_industrial_and_slots(state, on_progress)
	return finalize_physical_state(state)

## Initializes shared phased-builder state and config-driven generation parameters
static func create_build_context(
	world_state: Dictionary,
	archetypes: Dictionary,
	building_classes: Dictionary,
	job_definitions: Dictionary,
	cultural: Dictionary,
	lexicon: Dictionary,
	rng: RandomNumberGenerator
) -> Dictionary:
	assert(world_state != null and not world_state.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing world_state.")
	assert(archetypes != null and not archetypes.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing archetypes.")
	assert(building_classes != null and not building_classes.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing building_classes.")
	assert(job_definitions != null and not job_definitions.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing job_definitions.")
	assert(rng != null, "FATAL: [PremisesWorkplaceBuilder] Missing rng.")

	var gen_cfg: Dictionary = DB_MANAGER.get_city_generation_config()
	assert(gen_cfg.has("district_batch_size"),
		"FATAL: [PremisesWorkplaceBuilder] city_generation_config missing 'district_batch_size'.")
	var district_batch_size: int = int(gen_cfg["district_batch_size"])
	assert(district_batch_size > 0, "FATAL: [PremisesWorkplaceBuilder] district_batch_size must be > 0.")

	assert(gen_cfg.has("export_demand_audit_csv"),
		"FATAL: [PremisesWorkplaceBuilder] city_generation_config missing 'export_demand_audit_csv'.")
	var export_demand_audit_csv: bool = bool(gen_cfg["export_demand_audit_csv"])

	var districts: Dictionary = world_state.get("districts", {})
	var boroughs: Dictionary = world_state.get("boroughs", {})
	var sim_start_day: int = CALENDAR_HELPER.get_simulation_start_day()

	var sim_start_year: int = CALENDAR_HELPER.day_to_year(sim_start_day)

	var street_cfg: Dictionary = lexicon.get("street_names", {})
	var street_roots: Array = street_cfg.get("roots", [])
	var street_suffixes: Array = street_cfg.get("suffixes", [])
	assert(not street_roots.is_empty() and not street_suffixes.is_empty(),
		"FATAL: [PremisesWorkplaceBuilder] Missing street_names in lexicon.")

	assert(lexicon.has("street_property_cap") and lexicon["street_property_cap"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] Missing 'street_property_cap' in lexicon.")
	var street_cap_cfg: Dictionary = lexicon["street_property_cap"]
	assert(street_cap_cfg.has("min") and street_cap_cfg.has("max"),
		"FATAL: [PremisesWorkplaceBuilder] street_property_cap missing 'min' or 'max'.")
	var street_cap_min: int = int(street_cap_cfg["min"])
	var street_cap_max: int = int(street_cap_cfg["max"])
	assert(street_cap_min > 0 and street_cap_max >= street_cap_min,
		"FATAL: [PremisesWorkplaceBuilder] Invalid street_property_cap [%d, %d]." % [street_cap_min, street_cap_max])

	var bldg_cfg: Dictionary = lexicon.get("residential_building_names", {})
	var bldg_roots: Array = bldg_cfg.get("roots", [])
	var bldg_suffixes: Array = bldg_cfg.get("suffixes", [])
	assert(not bldg_roots.is_empty() and not bldg_suffixes.is_empty(),
		"FATAL: [PremisesWorkplaceBuilder] Missing residential_building_names in lexicon.")

	assert(lexicon.has("address_formats") and lexicon["address_formats"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] Missing 'address_formats' in lexicon.")
	var address_fmts: Dictionary = lexicon["address_formats"]
	for fmt_key in ["flat_unit", "flat_door", "street_unit", "street_door"]:
		assert(address_fmts.has(fmt_key), "FATAL: [PremisesWorkplaceBuilder] address_formats missing '%s'." % fmt_key)

	assert(lexicon.has("civic_naming_formats") and lexicon["civic_naming_formats"] is Array and not lexicon["civic_naming_formats"].is_empty(),
		"FATAL: [PremisesWorkplaceBuilder] Missing 'civic_naming_formats' in lexicon.")

	var comm_naming: Dictionary = lexicon.get("commercial_naming", {})
	assert(not comm_naming.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing 'commercial_naming' in spatial lexicon.")

	var arch_setup: Dictionary = archetypes.get("setup", {})
	assert(arch_setup.has("default_overall_10000m2_pop_density_estimate"),
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup missing 'default_overall_10000m2_pop_density_estimate'.")
	var fallback_density_10k: float = float(arch_setup["default_overall_10000m2_pop_density_estimate"])

	assert(arch_setup.has("residential_vacancy_probability"),
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup missing 'residential_vacancy_probability'.")
	var res_vacant_prob: float = float(arch_setup["residential_vacancy_probability"])
	assert(res_vacant_prob >= 0.0 and res_vacant_prob <= 1.0,
		"FATAL: [PremisesWorkplaceBuilder] Invalid residential_vacancy_probability: %f." % res_vacant_prob)

	assert(arch_setup.has("era_year_bounds") and arch_setup["era_year_bounds"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup missing 'era_year_bounds'.")
	var era_bounds: Dictionary = arch_setup["era_year_bounds"]
	assert(era_bounds.has("default_from_year") and era_bounds.has("default_to_year") and era_bounds.has("open_ended_to_year"),
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup.era_year_bounds missing required keys.")

	assert(arch_setup.has("tied_accommodation_rules") and arch_setup["tied_accommodation_rules"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup missing 'tied_accommodation_rules'.")
	var tied_accomm_rules: Dictionary = arch_setup["tied_accommodation_rules"]
	assert(tied_accomm_rules.has("occupants_per_unit") and tied_accomm_rules.has("max_units_per_establishment"),
		"FATAL: [PremisesWorkplaceBuilder] archetypes.setup.tied_accommodation_rules missing required keys.")

	var block_estimates: Dictionary = {}
	var total_city_est_pop: float = 0.0
	for dist_id in districts.keys():
		var d_dict: Dictionary = districts[dist_id]
		var d_type: String = str(d_dict.get("district_type", ""))
		var d_arch: Dictionary = archetypes.get(d_type, {})
		var d_est: float = _resolve_district_expected_population(d_dict, d_arch, fallback_density_10k)
		d_dict["estimated_population"] = d_est
		block_estimates[dist_id] = d_est
		total_city_est_pop += d_est

	var civic_cfg: Dictionary = MANIFEST_MANAGER.load_module("civic_hierarchy")
	assert(civic_cfg.has("wealth_bracket_rules") and civic_cfg["wealth_bracket_rules"] is Dictionary and civic_cfg["wealth_bracket_rules"].has("initial_wealth_bracket"),
		"FATAL: [PremisesWorkplaceBuilder] civic_hierarchy missing 'wealth_bracket_rules.initial_wealth_bracket'")
	var initial_wealth_bracket: int = int(civic_cfg["wealth_bracket_rules"]["initial_wealth_bracket"])
	var institutions_cfg: Dictionary = civic_cfg.get("institutions", {})
	assert(institutions_cfg.has("default_civic_org_id"),
		"FATAL: [PremisesWorkplaceBuilder] civic_hierarchy.institutions missing 'default_civic_org_id'")

	var typed_households: Array[Dictionary] = []
	var typed_job_slots: Array[Dictionary] = []

	return {
		"world_state": world_state,
		"districts": districts,
		"boroughs": boroughs,
		"archetypes": archetypes,
		"building_classes": building_classes,
		"job_definitions": job_definitions,
		"cultural": cultural,
		"lexicon": lexicon,
		"rng": rng,
		"district_batch_size": district_batch_size,
		"export_demand_audit_csv": export_demand_audit_csv,
		"sim_start_day": sim_start_day,
		"sim_start_year": sim_start_year,
		"era_bounds": era_bounds,
		"tied_accomm_rules": tied_accomm_rules,
		"res_vacant_prob": res_vacant_prob,
		"reason_world_gen_id": DB_MANAGER.get_label_id("CHANGE_REASON", "WORLD_GENERATION"),
		"res_unit_cat_id": DB_MANAGER.get_label_id("ESTABLISHMENT_CATEGORY", "RESIDENTIAL_UNIT"),
		"comm_classes": building_classes.get("commercial_tenants", {}),
		"ind_classes": building_classes.get("industrial_tenants", {}),
		"embedded_civic_classes": building_classes.get("civic_tenants", {}),
		"clandestine_classes": building_classes.get("clandestine_tenants", {}),
		"vacant_classes": building_classes.get("vacant_tenants", {}),
		"street_roots": street_roots,
		"street_suffixes": street_suffixes,
		"street_cap_min": street_cap_min,
		"street_cap_max": street_cap_max,
		"bldg_roots": bldg_roots,
		"bldg_suffixes": bldg_suffixes,
		"fmt_flat_unit": str(address_fmts["flat_unit"]),
		"fmt_flat_door": str(address_fmts["flat_door"]),
		"fmt_street_unit": str(address_fmts["street_unit"]),
		"fmt_street_door": str(address_fmts["street_door"]),
		"civic_naming_formats": lexicon["civic_naming_formats"],
		"comm_naming": comm_naming,
		"institutions_cfg": institutions_cfg,
		"default_civic_org_id": str(institutions_cfg["default_civic_org_id"]),
		"initial_wealth_bracket": initial_wealth_bracket,
		"site_wing_templates": institutions_cfg.get("site_wing_templates", {}),
		"brand_org_map": {},
		"category_org_map": {},
		"host_orgs_by_category": {},
		"org_pay_cadences": {},
		"borough_police_orgs": {},
		"block_estimates": block_estimates,
		"total_city_est_pop": total_city_est_pop,
		"by_cat": {},
		"class_city_counts": {},
		"class_district_counts": {},
		"class_building_counts": {},
		"commercial_instances_by_type": {},
		"demand_ledger": {},
		"generated_households": typed_households,
		"district_residents_map": {},
		"available_job_slots": typed_job_slots,
		"available_tied_housing": {},
		"proprietor_hints": {},
		"employer_wage_biases": {},
		"district_naming": {},
		"district_estab_counts": {},
		"est_id": 1,
		"current_household_id": 1,
		"current_slot_id": 1,
		"total_tied_units_count": 0
	}

## Computes expected population for a district from archetype density and area/allocation metadata
static func _resolve_district_expected_population(d: Dictionary, arch: Dictionary, fallback_density_10k: float) -> float:
	if d.has("estimated_population"):
		return maxf(0.0, float(d["estimated_population"]))
	if d.has("population"):
		return maxf(0.0, float(d["population"]))
	var area_sqm: float = float(d.get("area_sqm", 0.0))
	if area_sqm > 0.0:
		var density_10k: float = float(arch["typical_population_density"]) if arch.has("typical_population_density") else fallback_density_10k
		return maxf(0.0, (area_sqm / 10000.0) * density_10k)
	var pop_range: Array = arch.get("population_range", [0, 0])
	if pop_range.size() >= 2:
		return maxf(0.0, (float(pop_range[0]) + float(pop_range[1])) * 0.5)
	return 0.0

## Resolves population for a role/establishment from state without passing expected_pop manually
static func _resolve_population_for_scope(state: Dictionary, dist_id: String, scope: String) -> float:
	var clean_scope: String = scope.strip_edges().to_upper()
	assert(clean_scope in ["DISTRICT", "CATCHMENT", "CITY"],
		"FATAL: [PremisesWorkplaceBuilder] Invalid population_scope '%s' (expected DISTRICT, CATCHMENT, or CITY)." % clean_scope)
	if clean_scope == "CITY":
		return float(state["total_city_est_pop"])
	return float(state["block_estimates"].get(dist_id, 0.0))

## Evaluates population-scaled slot count for a roster role; fails loudly if scaling config is invalid
static func _evaluate_role_slot_count(
	item: Dictionary,
	state: Dictionary,
	dist_id: String,
	rng: RandomNumberGenerator,
	roster_scale: float
) -> int:
	var has_min_count: bool = item.has("min_count")
	var has_pop_threshold: bool = item.has("pop_threshold")
	var has_residents_per_slot: bool = item.has("residents_per_slot")
	var has_any_scaling: bool = has_min_count or has_pop_threshold or has_residents_per_slot or item.has("max_count") or item.has("scaling_transform")

	if has_any_scaling:
		assert(has_min_count and has_pop_threshold and has_residents_per_slot,
			"FATAL: [PremisesWorkplaceBuilder] Roster role '%s' declares partial population-scaling fields." % str(item.get("job_id", item.get("role_title", "UNKNOWN"))))
		var min_count: int = int(item["min_count"])
		var pop_threshold: float = float(item["pop_threshold"])
		var residents_per_slot: float = float(item["residents_per_slot"])
		assert(min_count >= 0, "FATAL: [PremisesWorkplaceBuilder] Roster role '%s' min_count must be >= 0." % str(item.get("job_id", "UNKNOWN")))
		assert(pop_threshold >= 0.0, "FATAL: [PremisesWorkplaceBuilder] Roster role '%s' pop_threshold must be >= 0." % str(item.get("job_id", "UNKNOWN")))
		assert(residents_per_slot > 0.0, "FATAL: [PremisesWorkplaceBuilder] Roster role '%s' residents_per_slot must be > 0." % str(item.get("job_id", "UNKNOWN")))

		var scope: String = str(item.get("population_scope", "DISTRICT"))
		var expected_pop: float = _resolve_population_for_scope(state, dist_id, scope)
		var excess_pop: float = maxf(0.0, expected_pop - pop_threshold)
		var scaled_slots: int = min_count + int(floor(excess_pop / residents_per_slot))

		if item.has("scaling_transform"):
			assert(item["scaling_transform"] is Dictionary,
				"FATAL: [PremisesWorkplaceBuilder] Roster role '%s' scaling_transform must be a Dictionary." % str(item.get("job_id", "UNKNOWN")))
			var transform_spec: Dictionary = item["scaling_transform"]
			var transformed_val: Variant = CONDITION_EVALUATOR.transform_measure(float(scaled_slots), transform_spec, false)
			assert(typeof(transformed_val) == TYPE_INT or typeof(transformed_val) == TYPE_FLOAT,
				"FATAL: [PremisesWorkplaceBuilder] ConditionEvaluator.transform_measure() returned non-numeric value for role '%s'." % str(item.get("job_id", "UNKNOWN")))
			assert(float(transformed_val) >= 0.0,
				"FATAL: [PremisesWorkplaceBuilder] ConditionEvaluator.transform_measure() returned negative slot count for role '%s'." % str(item.get("job_id", "UNKNOWN")))
			scaled_slots = maxi(min_count, int(floor(float(transformed_val))))

		if item.has("max_count"):
			var max_count: int = int(item["max_count"])
			assert(max_count >= min_count, "FATAL: [PremisesWorkplaceBuilder] Roster role '%s' max_count < min_count." % str(item.get("job_id", "UNKNOWN")))
			scaled_slots = mini(scaled_slots, max_count)

		return maxi(0, scaled_slots)

	assert(item.has("target_count") and item["target_count"] is Array and (item["target_count"] as Array).size() >= 1,
		"FATAL: [PremisesWorkplaceBuilder] Roster role '%s' missing valid 'target_count' or population-scaling fields." % str(item.get("job_id", item.get("role_title", "UNKNOWN"))))
	var count_range: Array = item["target_count"]
	var raw_min: int = maxi(0, int(count_range[0]))
	var raw_max: int = maxi(raw_min, int(count_range[count_range.size() - 1]))
	var min_functional_slots: int = int(round(float(raw_min) * clampf(roster_scale, 0.0, 1.0)))
	var max_functional_slots: int = maxi(min_functional_slots, int(round(float(raw_max) * roster_scale)))
	return rng.randi_range(min_functional_slots, max_functional_slots)

## Enforces explicit max_per_building, max_per_district, and max_per_city limits when declared
static func _check_explicit_placement_caps(
	state: Dictionary,
	class_def: Dictionary,
	cat_code: String,
	dist_id: String,
	building_idx: int
) -> bool:
	if class_def.has("max_per_building"):
		var max_b: int = int(class_def["max_per_building"])
		assert(max_b >= 1, "FATAL: [PremisesWorkplaceBuilder] Class '%s' has invalid max_per_building=%d (< 1)." % [cat_code, max_b])
		var b_key := "%s|%d|%s" % [dist_id, building_idx, cat_code]
		if int(state["class_building_counts"].get(b_key, 0)) >= max_b:
			return false

	if class_def.has("max_per_district"):
		var max_d: int = int(class_def["max_per_district"])
		assert(max_d >= 1, "FATAL: [PremisesWorkplaceBuilder] Class '%s' has invalid max_per_district=%d (< 1)." % [cat_code, max_d])
		var d_key := "%s|%s" % [dist_id, cat_code]
		if int(state["class_district_counts"].get(d_key, 0)) >= max_d:
			return false

	if class_def.has("max_per_city"):
		var max_c: int = int(class_def["max_per_city"])
		assert(max_c >= 1, "FATAL: [PremisesWorkplaceBuilder] Class '%s' has invalid max_per_city=%d (< 1)." % [cat_code, max_c])
		if int(state["class_city_counts"].get(cat_code, 0)) >= max_c:
			return false

	return true

static func _record_placement_counts(state: Dictionary, cat_code: String, dist_id: String, building_idx: int) -> void:
	var b_key := "%s|%d|%s" % [dist_id, building_idx, cat_code]
	var d_key := "%s|%s" % [dist_id, cat_code]
	state["class_building_counts"][b_key] = int(state["class_building_counts"].get(b_key, 0)) + 1
	state["class_district_counts"][d_key] = int(state["class_district_counts"].get(d_key, 0)) + 1
	state["class_city_counts"][cat_code] = int(state["class_city_counts"].get(cat_code, 0)) + 1

## Records demand met/outstanding per (district_id, class_code) in memory (flushed once in finalize_physical_state)
static func _record_district_class_demand(
	state: Dictionary,
	dist_id: String,
	cat_code: String,
	expected_pop: float,
	req_threshold: float,
	is_placed: bool,
	is_vacant: bool
) -> void:
	var ledger: Dictionary = state["demand_ledger"]
	if not ledger.has(dist_id):
		ledger[dist_id] = {}
	var dist_map: Dictionary = ledger[dist_id]
	if not dist_map.has(cat_code):
		dist_map[cat_code] = {
			"district_id": dist_id,
			"class_code": cat_code,
			"expected_population": expected_pop,
			"required_threshold": req_threshold,
			"target_instances": 0,
			"placed_instances": 0,
			"vacant_instances": 0,
			"demand_met": 0.0,
			"demand_outstanding": 0.0
		}
	var entry: Dictionary = dist_map[cat_code]
	entry["expected_population"] = expected_pop
	entry["required_threshold"] = req_threshold
	entry["target_instances"] = int(entry["target_instances"]) + 1
	if is_placed and not is_vacant:
		entry["placed_instances"] = int(entry["placed_instances"]) + 1
	elif is_vacant:
		entry["vacant_instances"] = int(entry["vacant_instances"]) + 1

	var supported_capacity: float = maxf(0.0, expected_pop)
	var active_placed: float = float(entry["placed_instances"])
	var required_pop_for_placed: float = active_placed * req_threshold if req_threshold > 0.0 else 0.0
	var met: float = minf(supported_capacity, required_pop_for_placed) if req_threshold > 0.0 else (supported_capacity if active_placed > 0.0 else 0.0)
	var outstanding: float = maxf(0.0, expected_pop - met) if req_threshold > 0.0 else 0.0
	entry["demand_met"] = met
	entry["demand_outstanding"] = outstanding

## Flushes finalized in-memory demand_ledger rows to SQLite in a single batch
static func _flush_demand_ledger_to_db(state: Dictionary) -> void:
	var ledger: Dictionary = state["demand_ledger"]
	if ledger.is_empty():
		return
	var sim_start_day: int = int(state["sim_start_day"])
	var reason_id: int = int(state["reason_world_gen_id"])
	var demand_inserts: Array[String] = []
	for d_id in ledger.keys():
		var dist_map: Dictionary = ledger[d_id]
		for c_code in dist_map.keys():
			var entry: Dictionary = dist_map[c_code]
			demand_inserts.append("""
				INSERT OR REPLACE INTO district_class_demand (
					district_id, class_code, expected_population, required_threshold,
					target_instances, placed_instances, vacant_instances,
					demand_met, demand_outstanding, valid_from, valid_to, change_reason_id
				) VALUES (
					'%s', '%s', %.2f, %.2f,
					%d, %d, %d,
					%.2f, %.2f, %d, NULL, %d
				);
			""" % [
				str(entry["district_id"]).replace("'", "''"), str(entry["class_code"]).replace("'", "''"),
				float(entry["expected_population"]), float(entry["required_threshold"]),
				int(entry["target_instances"]), int(entry["placed_instances"]), int(entry["vacant_instances"]),
				float(entry["demand_met"]), float(entry["demand_outstanding"]),
				sim_start_day, reason_id
			])
	if not demand_inserts.is_empty():
		DB_MANAGER.execute_batch(demand_inserts)

## Shared helper to flush batched SQL arrays and optionally emit progress / yield a frame
static func _flush_generation_batch(
	batches: Array,
	on_progress: Callable = Callable(),
	progress_current: float = 0.0,
	progress_total: float = 1.0,
	progress_label: String = ""
) -> void:
	for sql_arr in batches:
		if sql_arr is Array and not (sql_arr as Array).is_empty():
			DB_MANAGER.execute_batch(sql_arr)
			(sql_arr as Array).clear()
	if on_progress.is_valid() and not progress_label.is_empty():
		on_progress.call(progress_current, progress_total, progress_label)
		var loop = Engine.get_main_loop()
		if loop is SceneTree:
			await (loop as SceneTree).process_frame

## Shared helper to insert an establishment, register category/wage bias, expand job slots, and generate tied housing
static func _spawn_establishment_record(
	state: Dictionary,
	estab_inserts: Array[String],
	job_slot_inserts: Array[String],
	dist_id: String,
	building_idx: int,
	unit_door: String,
	owner_org_id: String,
	display_title: String,
	cat_code: String,
	sector_code: String,
	capacity: int,
	is_vacant: int,
	class_def: Dictionary,
	wage_bias: float,
	hosted_sub_orgs: Array = [],
	roster_scale: float = 1.0
) -> int:
	var est_id: int = int(state["est_id"])
	var sim_start_day: int = int(state["sim_start_day"])
	var reason_id: int = int(state["reason_world_gen_id"])
	var cat_id: int = DB_MANAGER.get_label_id("ESTABLISHMENT_CATEGORY", cat_code)
	var owner_sql: String = "'%s'" % owner_org_id if not owner_org_id.is_empty() else "NULL"

	estab_inserts.append("""
		INSERT INTO establishments (
			establishment_id, district_id, building_index, unit_door_number,
			owner_org_id, name, category_id, capacity, is_vacant, valid_from, valid_to, change_reason_id
		) VALUES (%d, '%s', %d, '%s', %s, '%s', %d, %d, %d, %d, NULL, %d);
	""" % [
		est_id, dist_id, building_idx, unit_door.replace("'", "''"),
		owner_sql, display_title.replace("'", "''"), cat_id, capacity, is_vacant, sim_start_day, reason_id
	])

	_register_est_cat(state["by_cat"], cat_code, est_id, dist_id, capacity)
	state["employer_wage_biases"][est_id] = wage_bias

	if is_vacant == 0:
		state["current_slot_id"] = expand_staffing_slots(
			state["available_job_slots"], job_slot_inserts, int(state["current_slot_id"]),
			est_id, dist_id, sector_code, class_def, state["job_definitions"],
			wage_bias, sim_start_day, reason_id, state["rng"],
			owner_org_id, hosted_sub_orgs, roster_scale, state
		)

	var tied_res: Dictionary = _generate_tied_units_from_building_class(
		class_def, state["building_classes"], state["tied_accomm_rules"],
		state["available_tied_housing"], estab_inserts, est_id + 1,
		int(state["total_tied_units_count"]), dist_id, building_idx,
		display_title, owner_org_id, est_id, int(state["initial_wealth_bracket"]),
		int(state["res_unit_cat_id"]), sim_start_day, reason_id,
		state["district_estab_counts"]
	)
	state["total_tied_units_count"] = int(tied_res["total_tied_units_count"])
	state["district_estab_counts"][dist_id] = int(state["district_estab_counts"].get(dist_id, 0)) + 1

	var next_est_id: int = int(tied_res["est_id"])
	state["est_id"] = next_est_id
	return est_id

## Phase A: Seeds organizations, inserts districts, and builds civic/institutional anchors + civic job slots + tied units
static func build_districts_and_civics(state: Dictionary, on_progress: Callable = Callable()) -> void:
	var districts: Dictionary = state["districts"]
	var boroughs: Dictionary = state["boroughs"]
	var archetypes: Dictionary = state["archetypes"]
	var rng: RandomNumberGenerator = state["rng"]
	var sim_start_day: int = int(state["sim_start_day"])
	var sim_start_year: int = int(state["sim_start_year"])
	var era_bounds: Dictionary = state["era_bounds"]
	var default_from_yr: int = int(era_bounds["default_from_year"])
	var default_to_yr: int = int(era_bounds["default_to_year"])
	var open_ended_to_yr: int = int(era_bounds["open_ended_to_year"])
	var reason_world_gen_id: int = int(state["reason_world_gen_id"])
	var batch_size: int = int(state["district_batch_size"])

	var institutions_cfg: Dictionary = state["institutions_cfg"]
	var default_civic_org_id: String = str(state["default_civic_org_id"])
	var seeded_orgs: Array = institutions_cfg.get("seeded_organizations", [])
	var site_wing_templates: Dictionary = state["site_wing_templates"]

	var brand_org_map: Dictionary = state["brand_org_map"]
	var category_org_map: Dictionary = state["category_org_map"]
	var host_orgs_by_category: Dictionary = state["host_orgs_by_category"]
	var org_pay_cadences: Dictionary = state["org_pay_cadences"]
	var borough_police_orgs: Dictionary = state["borough_police_orgs"]

	var org_inserts: Array[String] = []
	for org_def in seeded_orgs:
		if not (org_def is Dictionary):
			continue
		var oid: String = str(org_def.get("org_id", "")).strip_edges()
		assert(not oid.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Seeded organization missing 'org_id'.")
		var parent_raw = org_def.get("parent_org_id", null)
		var parent_sql: String = "NULL" if (parent_raw == null or str(parent_raw).is_empty()) else ("'%s'" % str(parent_raw).replace("'", "''"))
		assert(org_def.has("autonomy_mode") and org_def.has("display_name") and org_def.has("org_type") and org_def.has("legal_status") and org_def.has("institution_rail_class") and org_def.has("default_pay_cadence"),
			"FATAL: [PremisesWorkplaceBuilder] Seeded organization '%s' missing required metadata keys." % oid)
		var autonomy_mode: String = str(org_def["autonomy_mode"])
		var dname: String = str(org_def["display_name"]).replace("'", "''")
		var otype: String = str(org_def["org_type"])
		var lstatus: String = str(org_def["legal_status"])
		var rclass: String = str(org_def["institution_rail_class"])
		org_pay_cadences[oid] = str(org_def["default_pay_cadence"])

		org_inserts.append("""
			INSERT OR IGNORE INTO organizations (
				org_id, parent_org_id, display_name, org_type, legal_status,
				institution_rail_class, autonomy_mode, valid_from, valid_to, change_reason_id
			) VALUES ('%s', %s, '%s', '%s', '%s', '%s', '%s', %d, NULL, %d);
		""" % [oid, parent_sql, dname, otype, lstatus, rclass, autonomy_mode, sim_start_day, reason_world_gen_id])

		for m_title in org_def.get("matched_titles", []):
			brand_org_map[str(m_title)] = oid
		for m_cat in org_def.get("matched_categories", []):
			category_org_map[str(m_cat)] = oid
		for h_cat in org_def.get("host_categories", []):
			var hc: String = str(h_cat)
			if not host_orgs_by_category.has(hc):
				host_orgs_by_category[hc] = []
			host_orgs_by_category[hc].append(oid)

		if org_def.has("per_borough_template") and org_def["per_borough_template"] is Dictionary:
			var tmpl: Dictionary = org_def["per_borough_template"]
			assert(tmpl.has("org_id_pattern") and tmpl.has("display_name_pattern"),
				"FATAL: [PremisesWorkplaceBuilder] per_borough_template on '%s' missing pattern keys." % oid)
			var id_pat: String = str(tmpl["org_id_pattern"])
			var name_pat: String = str(tmpl["display_name_pattern"])
			for b_id in boroughs.keys():
				var b_dict: Dictionary = boroughs[b_id]
				var b_name: String = str(b_dict.get("display_name", b_id))
				var b_slug: String = str(b_id).to_upper().replace("BOROUGH_", "").replace(" ", "_")
				var sub_oid: String = id_pat.replace("{borough_slug}", b_slug)
				var sub_name: String = name_pat.replace("{borough_name}", b_name).replace("'", "''")
				borough_police_orgs[str(b_id)] = sub_oid
				org_pay_cadences[sub_oid] = org_pay_cadences[oid]
				org_inserts.append("""
					INSERT OR IGNORE INTO organizations (
						org_id, parent_org_id, display_name, org_type, legal_status,
						institution_rail_class, autonomy_mode, valid_from, valid_to, change_reason_id
					) VALUES ('%s', '%s', '%s', '%s', '%s', '%s', '%s', %d, NULL, %d);
				""" % [sub_oid, oid, sub_name, otype, lstatus, rclass, autonomy_mode, sim_start_day, reason_world_gen_id])

	var era_brands_all: Dictionary = state["comm_naming"].get("era_brands", {})
	for brand_cat in era_brands_all.keys():
		var entries = era_brands_all[brand_cat]
		if not (entries is Array):
			continue
		for entry in entries:
			if not (entry is Dictionary):
				continue
			var b_org_id: String = str(entry.get("org_id", "")).strip_edges()
			var b_name: String = str(entry.get("name", "")).strip_edges()
			assert(not b_org_id.is_empty() and not b_name.is_empty(),
				"FATAL: [PremisesWorkplaceBuilder] Era brand entry in '%s' missing org_id or name." % str(brand_cat))
			if not b_name.contains("{"):
				brand_org_map[b_name] = b_org_id
			if b_org_id == "ORG:POST_OFFICE":
				continue
			assert(entry.has("institution_rail_class"),
				"FATAL: [PremisesWorkplaceBuilder] Era brand '%s' missing 'institution_rail_class'." % b_org_id)
			var b_rail: String = str(entry["institution_rail_class"])
			var from_yr: int = int(entry["valid_from_year"]) if entry.has("valid_from_year") else default_from_yr
			var to_yr: int = int(entry["valid_to_year"]) if entry.has("valid_to_year") else default_to_yr
			var b_valid_from: int = sim_start_day if from_yr <= sim_start_year else sim_start_day + ((from_yr - sim_start_year) * 365)
			var b_valid_to_sql: String = "NULL" if to_yr >= open_ended_to_yr else str(sim_start_day + (maxi(1, to_yr - sim_start_year + 1) * 365))
			org_pay_cadences[b_org_id] = "MONTHLY_LAST_WORKING_DAY"
			org_inserts.append("""
				INSERT OR IGNORE INTO organizations (
					org_id, parent_org_id, display_name, org_type, legal_status,
					institution_rail_class, autonomy_mode, valid_from, valid_to, change_reason_id
				) VALUES ('%s', NULL, '%s', 'CORPORATION', 'FORMAL', '%s', 'DIRECT', %d, %s, %d);
			""" % [b_org_id, b_name.replace("'", "''"), b_rail, b_valid_from, b_valid_to_sql, reason_world_gen_id])

	if not org_inserts.is_empty():
		DB_MANAGER.execute_batch(org_inserts)

	var dist_inserts: Array[String] = []
	var estab_inserts: Array[String] = []
	var job_slot_inserts: Array[String] = []

	var block_estimates: Dictionary = state["block_estimates"]
	var district_residents_map: Dictionary = state["district_residents_map"]
	var district_naming: Dictionary = state["district_naming"]
	var district_estab_counts: Dictionary = state["district_estab_counts"]
	var street_roots: Array = state["street_roots"]
	var street_suffixes: Array = state["street_suffixes"]
	var street_cap_min: int = int(state["street_cap_min"])
	var street_cap_max: int = int(state["street_cap_max"])
	var civic_naming_formats: Array = state["civic_naming_formats"]
	var total_city_est_pop: float = float(state["total_city_est_pop"])
	var building_classes: Dictionary = state["building_classes"]
	var block_idx: int = 0

	for dist_id in districts.keys():
		var d: Dictionary = districts[dist_id]
		var district_type: String = str(d.get("district_type", ""))
		assert(archetypes.has(district_type), "FATAL: Archetype '%s' not registered." % district_type)

		var arch: Dictionary = archetypes[district_type]
		var is_vacant_plot: bool = bool(d.get("is_vacant_plot", false)) or bool(arch.get("is_vacant_plot", false))
		var coords: Vector2i = d.get("grid_coords", Vector2i(0, 0))
		var g_size: Vector2i = d.get("grid_size", Vector2i(1, 1))
		var building_count: int = 0 if is_vacant_plot else maxi(1, int(d.get("actual_building_count", 1)))
		var pop_range: Array = arch.get("population_range", [0, 0])
		assert(pop_range.size() >= 2, "FATAL: Archetype '%s' missing valid population_range." % district_type)
		var exp_min: int = int(d.get("expected_pop_min", pop_range[0]))
		var exp_max: int = int(d.get("expected_pop_max", pop_range[1]))

		var exp_comm_bldg_slots := 0
		var exp_ind_bldg_slots := 0
		if not is_vacant_plot:
			for alloc_item in d.get("building_allocations", []):
				if not (alloc_item is Dictionary):
					continue
				if int(alloc_item.get("commercial_units", 0)) > 0:
					exp_comm_bldg_slots += 1
				if int(alloc_item.get("industrial_units", 0)) > 0:
					exp_ind_bldg_slots += 1
			var arch_sector_upper: String = str(arch.get("sector_class", "")).to_upper()
			if exp_comm_bldg_slots == 0 and arch_sector_upper == "COMMERCIAL":
				exp_comm_bldg_slots = 1
			if exp_ind_bldg_slots == 0 and arch_sector_upper == "INDUSTRIAL":
				exp_ind_bldg_slots = 1

		var exp_res_units: int = 0 if is_vacant_plot else int(d.get("expected_residential_units", d.get("total_habitable_units", 0)))
		var exp_comm_units: int = 0 if is_vacant_plot else int(d.get("expected_commercial_units", d.get("total_commercial_units", 0)))
		var exp_ind_units: int = 0 if is_vacant_plot else int(d.get("expected_industrial_units", d.get("total_industrial_units", 0)))
		d["expected_residential_units"] = exp_res_units
		d["expected_commercial_units"] = exp_comm_units
		d["expected_industrial_units"] = exp_ind_units
		d["expected_commercial_building_slots"] = exp_comm_bldg_slots
		d["expected_industrial_building_slots"] = exp_ind_bldg_slots

		var borough_id: String = str(d.get("borough_id", "BOROUGH_UNASSIGNED"))
		var borough_name: String = str(boroughs.get(borough_id, {}).get("display_name", "")).replace(" Council", "").strip_edges()

		var used_streets_in_district: Dictionary = {}
		var first_street: Dictionary = _pick_unique_street(street_roots, street_suffixes, used_streets_in_district, rng)
		var street_root: String = first_street["root"]
		var active_street_cap: int = rng.randi_range(street_cap_min, street_cap_max)

		var district_display: String = str(d.get("display_name", dist_id))
		var district_prefix: String = district_display.split(" ")[0] if not district_display.is_empty() else street_root
		if borough_name.is_empty():
			borough_name = district_prefix

		district_naming[dist_id] = {
			"used_streets": used_streets_in_district,
			"street_root": street_root,
			"parcel_street_name": first_street["full"],
			"active_street_cap": active_street_cap,
			"street_door_counter": 1,
			"district_display": district_display,
			"district_prefix": district_prefix,
			"borough_id": borough_id,
			"borough_name": borough_name,
			"used_names": {}
		}
		district_estab_counts[dist_id] = 0
		district_residents_map[dist_id] = []

		dist_inserts.append("""
			INSERT INTO districts (
				district_id, borough_id, display_name, district_type,
				grid_x, grid_z, grid_width, grid_height,
				target_building_count,
				expected_residential_units, expected_commercial_units, expected_industrial_units,
				expected_commercial_building_slots, expected_industrial_building_slots,
				expected_pop_min, expected_pop_max,
				base_unemployment_rate, base_disposable_income, base_zone_health, base_police_heat,
				is_home_turf, valid_from, valid_to, change_reason_id
			) VALUES (
				'%s', '%s', '%s', '%s',
				%d, %d, %d, %d,
				%d,
				%d, %d, %d,
				%d, %d,
				%d, %d,
				%f, %f, %f, %f,
				0, %d, NULL, %d
			);
		""" % [
			dist_id, borough_id, district_display.replace("'", "''"), district_type,
			coords.x, coords.y, g_size.x, g_size.y,
			building_count,
			exp_res_units, exp_comm_units, exp_ind_units,
			exp_comm_bldg_slots, exp_ind_bldg_slots,
			exp_min, exp_max,
			float(d.get("unemployment_rate", 0.0)) / 100.0, float(d.get("avg_disposable_income", 0.0)),
			float(d.get("zone_health_index", 0.0)), float(d.get("actual_police_heat", 0.0)),
			sim_start_day, reason_world_gen_id
		])

		if is_vacant_plot:
			block_idx += 1
			continue

		var dist_est_pop: float = float(block_estimates.get(dist_id, 0.0))

		# Dedicated Institutional Anchor
		var anchor_cat_name: String = str(arch.get("establishment_category", "")).strip_edges().to_upper()
		var anchor_class_def: Dictionary = _lookup_building_class(building_classes, anchor_cat_name) if not anchor_cat_name.is_empty() else {}
		if not anchor_class_def.is_empty() and (str(arch.get("sector_class", "")).to_upper() == "CIVIC" or bool(arch.get("is_public_landmark", false))):
			if _check_explicit_placement_caps(state, anchor_class_def, anchor_cat_name, dist_id, 0):
				_record_placement_counts(state, anchor_cat_name, dist_id, 0)
				assert(arch.has("sector_class"), "FATAL: Archetype '%s' missing mandatory 'sector_class'!" % district_type)
				assert(anchor_class_def.has("default_capacity"), "FATAL: Building class '%s' missing 'default_capacity'." % anchor_cat_name)
				var inst_sector: String = str(arch["sector_class"]).to_upper()
				var base_inst_label: String = str(anchor_class_def.get("display_name", arch.get("display_name", anchor_cat_name)))
				var display_label: String = _format_civic_anchor_title(
					base_inst_label, district_display, borough_name, street_root, civic_naming_formats, rng
				)
				var capacity: int = int(anchor_class_def["default_capacity"])
				var inst_owner_org: String = str(category_org_map.get(anchor_cat_name, default_civic_org_id))
				if anchor_cat_name == "POLICE_STATION" and borough_police_orgs.has(borough_id):
					inst_owner_org = str(borough_police_orgs[borough_id])
				var inst_pop_ratio: float = float(arch.get("pop_ratio", 0.0))
				var inst_pop_scale: float = clampf(total_city_est_pop / inst_pop_ratio, 0.08, 1.0) if inst_pop_ratio > 0.0 else 1.0
				var hosted_orgs: Array = host_orgs_by_category.get(anchor_cat_name, [])

				_spawn_establishment_record(
					state, estab_inserts, job_slot_inserts, dist_id, 0, "MAIN",
					inst_owner_org, display_label, anchor_cat_name, inst_sector,
					capacity, 0, anchor_class_def, 0.0, hosted_orgs, inst_pop_scale
				)
				_record_district_class_demand(
					state, dist_id, anchor_cat_name,
					dist_est_pop, float(anchor_class_def.get("required_customer_threshold", 0.0)), true, false
				)

				if site_wing_templates.has(anchor_cat_name):
					var wing_b_idx: int = 1
					for wing_def in site_wing_templates[anchor_cat_name]:
						if not (wing_def is Dictionary):
							continue
						assert(wing_def.has("wing_code") and wing_def.has("name_suffix") and wing_def.has("category_code") and wing_def.has("capacity_ratio"),
							"FATAL: [PremisesWorkplaceBuilder] Wing template in '%s' missing required keys." % anchor_cat_name)
						var wing_code: String = str(wing_def["wing_code"])
						var wing_cat: String = str(wing_def["category_code"])
						var wing_class_def: Dictionary = _lookup_building_class(building_classes, wing_cat)
						var wing_owner: String = str(wing_def.get("owner_org_id", inst_owner_org))
						var wing_cap: int = maxi(1, int(round(float(capacity) * float(wing_def["capacity_ratio"]))))
						var wing_title: String = "%s — %s" % [display_label, str(wing_def["name_suffix"])]
						_spawn_establishment_record(
							state, estab_inserts, job_slot_inserts, dist_id, wing_b_idx, wing_code,
							wing_owner, wing_title, wing_cat, inst_sector,
							wing_cap, 0, wing_class_def, 0.0, [], 1.0
						)
						_record_district_class_demand(
							state, dist_id, wing_cat,
							dist_est_pop, float(wing_class_def.get("required_customer_threshold", 0.0)), true, false
						)
						wing_b_idx += 1

		# Sub-Block Embedded Civics
		if d.has("embedded_civics"):
			for civic_key in d["embedded_civics"]:
				assert(archetypes.has(civic_key), "FATAL: [PremisesWorkplaceBuilder] Embedded civic archetype '%s' missing." % str(civic_key))
				var c_arch: Dictionary = archetypes[civic_key]
				var c_cat_name: String = str(c_arch.get("establishment_category", civic_key.to_upper())).strip_edges().to_upper()
				var c_inst: Dictionary = _lookup_building_class(building_classes, c_cat_name)
				assert(not c_inst.is_empty(),
					"FATAL: [PremisesWorkplaceBuilder] Embedded civic category '%s' not found in building_classes!" % c_cat_name)
				if not _check_explicit_placement_caps(state, c_inst, c_cat_name, dist_id, 0):
					continue
				_record_placement_counts(state, c_cat_name, dist_id, 0)
				assert(c_arch.has("sector_class"), "FATAL: Embedded civic archetype '%s' missing mandatory 'sector_class'!" % civic_key)
				assert(c_inst.has("default_capacity"), "FATAL: Embedded civic '%s' missing 'default_capacity'." % c_cat_name)
				var c_sector: String = str(c_arch["sector_class"]).to_upper()
				var c_base_label: String = str(c_inst.get("display_name", c_arch.get("display_name", c_cat_name)))
				var c_display: String = _format_civic_anchor_title(
					c_base_label, district_display, borough_name, street_root, civic_naming_formats, rng
				)
				var c_cap: int = int(c_inst["default_capacity"])
				var c_owner_org: String = str(category_org_map.get(c_cat_name, default_civic_org_id))
				if c_cat_name == "POLICE_STATION" and borough_police_orgs.has(borough_id):
					c_owner_org = str(borough_police_orgs[borough_id])
				var c_pop_ratio: float = float(c_arch.get("pop_ratio", 0.0))
				var c_pop_scale: float = clampf(total_city_est_pop / c_pop_ratio, 0.08, 1.0) if c_pop_ratio > 0.0 else 1.0

				_spawn_establishment_record(
					state, estab_inserts, job_slot_inserts, dist_id, 0, "CIVIC_PARCEL",
					c_owner_org, c_display, c_cat_name, c_sector,
					c_cap, 0, c_inst, 0.0, host_orgs_by_category.get(c_cat_name, []), c_pop_scale
				)
				_record_district_class_demand(
					state, dist_id, c_cat_name,
					dist_est_pop, float(c_inst.get("required_customer_threshold", 0.0)), true, false
				)

		if block_idx > 0 and block_idx % batch_size == 0:
			await _flush_generation_batch(
				[dist_inserts, estab_inserts, job_slot_inserts],
				on_progress, float(block_idx), float(maxi(1, districts.size())),
				"Districts & Civics: %d / %d" % [block_idx, districts.size()]
			)

		block_idx += 1

	await _flush_generation_batch([dist_inserts, estab_inserts, job_slot_inserts])

## Phase B: Builds residential establishments and initial households without job/school allocation
static func build_residential_and_households(state: Dictionary, on_progress: Callable = Callable()) -> void:
	var districts: Dictionary = state["districts"]
	var archetypes: Dictionary = state["archetypes"]
	var building_classes: Dictionary = state["building_classes"]
	var cultural: Dictionary = state["cultural"]
	var rng: RandomNumberGenerator = state["rng"]
	var sim_start_day: int = int(state["sim_start_day"])
	var reason_world_gen_id: int = int(state["reason_world_gen_id"])
	var res_unit_cat_id: int = int(state["res_unit_cat_id"])
	var default_civic_org_id: String = str(state["default_civic_org_id"])
	var batch_size: int = int(state["district_batch_size"])
	var res_vacant_prob: float = float(state["res_vacant_prob"])

	var street_roots: Array = state["street_roots"]
	var street_suffixes: Array = state["street_suffixes"]
	var street_cap_min: int = int(state["street_cap_min"])
	var street_cap_max: int = int(state["street_cap_max"])
	var bldg_roots: Array = state["bldg_roots"]
	var bldg_suffixes: Array = state["bldg_suffixes"]
	var fmt_flat_unit: String = str(state["fmt_flat_unit"])
	var fmt_flat_door: String = str(state["fmt_flat_door"])
	var fmt_street_unit: String = str(state["fmt_street_unit"])
	var fmt_street_door: String = str(state["fmt_street_door"])

	var generated_households: Array[Dictionary] = state["generated_households"]
	var district_naming: Dictionary = state["district_naming"]
	var district_estab_counts: Dictionary = state["district_estab_counts"]

	var estab_inserts: Array[String] = []
	var household_inserts: Array[String] = []
	var job_slot_inserts: Array[String] = []
	var est_id: int = int(state["est_id"])
	var current_household_id: int = int(state["current_household_id"])
	var block_idx: int = 0

	for dist_id in districts.keys():
		var d: Dictionary = districts[dist_id]
		var district_type: String = str(d.get("district_type", ""))
		var arch: Dictionary = archetypes[district_type]
		if bool(d.get("is_vacant_plot", false)) or bool(arch.get("is_vacant_plot", false)):
			block_idx += 1
			continue

		var naming: Dictionary = district_naming[dist_id]
		var initial_wealth_bracket: int = int(state["initial_wealth_bracket"])
		var res_tenants_cfg: Dictionary = building_classes.get("residential_tenants", {})
		assert(not res_tenants_cfg.is_empty(),
			"FATAL: [PremisesWorkplaceBuilder] building_classes missing 'residential_tenants'")

		for alloc in d.get("building_allocations", []):
			var b_idx: int = int(alloc["building_index"])
			var num_homes: int = int(alloc["habitable_units"])
			if num_homes <= 0:
				continue

			var res_segments: Array[Dictionary] = []
			for fl_entry in alloc.get("floor_units", []):
				if fl_entry is Dictionary and str(fl_entry.get("sector", "")).to_upper() == "RESIDENTIAL":
					var seg_units: int = int(fl_entry.get("units", 0))
					if seg_units > 0:
						res_segments.append({
							"level": int(fl_entry.get("level", 0)),
							"building_class": str(fl_entry.get("building_class", "")),
							"units": seg_units
						})
			if res_segments.is_empty():
				var fallback_res_class: String = str(alloc.get("residential_class", "")).strip_edges()
				assert(not fallback_res_class.is_empty(),
					"FATAL: [PremisesWorkplaceBuilder] Building allocation %d in '%s' has habitable_units=%d without residential_class or floor_units." % [b_idx, dist_id, num_homes])
				res_segments.append({
					"level": 0,
					"building_class": fallback_res_class,
					"units": num_homes
				})

			var building_name := ""
			var flat_counter: int = 0

			for seg in res_segments:
				var seg_level: int = int(seg["level"])
				var res_type_code: String = str(seg["building_class"]).strip_edges().to_upper()
				assert(res_tenants_cfg.has(res_type_code) and res_tenants_cfg[res_type_code] is Dictionary,
					"FATAL: [PremisesWorkplaceBuilder] Residential class '%s' not found in building_classes['residential_tenants']." % res_type_code)
				var res_class_def: Dictionary = res_tenants_cfg[res_type_code]
				assert(res_class_def.has("tenure_type") and res_class_def.has("default_capacity"),
					"FATAL: [PremisesWorkplaceBuilder] Residential class '%s' missing mandatory 'tenure_type' or 'default_capacity'." % res_type_code)
				var tenure_type: String = str(res_class_def["tenure_type"])
				var unit_cap: int = int(res_class_def["default_capacity"])
				var res_type_id: int = DB_MANAGER.get_label_id("RESIDENCE_TYPE", res_type_code)
				var seg_count: int = int(seg["units"])
				var is_upper_or_multi: bool = (seg_level > 0 or seg_count > 1)

				if is_upper_or_multi and building_name.is_empty():
					var b_root: String = str(bldg_roots[rng.randi() % bldg_roots.size()])
					var b_suf: String = str(bldg_suffixes[rng.randi() % bldg_suffixes.size()])
					building_name = "%s %s" % [b_root, b_suf]

				for _u_idx in range(seg_count):
					var unit_door := ""
					var unit_name := ""
					if is_upper_or_multi:
						flat_counter += 1
						var door_token: String = ("F%d-%d" % [seg_level, flat_counter]) if seg_level != 0 else str(flat_counter)
						unit_door = fmt_flat_door.replace("{door}", door_token)
						unit_name = fmt_flat_unit.replace("{door}", door_token).replace("{building}", building_name)
					else:
						if int(naming["street_door_counter"]) > int(naming["active_street_cap"]):
							var next_street: Dictionary = _pick_unique_street(street_roots, street_suffixes, naming["used_streets"], rng)
							naming["street_root"] = next_street["root"]
							naming["parcel_street_name"] = next_street["full"]
							naming["street_door_counter"] = 1
							naming["active_street_cap"] = rng.randi_range(street_cap_min, street_cap_max)

						var door_num: int = int(naming["street_door_counter"])
						naming["street_door_counter"] = door_num + 1
						unit_door = fmt_street_door.replace("{door}", str(door_num))
						unit_name = fmt_street_unit.replace("{door}", str(door_num)).replace("{street}", str(naming["parcel_street_name"]))

					var is_vacant: int = 1 if (rng.randf() < res_vacant_prob) else 0
					var res_owner_sql: String = "'%s'" % default_civic_org_id if tenure_type == "COUNCIL_TENANT" else "NULL"

					estab_inserts.append("""
						INSERT INTO establishments (
							establishment_id, district_id, building_index, unit_door_number,
							owner_org_id, name, category_id, capacity, is_vacant, valid_from, valid_to, change_reason_id
						) VALUES (%d, '%s', %d, '%s', %s, '%s', %d, %d, %d, %d, NULL, %d);
					""" % [
						est_id, dist_id, b_idx, unit_door, res_owner_sql,
						unit_name.replace("'", "''"), res_unit_cat_id, unit_cap, is_vacant, sim_start_day, reason_world_gen_id
					])

					if is_vacant == 0:
						var cult: Dictionary = roll_household_culture(cultural, rng, district_type)
						var eth_id: int = DB_MANAGER.get_label_id("ETHNICITY", cult["ethnicity"])
						var religion_id: int = DB_MANAGER.get_label_id("RELIGION", cult["religion"])

						household_inserts.append("""
							INSERT INTO households (
								household_id, establishment_id, head_resident_id, residence_type_id,
								wealth_bracket_id, ethnicity_id, religion_id,
								valid_from, valid_to, change_reason_id
							) VALUES (%d, %d, NULL, %d, %d, %d, %d, %d, NULL, %d);
						""" % [
							current_household_id, est_id, res_type_id,
							initial_wealth_bracket, eth_id, religion_id, sim_start_day, reason_world_gen_id
						])

						var unemp_range: Array = arch.get("unemployment_rate_range", [0.0, 0.0])
						generated_households.append({
							"household_id": current_household_id,
							"establishment_id": est_id,
							"district_id": dist_id,
							"district_type": district_type,
							"ethnicity": cult["ethnicity"],
							"ethnicity_id": eth_id,
							"religion": cult["religion"],
							"religion_id": religion_id,
							"surnames_pool": cult["surnames_pool"],
							"unemp_rate": float(unemp_range[0]) if not unemp_range.is_empty() else 0.0
						})
						current_household_id += 1

					est_id += 1
					district_estab_counts[dist_id] = int(district_estab_counts[dist_id]) + 1

					# Co-located Household Domestic Service Establishment
					var co_cat_code: String = str(arch.get("establishment_category", "")).strip_edges().to_upper()
					if is_vacant == 0 and not co_cat_code.is_empty() and not bool(arch.get("is_public_landmark", false)):
						var co_class_def: Dictionary = _lookup_building_class(building_classes, co_cat_code)
						assert(not co_class_def.is_empty(),
							"FATAL: [PremisesWorkplaceBuilder] Co-located category '%s' on '%s' missing in building_classes." % [co_cat_code, district_type])
						assert(co_class_def.has("default_capacity") and co_class_def.has("sector"),
							"FATAL: [PremisesWorkplaceBuilder] Co-located class '%s' missing default_capacity or sector." % co_cat_code)
						state["est_id"] = est_id
						_spawn_establishment_record(
							state, estab_inserts, job_slot_inserts, dist_id, b_idx, "HOUSEHOLD_SERVICE",
							"", "%s — Household Service" % unit_name, co_cat_code,
							str(co_class_def["sector"]).to_upper(), int(co_class_def["default_capacity"]),
							0, co_class_def, _roll_employer_wage_bias(rng), [], 1.0
						)
						est_id = int(state["est_id"])

		state["est_id"] = est_id
		if block_idx > 0 and block_idx % batch_size == 0:
			await _flush_generation_batch(
				[estab_inserts, household_inserts, job_slot_inserts],
				on_progress, float(block_idx), float(maxi(1, districts.size())),
				"Residential & Households: %d / %d" % [block_idx, districts.size()]
			)

		block_idx += 1

	await _flush_generation_batch([estab_inserts, household_inserts, job_slot_inserts])
	state["current_household_id"] = current_household_id

## Phase C: Allocates commercial & industrial establishments based on population/demand rules and generates job slots
static func build_commercial_industrial_and_slots(state: Dictionary, on_progress: Callable = Callable()) -> void:
	var districts: Dictionary = state["districts"]
	var archetypes: Dictionary = state["archetypes"]
	var cultural: Dictionary = state["cultural"]
	var lexicon: Dictionary = state["lexicon"]
	var rng: RandomNumberGenerator = state["rng"]
	var sim_start_year: int = int(state["sim_start_year"])
	var era_bounds: Dictionary = state["era_bounds"]
	var batch_size: int = int(state["district_batch_size"])

	var comm_classes: Dictionary = state["comm_classes"]
	var ind_classes: Dictionary = state["ind_classes"]
	var embedded_civic_classes: Dictionary = state["embedded_civic_classes"]
	var clandestine_classes: Dictionary = state["clandestine_classes"]
	var comm_naming: Dictionary = state["comm_naming"]
	var civic_naming_formats: Array = state["civic_naming_formats"]
	var default_civic_org_id: String = str(state["default_civic_org_id"])
	var brand_org_map: Dictionary = state["brand_org_map"]
	var category_org_map: Dictionary = state["category_org_map"]
	var borough_police_orgs: Dictionary = state["borough_police_orgs"]

	var block_estimates: Dictionary = state["block_estimates"]
	var by_cat: Dictionary = state["by_cat"]
	var commercial_instances_by_type: Dictionary = state["commercial_instances_by_type"]
	var proprietor_hints: Dictionary = state["proprietor_hints"]
	var district_naming: Dictionary = state["district_naming"]
	var district_estab_counts: Dictionary = state["district_estab_counts"]

	var vacant_classes: Dictionary = state["vacant_classes"]
	var building_classes_ref: Dictionary = state["building_classes"]
	var estab_inserts: Array[String] = []
	var job_slot_inserts: Array[String] = []
	var block_idx: int = 0

	for dist_id in districts.keys():
		var d: Dictionary = districts[dist_id]
		var district_type: String = str(d.get("district_type", ""))
		var arch: Dictionary = archetypes[district_type]
		if bool(d.get("is_vacant_plot", false)) or bool(arch.get("is_vacant_plot", false)):
			block_idx += 1
			continue

		var naming: Dictionary = district_naming[dist_id]
		var street_root: String = str(naming["street_root"])
		var district_display: String = str(naming["district_display"])
		var district_prefix: String = str(naming["district_prefix"])
		var borough_id: String = str(naming["borough_id"])
		var borough_name: String = str(naming["borough_name"])
		var used_names_in_district: Dictionary = naming["used_names"]
		var center_vec: Vector2 = SPATIAL_RESOLVER._resolve_vector2(d.get("spatial_anchor", Vector2.ZERO))
		var dist_est_pop: float = float(block_estimates.get(dist_id, 0.0))
		var area_sqm: float = float(d.get("area_sqm", 0.0))
		var enforce_sqm: bool = area_sqm > 0.0
		var remaining_sqm: float = maxf(0.0, area_sqm - float(d.get("built_sqm", 0.0))) if enforce_sqm else 0.0

		for alloc in d.get("building_allocations", []):
			var b_idx: int = int(alloc["building_index"])
			var num_comm: int = int(alloc["commercial_units"])
			var num_ind: int = int(alloc["industrial_units"])

			# Commercial Units (pre-filtered by archetype, caps, catchment viability, and remaining sqm)
			if num_comm > 0:
				for _c in range(num_comm):
					var tenancy: Dictionary = _pick_eligible_tenancy(
						state, comm_classes, embedded_civic_classes, district_type,
						dist_id, b_idx, center_vec, remaining_sqm, enforce_sqm
					)
					if tenancy.is_empty():
						assert(vacant_classes.has("VACANT_COMMERCIAL"),
							"FATAL: [PremisesWorkplaceBuilder] building_classes['vacant_tenants'] missing 'VACANT_COMMERCIAL'.")
						var vac_def: Dictionary = vacant_classes["VACANT_COMMERCIAL"]
						var vac_title: String = "%s — %s" % [street_root, str(vac_def.get("display_name", "Vacant Commercial Premises"))]
						var vac_id: int = _spawn_establishment_record(
							state, estab_inserts, job_slot_inserts, dist_id, b_idx, "SHOP",
							"", vac_title, "VACANT_COMMERCIAL", "COMMERCIAL",
							0, 1, vac_def, 0.0, [], 1.0
						)
						_register_est_cat(by_cat, "COMMERCIAL", vac_id, dist_id, 0)
						_record_district_class_demand(state, dist_id, "VACANT_COMMERCIAL", dist_est_pop, 0.0, false, true)
						continue

					var cat_code: String = str(tenancy["code"])
					var req_threshold: float = float(tenancy["_req_threshold"])
					var travel_dist: float = float(tenancy["_travel_dist"])
					var shared_ratio: float = float(tenancy["_shared_ratio"])
					if travel_dist > 0.0 and shared_ratio < 1.0:
						SPATIAL_RESOLVER.mark_catchment_served_districts(center_vec, districts, travel_dist, cat_code)

					_record_placement_counts(state, cat_code, dist_id, b_idx)
					_record_establishment_footprint(d, tenancy, building_classes_ref)
					if enforce_sqm:
						remaining_sqm = float(d.get("vacant_sqm", 0.0))

					var name_result: Dictionary = _generate_business_name(
						cat_code, tenancy, false, district_type,
						street_root, district_prefix, district_display, borough_name, sim_start_year, era_bounds,
						comm_naming, civic_naming_formats, cultural, lexicon, used_names_in_district, rng
					)
					var display_title: String = str(name_result["title"])
					used_names_in_district[display_title] = true
					var next_est_id: int = int(state["est_id"])
					if name_result.has("proprietor"):
						proprietor_hints[next_est_id] = name_result["proprietor"]

					assert(tenancy.has("default_capacity"), "FATAL: [PremisesWorkplaceBuilder] Commercial class '%s' missing 'default_capacity'." % cat_code)
					var cap: int = int(tenancy["default_capacity"])

					var comm_owner_org: String = ""
					if category_org_map.has(cat_code):
						comm_owner_org = str(category_org_map[cat_code])
					elif cat_code == "LOCAL_POLICE_POST" and borough_police_orgs.has(borough_id):
						comm_owner_org = str(borough_police_orgs[borough_id])
					elif str(tenancy.get("sector", "")).to_upper() == "CIVIC_SERVICE" and not bool(tenancy.get("use_proprietor_name", true)):
						comm_owner_org = default_civic_org_id
					else:
						for b_title in brand_org_map.keys():
							if display_title == b_title or display_title.begins_with("%s (" % b_title):
								comm_owner_org = str(brand_org_map[b_title])
								break

					assert(tenancy.has("sector"), "FATAL: Commercial tenancy '%s' missing mandatory 'sector' field!" % cat_code)
					var comm_sector: String = str(tenancy["sector"]).to_upper()
					var wage_bias: float = 0.0 if not comm_owner_org.is_empty() else _roll_employer_wage_bias(rng)

					var spawned_id: int = _spawn_establishment_record(
						state, estab_inserts, job_slot_inserts, dist_id, b_idx, "SHOP",
						comm_owner_org, display_title, cat_code, comm_sector,
						cap, 0, tenancy, wage_bias, [], 1.0
					)

					if not commercial_instances_by_type.has(cat_code):
						commercial_instances_by_type[cat_code] = []
					commercial_instances_by_type[cat_code].append(center_vec)
					_register_est_cat(by_cat, "COMMERCIAL", spawned_id, dist_id, cap)
					_record_district_class_demand(
						state, dist_id, cat_code,
						dist_est_pop, req_threshold, true, false
					)

			# Industrial Units (pre-filtered by archetype, caps, catchment viability, and remaining sqm)
			if num_ind > 0:
				for _i in range(num_ind):
					var ind_tenancy: Dictionary = _pick_eligible_tenancy(
						state, ind_classes, {}, district_type,
						dist_id, b_idx, center_vec, remaining_sqm, enforce_sqm
					)
					if ind_tenancy.is_empty():
						assert(vacant_classes.has("VACANT_INDUSTRIAL"),
							"FATAL: [PremisesWorkplaceBuilder] building_classes['vacant_tenants'] missing 'VACANT_INDUSTRIAL'.")
						var vac_ind_def: Dictionary = vacant_classes["VACANT_INDUSTRIAL"]
						var vac_ind_title: String = "%s — %s" % [street_root, str(vac_ind_def.get("display_name", "Vacant Industrial Premises"))]
						var vac_ind_id: int = _spawn_establishment_record(
							state, estab_inserts, job_slot_inserts, dist_id, b_idx, "WORKS",
							"", vac_ind_title, "VACANT_INDUSTRIAL", "INDUSTRIAL",
							0, 1, vac_ind_def, 0.0, [], 1.0
						)
						_register_est_cat(by_cat, "INDUSTRIAL", vac_ind_id, dist_id, 0)
						_record_district_class_demand(state, dist_id, "VACANT_INDUSTRIAL", dist_est_pop, 0.0, false, true)
						continue

					var i_code: String = str(ind_tenancy["code"])
					var i_req_threshold: float = float(ind_tenancy["_req_threshold"])
					var i_travel_dist: float = float(ind_tenancy["_travel_dist"])
					var i_shared_ratio: float = float(ind_tenancy["_shared_ratio"])
					if i_travel_dist > 0.0 and i_shared_ratio < 1.0:
						SPATIAL_RESOLVER.mark_catchment_served_districts(center_vec, districts, i_travel_dist, i_code)

					_record_placement_counts(state, i_code, dist_id, b_idx)
					_record_establishment_footprint(d, ind_tenancy, building_classes_ref)
					if enforce_sqm:
						remaining_sqm = float(d.get("vacant_sqm", 0.0))

					var ind_name_res: Dictionary = _generate_business_name(
						i_code, ind_tenancy, true, district_type,
						street_root, district_prefix, district_display, borough_name, sim_start_year, era_bounds,
						comm_naming, civic_naming_formats, cultural, lexicon, used_names_in_district, rng
					)
					var i_title: String = str(ind_name_res["title"])
					used_names_in_district[i_title] = true
					if ind_name_res.has("proprietor"):
						proprietor_hints[int(state["est_id"])] = ind_name_res["proprietor"]

					assert(ind_tenancy.has("default_capacity"), "FATAL: [PremisesWorkplaceBuilder] Industrial class '%s' missing 'default_capacity'." % i_code)
					assert(ind_tenancy.has("sector"), "FATAL: Industrial tenancy '%s' missing mandatory 'sector' field!" % i_code)
					var i_cap: int = int(ind_tenancy["default_capacity"])
					var i_sector: String = str(ind_tenancy["sector"]).to_upper()
					var spawned_ind_id: int = _spawn_establishment_record(
						state, estab_inserts, job_slot_inserts, dist_id, b_idx, "WORKS",
						"", i_title, i_code, i_sector,
						i_cap, 0, ind_tenancy, _roll_employer_wage_bias(rng), [], 1.0
					)
					if not commercial_instances_by_type.has(i_code):
						commercial_instances_by_type[i_code] = []
					commercial_instances_by_type[i_code].append(center_vec)
					_register_est_cat(by_cat, "INDUSTRIAL", spawned_ind_id, dist_id, i_cap)
					_record_district_class_demand(state, dist_id, i_code, dist_est_pop, i_req_threshold, true, false)

		# Sparse Clandestine Establishments (when flavour overlay provides clandestine_tenants)
		if not clandestine_classes.is_empty():
			assert(clandestine_classes.has("_spawn_probability"),
				"FATAL: [PremisesWorkplaceBuilder] clandestine_tenants missing '_spawn_probability'.")
			var clan_spawn_prob: float = float(clandestine_classes["_spawn_probability"])
			if clan_spawn_prob > 0.0 and rng.randf() < clan_spawn_prob:
				var clan_pool: Array[Dictionary] = []
				for c_code in clandestine_classes.keys():
					if str(c_code).begins_with("_"):
						continue
					var c_def: Dictionary = clandestine_classes[c_code]
					var c_spawns: Array = c_def.get("spawns_in_archetypes", [])
					if c_spawns.has(district_type) or c_spawns.is_empty():
						assert(c_def.has("weight"), "FATAL: [PremisesWorkplaceBuilder] Clandestine class '%s' missing 'weight'." % str(c_code))
						var cw: int = int(c_def["weight"])
						assert(cw > 0, "FATAL: [PremisesWorkplaceBuilder] Clandestine class '%s' weight must be > 0." % str(c_code))
						clan_pool.append({"code": c_code, "weight": cw, "data": c_def})
				if not clan_pool.is_empty():
					var total_cw := 0
					for ce in clan_pool:
						total_cw += int(ce["weight"])
					assert(total_cw > 0, "FATAL: [PremisesWorkplaceBuilder] Clandestine pool total weight must be > 0.")
					var cr: int = rng.randi() % total_cw
					var cacc := 0
					var chosen_clan: Dictionary = clan_pool[0]
					for ce in clan_pool:
						cacc += int(ce["weight"])
						if cr < cacc:
							chosen_clan = ce
							break
					var clan_code: String = str(chosen_clan["code"])
					var clan_def: Dictionary = chosen_clan["data"]
					if _check_explicit_placement_caps(state, clan_def, clan_code, dist_id, 0):
						_record_placement_counts(state, clan_code, dist_id, 0)
						var clan_name_res: Dictionary = _generate_business_name(
							clan_code, clan_def, false, district_type,
							street_root, district_prefix, district_display, borough_name, sim_start_year, era_bounds,
							comm_naming, civic_naming_formats, cultural, lexicon, used_names_in_district, rng
						)
						var clan_title: String = str(clan_name_res["title"])
						used_names_in_district[clan_title] = true
						if clan_name_res.has("proprietor"):
							proprietor_hints[int(state["est_id"])] = clan_name_res["proprietor"]
						assert(clan_def.has("default_capacity") and clan_def.has("sector"),
							"FATAL: [PremisesWorkplaceBuilder] Clandestine class '%s' missing default_capacity or sector." % clan_code)
						var spawned_clan_id: int = _spawn_establishment_record(
							state, estab_inserts, job_slot_inserts, dist_id, 0, "CLANDESTINE",
							"", clan_title, clan_code, str(clan_def["sector"]).to_upper(),
							int(clan_def["default_capacity"]), 0, clan_def, _roll_employer_wage_bias(rng), [], 1.0
						)
						_register_est_cat(by_cat, "ILLICIT_CLANDESTINE", spawned_clan_id, dist_id, int(clan_def["default_capacity"]))
						_record_district_class_demand(state, dist_id, clan_code, dist_est_pop, 0.0, true, false)

		# Single-Entity District Canonical Establishment Guarantee (backed by building_classes)
		if int(district_estab_counts[dist_id]) == 0:
			var fallback_cat: String = str(arch.get("establishment_category", district_type.to_upper())).strip_edges().to_upper()
			var fallback_class_def: Dictionary = _lookup_building_class(building_classes_ref, fallback_cat)
			assert(not fallback_class_def.is_empty(),
				"FATAL: [PremisesWorkplaceBuilder] Canonical category '%s' for district '%s' not found in building_classes." % [fallback_cat, dist_id])
			assert(fallback_class_def.has("default_capacity"),
				"FATAL: [PremisesWorkplaceBuilder] Canonical class '%s' missing 'default_capacity'." % fallback_cat)
			assert(fallback_class_def.has("sector") or arch.has("sector_class"),
				"FATAL: [PremisesWorkplaceBuilder] Canonical class '%s' / archetype '%s' missing 'sector'." % [fallback_cat, district_type])
			var fallback_cap: int = int(fallback_class_def["default_capacity"])
			var fallback_title: String = _format_civic_anchor_title(
				str(fallback_class_def.get("display_name", arch.get("display_name", fallback_cat))),
				district_display, borough_name, street_root, civic_naming_formats, rng
			)
			var fallback_sector: String = str(fallback_class_def.get("sector", arch.get("sector_class", ""))).to_upper()
			var fallback_owner: String = str(category_org_map.get(fallback_cat, default_civic_org_id if fallback_sector == "CIVIC" else ""))

			_record_establishment_footprint(d, fallback_class_def, building_classes_ref)
			_spawn_establishment_record(
				state, estab_inserts, job_slot_inserts, dist_id, 0, "MAIN",
				fallback_owner, fallback_title, fallback_cat, fallback_sector,
				fallback_cap, 0, fallback_class_def, 0.0, [], 1.0
			)
			_record_district_class_demand(state, dist_id, fallback_cat, dist_est_pop, 0.0, true, false)

		if block_idx > 0 and block_idx % batch_size == 0:
			await _flush_generation_batch(
				[estab_inserts, job_slot_inserts],
				on_progress, float(block_idx), float(maxi(1, districts.size())),
				"Commercial & Industrial: %d / %d" % [block_idx, districts.size()]
			)

		block_idx += 1

	await _flush_generation_batch([estab_inserts, job_slot_inserts])

## Resolves active city save directory for export_demand_audit.csv; fails loudly if unavailable
static func _resolve_city_save_dir(state: Dictionary) -> String:
	var ws: Dictionary = state.get("world_state", {})
	var meta: Dictionary = ws.get("metadata", {})
	if meta.has("save_dir") and not str(meta["save_dir"]).strip_edges().is_empty():
		return str(meta["save_dir"]).strip_edges()
	assert(meta.has("active_slot_id") and not str(meta["active_slot_id"]).strip_edges().is_empty(),
		"FATAL: [PremisesWorkplaceBuilder] export_demand_audit_csv enabled but world_state.metadata missing 'active_slot_id' or 'save_dir'.")
	var slot_id: String = str(meta["active_slot_id"]).strip_edges()
	return "user://saves/%s" % slot_id

## Exports district_class_demand audit rows into export_demand_audit.csv inside the active city save folder
static func _write_demand_audit_csv(state: Dictionary) -> void:
	if not bool(state["export_demand_audit_csv"]):
		return
	var save_dir: String = _resolve_city_save_dir(state)
	var mk_err := DirAccess.make_dir_recursive_absolute(save_dir)
	assert(mk_err == OK or DirAccess.dir_exists_absolute(save_dir),
		"FATAL: [PremisesWorkplaceBuilder] Failed to ensure save directory '%s' for export_demand_audit.csv (err=%d)." % [save_dir, mk_err])

	var csv_path: String = save_dir.path_join("export_demand_audit.csv")
	var file := FileAccess.open(csv_path, FileAccess.WRITE)
	assert(file != null,
		"FATAL: [PremisesWorkplaceBuilder] Failed to open '%s' for writing." % csv_path)

	file.store_line("district_id,class_code,expected_population,required_threshold,target_instances,placed_instances,vacant_instances,demand_met,demand_outstanding")
	var ledger: Dictionary = state["demand_ledger"]
	var dist_keys: Array = ledger.keys()
	dist_keys.sort()
	for d_id in dist_keys:
		var dist_map: Dictionary = ledger[d_id]
		var class_keys: Array = dist_map.keys()
		class_keys.sort()
		for c_code in class_keys:
			var row: Dictionary = dist_map[c_code]
			file.store_line("\"%s\",\"%s\",%.2f,%.2f,%d,%d,%d,%.2f,%.2f" % [
				str(row["district_id"]).replace("\"", "\"\""),
				str(row["class_code"]).replace("\"", "\"\""),
				float(row["expected_population"]),
				float(row["required_threshold"]),
				int(row["target_instances"]),
				int(row["placed_instances"]),
				int(row["vacant_instances"]),
				float(row["demand_met"]),
				float(row["demand_outstanding"])
			])
	file.close()

## Returns the canonical physical_state dictionary consumed by CitizenDemographicsHydrator and DunbarGraphWeaver
static func finalize_physical_state(state: Dictionary) -> Dictionary:
	_flush_demand_ledger_to_db(state)
	_write_demand_audit_csv(state)
	SystemLogger.log_info("  ✓ Pass 2: Generated %d establishments, %d active households, %d vacant tied living units, and %d workplace positions." % [
		int(state["est_id"]) - 1,
		int(state["current_household_id"]) - 1,
		int(state["total_tied_units_count"]),
		(state["available_job_slots"] as Array).size()
	])
	return {
		"districts": state["districts"],
		"by_cat": state["by_cat"],
		"households": state["generated_households"],
		"district_residents_map": state["district_residents_map"],
		"available_job_slots": state["available_job_slots"],
		"available_tied_housing": state["available_tied_housing"],
		"proprietor_hints": state["proprietor_hints"],
		"employer_wage_biases": state["employer_wage_biases"],
		"org_pay_cadences": state["org_pay_cadences"],
		"demand_ledger": state["demand_ledger"]
	}

## Looks up a class definition across any tenant group dictionary in building_classes (and flavour overlays)
static func _lookup_building_class(building_classes: Dictionary, cat_name: String) -> Dictionary:
	var key: String = cat_name.strip_edges().to_upper()
	if building_classes.has(key) and building_classes[key] is Dictionary:
		return building_classes[key]
	for top_key in building_classes.keys():
		if str(top_key).begins_with("_") or str(top_key).begins_with("default_"):
			continue
		var group = building_classes[top_key]
		if group is Dictionary and group.has(key) and group[key] is Dictionary:
			return group[key]
	return {}

## Updates district built_sqm and vacant_sqm when an establishment with a specific footprint_sqm spawns
static func _record_establishment_footprint(d: Dictionary, class_def: Dictionary, building_classes: Dictionary) -> void:
	var area_sqm: float = float(d.get("area_sqm", 0.0))
	if area_sqm <= 0.0:
		return
	assert(class_def.has("footprint_sqm") or building_classes.has("default_footprint_sqm"),
		"FATAL: [PremisesWorkplaceBuilder] Missing 'footprint_sqm' on class and 'default_footprint_sqm' on building_classes.")
	var fp: float = float(class_def.get("footprint_sqm", building_classes.get("default_footprint_sqm", 0.0)))
	assert(fp > 0.0, "FATAL: [PremisesWorkplaceBuilder] footprint_sqm must be > 0.")
	var cur_built: float = float(d.get("built_sqm", 0.0))
	var new_built: float = minf(area_sqm, cur_built + fp)
	d["built_sqm"] = new_built
	d["vacant_sqm"] = maxf(0.0, area_sqm - new_built)

static func _pick_unique_street(
	street_roots: Array,
	street_suffixes: Array,
	used_streets: Dictionary,
	rng: RandomNumberGenerator
) -> Dictionary:
	for _attempt in range(40):
		var root: String = str(street_roots[rng.randi() % street_roots.size()])
		var suf: String = str(street_suffixes[rng.randi() % street_suffixes.size()])
		var full: String = "%s %s" % [root, suf]
		if not used_streets.has(full):
			used_streets[full] = true
			return {"root": root, "suffix": suf, "full": full}

	var fallback_root: String = str(street_roots[rng.randi() % street_roots.size()])
	var fallback_suf: String = str(street_suffixes[rng.randi() % street_suffixes.size()])
	var idx: int = used_streets.size() + 1
	var qualified: String = "%s %s (%d)" % [fallback_root, fallback_suf, idx]
	used_streets[qualified] = true
	return {"root": fallback_root, "suffix": fallback_suf, "full": qualified}

static func _format_civic_anchor_title(
	base_trade_name: String,
	district_display: String,
	borough_name: String,
	street_root: String,
	civic_formats: Array,
	rng: RandomNumberGenerator
) -> String:
	assert(not civic_formats.is_empty(), "FATAL: [PremisesWorkplaceBuilder] civic_naming_formats cannot be empty.")
	var fmt: String = str(civic_formats[rng.randi() % civic_formats.size()])
	return fmt.replace("{district_name}", district_display).replace("{borough_name}", borough_name).replace("{street_root}", street_root).replace("{trade}", base_trade_name)

## Rolls an employer-level wage generosity bias [-1.0..+1.0] representing owner generosity & future-planning vs. greed
static func _roll_employer_wage_bias(rng: RandomNumberGenerator) -> float:
	return clampf((rng.randf() + rng.randf() - 1.0), -1.0, 1.0)

## Computes an establishment's wage generosity bias directly from a proprietor/manager's OCEAN personality traits
static func compute_ocean_wage_bias(ocean_traits: Dictionary) -> float:
	var agreeableness: float = float(ocean_traits.get("agreeableness", 0.5))
	var conscientiousness: float = float(ocean_traits.get("conscientiousness", 0.5))
	var openness: float = float(ocean_traits.get("openness", 0.5))
	return clampf((0.45 * agreeableness) + (0.35 * conscientiousness) + (0.20 * openness) - 0.50, -1.0, 1.0)

## Resolves an era-appropriate brand, pub, civic/location-anchored, or family proprietor business title
static func _generate_business_name(
	cat_code: String,
	tenancy: Dictionary,
	is_industrial: bool,
	district_type: String,
	street_root: String,
	district_prefix: String,
	district_display: String,
	borough_name: String,
	calendar_year: int,
	era_bounds: Dictionary,
	comm_naming: Dictionary,
	civic_naming_formats: Array,
	cultural: Dictionary,
	lexicon: Dictionary,
	used_names: Dictionary,
	rng: RandomNumberGenerator
) -> Dictionary:
	var base_trade_name: String = str(tenancy.get("display_name", cat_code))
	var allow_proprietor: bool = bool(tenancy.get("use_proprietor_name", true))
	var forced_ethnicity: String = str(tenancy.get("proprietor_ethnicity", "")).strip_edges()
	var default_from_yr: int = int(era_bounds["default_from_year"])
	var default_to_yr: int = int(era_bounds["default_to_year"])

	# 1. Era-Windowed Corporate / High-Street Chains
	var era_brands: Dictionary = comm_naming.get("era_brands", {})
	if era_brands.has(cat_code):
		var active_brands: Array[String] = []
		for entry in era_brands[cat_code]:
			if entry is Dictionary:
				var from_yr: int = int(entry.get("valid_from_year", default_from_yr))
				var to_yr: int = int(entry.get("valid_to_year", default_to_yr))
				if calendar_year >= from_yr and calendar_year <= to_yr:
					active_brands.append(str(entry["name"]))
		if not active_brands.is_empty():
			var raw_brand: String = active_brands[rng.randi() % active_brands.size()]
			var resolved_brand: String = raw_brand.replace("{street_root}", street_root).replace("{district_prefix}", district_prefix)
			if used_names.has(resolved_brand) and not raw_brand.contains("{"):
				resolved_brand = "%s (%s)" % [resolved_brand, street_root]
			return { "title": resolved_brand }

	# 2. Data-Driven Proper Venue Name Pools
	var named_pools: Dictionary = comm_naming.get("named_pools", {})
	if named_pools.has(cat_code) and named_pools[cat_code] is Array:
		var pool_names: Array = named_pools[cat_code]
		if not pool_names.is_empty():
			var candidate_title: String = str(pool_names[rng.randi() % pool_names.size()])
			if used_names.has(candidate_title):
				candidate_title = "%s (%s)" % [candidate_title, street_root]
			return { "title": candidate_title }

	# 3. Non-Proprietor / Civic Establishments
	if not allow_proprietor:
		var civic_title: String = _format_civic_anchor_title(
			base_trade_name, district_display, borough_name, street_root, civic_naming_formats, rng
		)
		if used_names.has(civic_title):
			civic_title = "%s (%s)" % [civic_title, street_root]
		return { "title": civic_title }

	# 4. Industrial Formats
	if is_industrial:
		var ind_formats: Array = comm_naming.get("industrial_formats", [])
		assert(not ind_formats.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing 'industrial_formats' in commercial_naming.")
		var fmt: String = str(ind_formats[rng.randi() % ind_formats.size()])
		var cult: Dictionary = _resolve_proprietor_culture(cultural, rng, district_type, forced_ethnicity)
		var pool_key: String = str(cult["surnames_pool"])
		assert(lexicon.has(pool_key), "FATAL: [PremisesWorkplaceBuilder] Lexicon missing surnames pool '%s'." % pool_key)
		var surnames_arr: Array = lexicon[pool_key]
		assert(not surnames_arr.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Surnames pool '%s' is empty." % pool_key)
		var surname: String = str(surnames_arr[rng.randi() % surnames_arr.size()])
		var title: String = fmt.replace("{surname}", surname).replace("{district_prefix}", district_prefix).replace("{street_root}", street_root).replace("{trade}", base_trade_name)
		var res: Dictionary = { "title": title }
		if fmt.contains("{surname}"):
			res["proprietor"] = {
				"surname": surname,
				"ethnicity": cult["ethnicity"],
				"religion": cult["religion"],
				"surnames_pool": pool_key
			}
		return res

	# 5. Independent Commercial Trades
	assert(comm_naming.has("family_trade_probability"), "FATAL: [PremisesWorkplaceBuilder] Missing 'family_trade_probability' in commercial_naming.")
	var fam_prob: float = 1.0 if not forced_ethnicity.is_empty() else float(comm_naming["family_trade_probability"])
	if rng.randf() < fam_prob:
		var fam_formats: Array = comm_naming.get("family_formats", [])
		assert(not fam_formats.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing 'family_formats' in commercial_naming.")
		var fmt: String = str(fam_formats[rng.randi() % fam_formats.size()])
		var cult: Dictionary = _resolve_proprietor_culture(cultural, rng, district_type, forced_ethnicity)
		var pool_key: String = str(cult["surnames_pool"])
		assert(lexicon.has(pool_key), "FATAL: [PremisesWorkplaceBuilder] Lexicon missing surnames pool '%s'." % pool_key)
		var surnames_arr: Array = lexicon[pool_key]
		assert(not surnames_arr.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Surnames pool '%s' is empty." % pool_key)
		var surname: String = str(surnames_arr[rng.randi() % surnames_arr.size()])
		var initial_char: String = char(65 + (rng.randi() % 26))
		var title: String = fmt.replace("{initial}", initial_char).replace("{surname}", surname).replace("{trade}", base_trade_name)
		if used_names.has(title):
			title = "%s (%s)" % [title, street_root]
		return {
			"title": title,
			"proprietor": {
				"surname": surname,
				"ethnicity": cult["ethnicity"],
				"religion": cult["religion"],
				"surnames_pool": pool_key
			}
		}
	else:
		var loc_formats: Array = comm_naming.get("location_formats", [])
		assert(not loc_formats.is_empty(), "FATAL: [PremisesWorkplaceBuilder] Missing 'location_formats' in commercial_naming.")
		var fmt: String = str(loc_formats[rng.randi() % loc_formats.size()])
		var title: String = fmt.replace("{street_root}", street_root).replace("{district_prefix}", district_prefix).replace("{trade}", base_trade_name)
		if used_names.has(title):
			title = "%s (%s)" % [title, street_root]
		return { "title": title }

static func _resolve_proprietor_culture(
	cultural: Dictionary,
	rng: RandomNumberGenerator,
	district_type: String,
	forced_ethnicity: String
) -> Dictionary:
	if forced_ethnicity.is_empty():
		return roll_household_culture(cultural, rng, district_type)
	var ethnicities: Dictionary = cultural.get("ethnicities", {})
	assert(ethnicities.has(forced_ethnicity),
		"FATAL: [PremisesWorkplaceBuilder] Forced proprietor_ethnicity '%s' not found in cultural.ethnicities." % forced_ethnicity)
	var eth_profile: Dictionary = ethnicities[forced_ethnicity]
	var defaults: Dictionary = cultural.get("defaults", {})
	assert(defaults.has("secular_or_unaffiliated_religion_key"),
		"FATAL: [PremisesWorkplaceBuilder] cultural.defaults missing 'secular_or_unaffiliated_religion_key'.")
	var rel_weights: Dictionary = eth_profile.get("religion_distribution", {})
	var chosen_rel: String = str(defaults["secular_or_unaffiliated_religion_key"])
	var roll: float = rng.randf()
	var cumulative: float = 0.0
	for rel in rel_weights.keys():
		cumulative += float(rel_weights[rel])
		if roll <= cumulative:
			chosen_rel = str(rel)
			break
	assert(eth_profile.has("surnames_pool"),
		"FATAL: [PremisesWorkplaceBuilder] Ethnicity '%s' missing 'surnames_pool'." % forced_ethnicity)
	return {
		"ethnicity": forced_ethnicity,
		"religion": chosen_rel,
		"surnames_pool": eth_profile["surnames_pool"]
	}

static func _generate_tied_units_from_building_class(
	class_def: Dictionary,
	building_classes: Dictionary,
	tied_accomm_rules: Dictionary,
	available_tied_housing: Dictionary,
	estab_inserts: Array[String],
	starting_est_id: int,
	starting_tied_count: int,
	dist_id: String,
	building_idx: int,
	parent_display_label: String,
	owner_org_id: String,
	parent_workplace_id: int,
	initial_wealth_bracket: int,
	res_unit_cat_id: int,
	sim_start_day: int,
	reason_world_gen_id: int,
	district_estab_counts: Dictionary
) -> Dictionary:
	var est_id: int = starting_est_id
	var total_tied_units_count: int = starting_tied_count
	var tied_accomms_cfg: Dictionary = building_classes.get("tied_accommodations", {})
	var requested_counts: Dictionary = {}
	var occupants_per_unit: float = float(tied_accomm_rules["occupants_per_unit"])
	var max_units_per_estab: int = int(tied_accomm_rules["max_units_per_establishment"])
	assert(occupants_per_unit > 0.0 and max_units_per_estab > 0,
		"FATAL: [PremisesWorkplaceBuilder] Invalid tied_accommodation_rules bounds.")

	if class_def.has("staffing_roster") and class_def["staffing_roster"] is Array:
		for r_item in class_def["staffing_roster"]:
			if not (r_item is Dictionary):
				continue
			var t_key: String = str(r_item.get("tied_accomodation", "")).strip_edges()
			if t_key.is_empty():
				continue
			var t_max: int = 0
			if r_item.has("target_count") and r_item["target_count"] is Array and (r_item["target_count"] as Array).size() >= 1:
				var t_range: Array = r_item["target_count"]
				t_max = maxi(1, int(t_range[t_range.size() - 1]))
			elif r_item.has("max_count"):
				t_max = maxi(1, int(r_item["max_count"]))
			elif r_item.has("min_count"):
				t_max = maxi(1, int(r_item["min_count"]))
			else:
				assert(false, "FATAL: [PremisesWorkplaceBuilder] Roster item with tied_accomodation '%s' missing target_count or scaling count." % t_key)
			requested_counts[t_key] = int(requested_counts.get(t_key, 0)) + t_max

	if class_def.has("client_profile") and class_def["client_profile"] is Dictionary:
		var c_prof: Dictionary = class_def["client_profile"]
		var ct_key: String = str(c_prof.get("tied_accomodation", "")).strip_edges()
		if not ct_key.is_empty():
			assert(class_def.has("default_capacity"),
				"FATAL: [PremisesWorkplaceBuilder] Class with client_profile tied accommodation missing 'default_capacity'.")
			var c_cap: int = int(class_def["default_capacity"])
			requested_counts[ct_key] = maxi(int(requested_counts.get(ct_key, 0)), maxi(1, int(round(float(c_cap) / occupants_per_unit))))

	var owner_sql: String = "'%s'" % owner_org_id if not owner_org_id.is_empty() else "NULL"

	for tied_type in requested_counts.keys():
		var t_code: String = str(tied_type)
		assert(tied_accomms_cfg.has(t_code) and tied_accomms_cfg[t_code] is Dictionary,
			"FATAL: [PremisesWorkplaceBuilder] Tied accommodation '%s' missing from building_classes['tied_accommodations']." % t_code)
		var t_spec: Dictionary = tied_accomms_cfg[t_code]
		assert(t_spec.has("tenure_type") and t_spec.has("default_capacity"),
			"FATAL: [PremisesWorkplaceBuilder] tied_accommodations['%s'] missing tenure_type or default_capacity." % t_code)

		var int_res_type_id: int = DB_MANAGER.get_label_id("RESIDENCE_TYPE", t_code)
		var int_tenure_type: String = str(t_spec["tenure_type"])
		var max_cap_units: int = maxi(1, int(round(float(t_spec["default_capacity"]) / occupants_per_unit)))
		var units_to_generate: int = clampi(int(requested_counts[t_code]), 1, mini(max_cap_units, max_units_per_estab))

		if not available_tied_housing.has(t_code):
			available_tied_housing[t_code] = []

		for u_idx in range(units_to_generate):
			var unit_num: int = u_idx + 1
			var unit_door: String = "Room %d" % unit_num
			var unit_title: String = "%s %s %s" % [parent_display_label, t_code.replace("_", " ").capitalize(), unit_door]

			estab_inserts.append("""
				INSERT INTO establishments (
					establishment_id, district_id, building_index, unit_door_number,
					owner_org_id, name, category_id, capacity, is_vacant, valid_from, valid_to, change_reason_id
				) VALUES (%d, '%s', %d, '%s', %s, '%s', %d, 2, 1, %d, NULL, %d);
			""" % [
				est_id, dist_id, building_idx, unit_door, owner_sql,
				unit_title.replace("'", "''"), res_unit_cat_id, sim_start_day, reason_world_gen_id
			])

			available_tied_housing[t_code].append({
				"establishment_id": est_id,
				"district_id": dist_id,
				"residence_type": t_code,
				"residence_type_id": int_res_type_id,
				"wealth_bracket_id": initial_wealth_bracket,
				"tenure_type": int_tenure_type,
				"parent_workplace_id": parent_workplace_id,
				"require_unmarried": bool(t_spec.get("require_unmarried", false)),
				"relocates_family": bool(t_spec.get("relocates_family", false))
			})

			total_tied_units_count += 1
			est_id += 1
			district_estab_counts[dist_id] = int(district_estab_counts.get(dist_id, 0)) + 1

	return {
		"est_id": est_id,
		"total_tied_units_count": total_tied_units_count
	}

## Resolves standardized schedule, wage bracket, and unsocial/shift uplift for a role
static func resolve_standardized_compensation(
	master_job: Dictionary,
	job_definitions: Dictionary,
	employer_wage_bias: float,
	estab_multiplier: float = 1.0,
	estab_bonus: float = 0.0
) -> Dictionary:
	var work_schedules: Dictionary = job_definitions.get("work_schedules", {})
	var wage_brackets: Dictionary = job_definitions.get("wage_brackets", {})
	var shift_uplifts: Dictionary = job_definitions.get("shift_uplifts", {})
	var shift_rotations: Dictionary = job_definitions.get("shift_rotations", {})

	var sched_key: String = str(master_job.get("work_schedule", ""))
	assert(not sched_key.is_empty() and work_schedules.has(sched_key), "FATAL: [PremisesWorkplaceBuilder] Role missing valid 'work_schedule' key '%s'." % sched_key)
	var sched_def: Dictionary = work_schedules[sched_key]

	var bracket_key: String = str(master_job.get("wage_bracket", ""))
	assert(not bracket_key.is_empty() and wage_brackets.has(bracket_key), "FATAL: [PremisesWorkplaceBuilder] Role missing valid 'wage_bracket' key '%s'." % bracket_key)
	var bracket_def: Dictionary = wage_brackets[bracket_key]

	assert(sched_def.has("schedule_window") and sched_def.has("weekly_hours") and sched_def.has("pay_cadence"),
		"FATAL: [PremisesWorkplaceBuilder] Schedule '%s' missing schedule_window, weekly_hours, or pay_cadence." % sched_key)
	assert(bracket_def.has("pay_basis") and bracket_def.has("min_rate") and bracket_def.has("midpoint_rate") and bracket_def.has("max_rate"),
		"FATAL: [PremisesWorkplaceBuilder] Wage bracket '%s' missing required rate/basis keys." % bracket_key)

	var schedule_window: String = str(sched_def["schedule_window"])
	var weekly_hours: float = float(sched_def["weekly_hours"])
	var pay_cadence: String = str(sched_def["pay_cadence"])
	var pay_basis: String = str(bracket_def["pay_basis"])

	var min_rate: float = float(bracket_def["min_rate"])
	var mid_rate: float = float(bracket_def["midpoint_rate"])
	var max_rate: float = float(bracket_def["max_rate"])

	if pay_basis == "FLAT_STIPEND":
		return {
			"schedule_window": schedule_window,
			"weekly_hours": weekly_hours,
			"pay_cadence": pay_cadence,
			"pay_basis": pay_basis,
			"hourly_rate": 0.0
		}

	var base_rate: float = mid_rate
	if employer_wage_bias >= 0.0:
		base_rate = mid_rate + (employer_wage_bias * (max_rate - mid_rate))
	else:
		base_rate = mid_rate + (employer_wage_bias * (mid_rate - min_rate))

	var uplift_pct: float = 0.0
	if pay_basis == "HOURLY":
		if schedule_window == "SHIFTS_ROTATING":
			assert(sched_def.has("rotation_pattern"),
				"FATAL: [PremisesWorkplaceBuilder] Rotating schedule '%s' missing 'rotation_pattern'." % sched_key)
			var rot_key: String = str(sched_def["rotation_pattern"])
			assert(shift_rotations.has(rot_key) and shift_rotations[rot_key] is Dictionary,
				"FATAL: [PremisesWorkplaceBuilder] Shift rotation pattern '%s' missing in job_definitions." % rot_key)
			var rot_def: Dictionary = shift_rotations[rot_key]
			var splits: Dictionary = rot_def.get("shift_splits", {})
			for s_win in splits.keys():
				uplift_pct += float(splits[s_win]) * float(shift_uplifts.get(s_win, 0.0))
		else:
			uplift_pct = float(shift_uplifts.get(schedule_window, 0.0))

	var final_rate: float = snappedf(((base_rate * (1.0 + uplift_pct)) * estab_multiplier) + estab_bonus, 0.05)
	return {
		"schedule_window": schedule_window,
		"weekly_hours": weekly_hours,
		"pay_cadence": pay_cadence,
		"pay_basis": pay_basis,
		"hourly_rate": final_rate
	}

## Resolves and validates role metadata with explicit fail-loud assertions
static func _resolve_roster_role_spec(item: Dictionary, host_def: Dictionary, master_job: Dictionary, estab_id: int, job_code: String) -> Dictionary:
	var contract_type_code: String = ""
	if item.has("contract_type"):
		contract_type_code = str(item["contract_type"])
	elif host_def.has("contract_type"):
		contract_type_code = str(host_def["contract_type"])
	elif master_job.has("contract_type"):
		contract_type_code = str(master_job["contract_type"])
	else:
		assert(false, "FATAL: Job role '%s' (establishment %d) is missing mandatory 'contract_type'." % [job_code, estab_id])

	var contract_class: String = str(item.get("contract_class", master_job.get("contract_class", "")))
	assert(not contract_class.is_empty(), "FATAL: Role '%s' missing mandatory 'contract_class'." % job_code)

	var edu_req: String = str(item.get("education_required", master_job.get("education_required", "")))
	assert(not edu_req.is_empty(), "FATAL: Role '%s' missing mandatory 'education_required'." % job_code)

	assert(master_job.has("social_tier") and master_job.has("intel_clearance"),
		"FATAL: Role '%s' missing social_tier or intel_clearance." % job_code)

	return {
		"contract_type_id": DB_MANAGER.get_label_id("CONTRACT_TYPE", contract_type_code),
		"contract_class": contract_class,
		"contract_class_id": DB_MANAGER.get_label_id("CONTRACT_CLASS", contract_class),
		"edu_req": edu_req,
		"min_education_level_id": DB_MANAGER.get_label_id("EDUCATION_LEVEL", edu_req),
		"social_tier": str(master_job["social_tier"]),
		"intel_clearance": float(master_job["intel_clearance"])
	}

## Appends a single job slot record to slots_array and SQL insert batch
static func _append_job_slot(
	slots_array: Array[Dictionary],
	sql_inserts: Array[String],
	slot_id: int,
	estab_id: int,
	dist_id: String,
	employer_org_id: String,
	sector_category_id: int,
	job_code: String,
	role_spec: Dictionary,
	sched_id: int,
	pay_cadence: String,
	pay_basis: String,
	rate: float,
	hours: float,
	is_field: bool,
	tied_res: String,
	sim_start_day: int,
	reason_id: int
) -> void:
	var role_id: int = DB_MANAGER.get_label_id("ROLE_TITLE", job_code)
	slots_array.append({
		"slot_id": slot_id,
		"estab_id": estab_id,
		"district_id": dist_id,
		"employer_org_id": employer_org_id,
		"sector_category_id": sector_category_id,
		"role_title": job_code,
		"role_title_id": role_id,
		"contract_class": role_spec["contract_class"],
		"contract_class_id": role_spec["contract_class_id"],
		"contract_type_id": role_spec["contract_type_id"],
		"edu_req": role_spec["edu_req"],
		"min_education_level_id": role_spec["min_education_level_id"],
		"schedule_window_id": sched_id,
		"pay_cadence": pay_cadence,
		"pay_basis": pay_basis,
		"social_tier": role_spec["social_tier"],
		"intel_clearance": role_spec["intel_clearance"],
		"rate": rate,
		"hours": hours,
		"is_field_worker": is_field,
		"tied_accomodation": tied_res
	})
	sql_inserts.append("""
		INSERT INTO workplace_job_slots (
			slot_id, establishment_id, sector_category_id, role_title_id,
			contract_class_id, contract_type_id, min_education_level_id, schedule_window_id,
			weekly_hours, hourly_rate, is_field_worker,
			is_filled, active_resident_id, valid_from, valid_to, change_reason_id
		) VALUES (
			%d, %d, %d, %d,
			%d, %d, %d, %d,
			%.1f, %.2f, %d,
			0, NULL, %d, NULL, %d
		);
	""" % [
		slot_id, estab_id, sector_category_id, role_id,
		role_spec["contract_class_id"], role_spec["contract_type_id"],
		role_spec["min_education_level_id"], sched_id,
		hours, rate, 1 if is_field else 0,
		sim_start_day, reason_id
	])

static func expand_staffing_slots(
	slots_array: Array[Dictionary],
	sql_inserts: Array[String],
	starting_slot_id: int,
	estab_id: int,
	dist_id: String,
	sector_category_code: String,
	host_def: Dictionary,
	job_definitions: Dictionary,
	employer_wage_bias: float,
	sim_start_day: int,
	reason_id: int,
	rng: RandomNumberGenerator,
	primary_org_id: String = "",
	hosted_sub_orgs: Array = [],
	roster_scale: float = 1.0,
	build_state: Dictionary = {}
) -> int:
	var slot_id_counter: int = starting_slot_id
	var estab_multiplier: float = float(host_def.get("wage_multiplier", 1.0))
	var estab_bonus: float = float(host_def.get("wage_bonus", 0.0))

	assert(not sector_category_code.is_empty(), "FATAL: Empty sector_category provided for establishment ID %d!" % estab_id)
	var sector_category_id: int = DB_MANAGER.get_label_id("SECTOR_CATEGORY", sector_category_code)

	assert(job_definitions.has("roles") and job_definitions["roles"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] job_definitions missing canonical 'roles' dictionary.")
	var master_roles: Dictionary = job_definitions["roles"]

	if host_def.has("staffing_roster"):
		assert(host_def["staffing_roster"] is Array,
			"FATAL: [PremisesWorkplaceBuilder] staffing_roster must be an Array for establishment %d." % estab_id)
		for item in host_def["staffing_roster"]:
			assert(item is Dictionary, "FATAL: [PremisesWorkplaceBuilder] staffing_roster entry must be a Dictionary.")
			var job_code: String = str(item.get("job_id", item.get("role_title", "")))
			assert(not job_code.is_empty(), "FATAL: Staffing roster entry missing 'job_id' or 'role_title' in establishment %d!" % estab_id)
			assert(master_roles.has(job_code), "FATAL: Undefined job role '%s' referenced in staffing roster for establishment %d!" % [job_code, estab_id])
			var master_job: Dictionary = master_roles[job_code]
			var role_spec: Dictionary = _resolve_roster_role_spec(item, host_def, master_job, estab_id, job_code)

			var role_multiplier: float = float(item.get("wage_multiplier", estab_multiplier))
			var role_bonus: float = float(item.get("wage_bonus", estab_bonus))
			var comp: Dictionary = resolve_standardized_compensation(master_job, job_definitions, employer_wage_bias, role_multiplier, role_bonus)

			var schedule_code: String = str(item.get("schedule_window", comp["schedule_window"]))
			var sched_id: int = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", schedule_code)
			var hours: float = float(item.get("weekly_hours", comp["weekly_hours"]))
			var resolved_rate: float = float(item["hourly_rate"]) if item.has("hourly_rate") else float(comp["hourly_rate"])
			var is_field: bool = bool(item.get("is_field_worker", master_job.get("is_field_worker", false)))
			var tied_res: String = str(item.get("tied_accomodation", ""))

			var has_scaling: bool = item.has("min_count") or item.has("pop_threshold") or item.has("residents_per_slot") or item.has("max_count") or item.has("scaling_condition")
			var count: int = 0
			if has_scaling:
				assert(not build_state.is_empty(),
					"FATAL: [PremisesWorkplaceBuilder] Population-scaled role '%s' requires build_state context." % job_code)
				count = _evaluate_role_slot_count(item, build_state, dist_id, rng, roster_scale)
			else:
				assert(item.has("target_count") and item["target_count"] is Array and (item["target_count"] as Array).size() >= 1,
					"FATAL: [PremisesWorkplaceBuilder] Role '%s' missing valid 'target_count'." % job_code)
				var count_range: Array = item["target_count"]
				var raw_min: int = maxi(0, int(count_range[0]))
				var raw_max: int = maxi(raw_min, int(count_range[count_range.size() - 1]))
				var min_functional_slots: int = int(round(float(raw_min) * clampf(roster_scale, 0.0, 1.0)))
				var max_functional_slots: int = maxi(min_functional_slots, int(round(float(raw_max) * roster_scale)))
				count = rng.randi_range(min_functional_slots, max_functional_slots)

			for slot_idx in range(count):
				var s_id: int = slot_id_counter
				slot_id_counter += 1
				var slot_org_id: String = primary_org_id
				if not hosted_sub_orgs.is_empty():
					slot_org_id = str(hosted_sub_orgs[slot_idx % hosted_sub_orgs.size()])
				_append_job_slot(
					slots_array, sql_inserts, s_id, estab_id, dist_id, slot_org_id,
					sector_category_id, job_code, role_spec, sched_id,
					comp["pay_cadence"], comp["pay_basis"], resolved_rate, hours,
					is_field, tied_res, sim_start_day, reason_id
				)

	else:
		assert(host_def.has("employee_range") or host_def.has("default_employees"),
			"FATAL: [PremisesWorkplaceBuilder] Host '%s' lacks staffing_roster, employee_range, and default_employees." % str(host_def.get("display_name", estab_id)))
		var emp_range: Array = host_def.get("employee_range", host_def.get("default_employees"))
		assert(emp_range.size() >= 2, "FATAL: [PremisesWorkplaceBuilder] Invalid employee_range on establishment %d." % estab_id)
		var count: int = rng.randi_range(int(emp_range[0]), int(emp_range[1]))
		assert(host_def.has("fallback_role"),
			"FATAL: [PremisesWorkplaceBuilder] Host '%s' without staffing_roster missing explicit 'fallback_role'." % str(host_def.get("display_name", estab_id)))
		var fallback_job: String = str(host_def["fallback_role"])
		assert(master_roles.has(fallback_job), "FATAL: Fallback role '%s' missing in job_definitions!" % fallback_job)
		var master: Dictionary = master_roles[fallback_job]
		var role_spec: Dictionary = _resolve_roster_role_spec({}, host_def, master, estab_id, fallback_job)

		var comp: Dictionary = resolve_standardized_compensation(master, job_definitions, employer_wage_bias, estab_multiplier, estab_bonus)
		var fallback_sched_id: int = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", str(comp["schedule_window"]))
		var default_hours: float = float(comp["weekly_hours"])
		var rate: float = float(comp["hourly_rate"])

		for _i in range(count):
			var s_id: int = slot_id_counter
			slot_id_counter += 1
			_append_job_slot(
				slots_array, sql_inserts, s_id, estab_id, dist_id, primary_org_id,
				sector_category_id, fallback_job, role_spec, fallback_sched_id,
				comp["pay_cadence"], comp["pay_basis"], rate, default_hours,
				false, "", sim_start_day, reason_id
			)

	return slot_id_counter

static func _resolve_class_footprint_sqm(class_def: Dictionary, building_classes: Dictionary) -> float:
	assert(class_def.has("footprint_sqm") or building_classes.has("default_footprint_sqm"),
		"FATAL: [PremisesWorkplaceBuilder] Missing 'footprint_sqm' on class and 'default_footprint_sqm' on building_classes.")
	var fp: float = float(class_def.get("footprint_sqm", building_classes.get("default_footprint_sqm", 0.0)))
	assert(fp > 0.0, "FATAL: [PremisesWorkplaceBuilder] footprint_sqm must be > 0.")
	return fp

static func _check_catchment_viability(
	state: Dictionary,
	class_def: Dictionary,
	cat_code: String,
	center_vec: Vector2
) -> Dictionary:
	var has_pop_req: bool = class_def.has("required_customer_threshold") or class_def.has("customer_travel_distance_m")
	if not has_pop_req:
		return {"viable": true, "req_threshold": 0.0, "travel_dist": 0.0, "shared_ratio": 1.0}
	assert(class_def.has("customer_travel_distance_m") and class_def.has("required_customer_threshold") and class_def.has("shared_population_ratio"),
		"FATAL: [PremisesWorkplaceBuilder] Class '%s' with catchment pop rules requires customer_travel_distance_m, required_customer_threshold, and shared_population_ratio." % cat_code)
	var travel_dist: float = float(class_def["customer_travel_distance_m"])
	var req_threshold: float = float(class_def["required_customer_threshold"])
	var shared_ratio: float = float(class_def["shared_population_ratio"])
	assert(shared_ratio >= 0.0 and shared_ratio <= 1.0,
		"FATAL: [PremisesWorkplaceBuilder] Class '%s' shared_population_ratio must be in [0.0, 1.0]." % cat_code)
	var existing_list: Array = state["commercial_instances_by_type"].get(cat_code, [])
	var viable: bool = SPATIAL_RESOLVER.is_catchment_viable(
		center_vec, existing_list, state["districts"], state["block_estimates"],
		travel_dist, req_threshold, shared_ratio, cat_code
	)
	return {"viable": viable, "req_threshold": req_threshold, "travel_dist": travel_dist, "shared_ratio": shared_ratio}

static func _pick_eligible_tenancy(
	state: Dictionary,
	primary_classes: Dictionary,
	secondary_classes: Dictionary,
	district_type: String,
	dist_id: String,
	building_idx: int,
	center_vec: Vector2,
	remaining_sqm: float,
	enforce_sqm: bool
) -> Dictionary:
	var rng: RandomNumberGenerator = state["rng"]
	var building_classes_ref: Dictionary = state["building_classes"]
	var pool: Array[Dictionary] = []

	for src_idx in range(2):
		var src_dict: Dictionary = primary_classes if src_idx == 0 else secondary_classes
		var is_primary: bool = (src_idx == 0)
		for code in src_dict.keys():
			if str(code).begins_with("_"):
				continue
			var item: Dictionary = src_dict[code]
			if not is_primary and not item.has("weight"):
				continue
			var spawns: Array = item.get("spawns_in_archetypes", [])
			if not (spawns.has(district_type) or spawns.is_empty()):
				continue
			if is_primary:
				assert(item.has("weight"), "FATAL: [PremisesWorkplaceBuilder] Class '%s' missing 'weight'." % str(code))
			var w: int = int(item["weight"])
			assert(w > 0, "FATAL: [PremisesWorkplaceBuilder] Class '%s' weight must be > 0." % str(code))

			var cat_code: String = str(code)
			if not _check_explicit_placement_caps(state, item, cat_code, dist_id, building_idx):
				continue
			if enforce_sqm and _resolve_class_footprint_sqm(item, building_classes_ref) > remaining_sqm:
				continue
			var catch_res: Dictionary = _check_catchment_viability(state, item, cat_code, center_vec)
			if not bool(catch_res["viable"]):
				continue

			pool.append({
				"code": cat_code,
				"weight": w,
				"data": item,
				"req_threshold": float(catch_res["req_threshold"]),
				"travel_dist": float(catch_res["travel_dist"]),
				"shared_ratio": float(catch_res["shared_ratio"])
			})

	if pool.is_empty():
		return {}

	var total_w := 0
	for entry in pool:
		total_w += int(entry["weight"])
	var r: int = rng.randi() % total_w
	var acc := 0
	var chosen: Dictionary = pool[0]
	for entry in pool:
		acc += int(entry["weight"])
		if r < acc:
			chosen = entry
			break

	var res: Dictionary = chosen["data"].duplicate()
	res["code"] = chosen["code"]
	res["_req_threshold"] = chosen["req_threshold"]
	res["_travel_dist"] = chosen["travel_dist"]
	res["_shared_ratio"] = chosen["shared_ratio"]
	return res

static func pick_tenancy(rng: RandomNumberGenerator, primary_classes: Dictionary, secondary_classes: Dictionary, district_type: String) -> Dictionary:
	var pool: Array[Dictionary] = []
	for code in primary_classes.keys():
		if str(code).begins_with("_"):
			continue
		var item: Dictionary = primary_classes[code]
		var spawns: Array = item.get("spawns_in_archetypes", [])
		if spawns.has(district_type) or spawns.is_empty():
			assert(item.has("weight"), "FATAL: [PremisesWorkplaceBuilder] Class '%s' missing 'weight'." % str(code))
			var w: int = int(item["weight"])
			assert(w > 0, "FATAL: [PremisesWorkplaceBuilder] Class '%s' weight must be > 0." % str(code))
			pool.append({"code": code, "display_name": item.get("display_name", code), "weight": w, "data": item})

	for code in secondary_classes.keys():
		if str(code).begins_with("_"):
			continue
		var item: Dictionary = secondary_classes[code]
		if not item.has("weight"):
			continue
		var spawns: Array = item.get("spawns_in_archetypes", [])
		if spawns.has(district_type) or spawns.is_empty():
			var w: int = int(item["weight"])
			assert(w > 0, "FATAL: [PremisesWorkplaceBuilder] Secondary class '%s' weight must be > 0." % str(code))
			pool.append({"code": code, "display_name": item.get("display_name", code), "weight": w, "data": item})

	assert(not pool.is_empty(), "FATAL: [PremisesWorkplaceBuilder] No eligible tenancy classes found for district_type '%s'." % district_type)

	var total_w := 0
	for entry in pool:
		total_w += int(entry["weight"])
	assert(total_w > 0, "FATAL: [PremisesWorkplaceBuilder] Total tenancy weight for '%s' must be > 0." % district_type)

	var r: int = rng.randi() % total_w
	var acc := 0
	for entry in pool:
		acc += int(entry["weight"])
		if r < acc:
			var res: Dictionary = entry["data"].duplicate()
			res["code"] = entry["code"]
			return res

	var fallback_res: Dictionary = pool[0]["data"].duplicate()
	fallback_res["code"] = pool[0]["code"]
	return fallback_res

static func _register_est_cat(by_cat: Dictionary, cat_name: String, est_id: int, dist_id: String, capacity: int = 100) -> void:
	if not by_cat.has(cat_name):
		by_cat[cat_name] = []
	by_cat[cat_name].append({"id": est_id, "district_id": dist_id, "capacity": capacity})

static func roll_household_culture(cultural: Dictionary, rng: RandomNumberGenerator, district_type: String) -> Dictionary:
	assert(cultural.has("district_ethnic_weights") and cultural["district_ethnic_weights"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] cultural missing 'district_ethnic_weights'.")
	assert(cultural.has("defaults") and cultural["defaults"] is Dictionary,
		"FATAL: [PremisesWorkplaceBuilder] cultural missing 'defaults'.")
	var weights_key := "high_density" if district_type.begins_with("high_density") else ("commercial" if district_type == "commercial" else "suburban_low_density")
	var dew: Dictionary = cultural["district_ethnic_weights"]
	assert(dew.has(weights_key), "FATAL: [PremisesWorkplaceBuilder] district_ethnic_weights missing key '%s'." % weights_key)
	var dist_weights: Dictionary = dew[weights_key]
	var defaults: Dictionary = cultural["defaults"]
	assert(defaults.has("fallback_ethnicity") and defaults.has("secular_or_unaffiliated_religion_key"),
		"FATAL: [PremisesWorkplaceBuilder] cultural.defaults missing required keys.")

	var chosen_eth: String = str(defaults["fallback_ethnicity"])
	var roll := rng.randf()
	var cumulative := 0.0
	for eth in dist_weights.keys():
		cumulative += float(dist_weights[eth])
		if roll <= cumulative:
			chosen_eth = str(eth)
			break

	assert(cultural.has("ethnicities") and (cultural["ethnicities"] as Dictionary).has(chosen_eth),
		"FATAL: [PremisesWorkplaceBuilder] Ethnicity '%s' missing in cultural.ethnicities." % chosen_eth)
	var eth_profile: Dictionary = cultural["ethnicities"][chosen_eth]
	var rel_weights: Dictionary = eth_profile["religion_distribution"]
	var chosen_rel: String = str(defaults["secular_or_unaffiliated_religion_key"])

	roll = rng.randf()
	cumulative = 0.0
	for rel in rel_weights.keys():
		cumulative += float(rel_weights[rel])
		if roll <= cumulative:
			chosen_rel = str(rel)
			break

	assert(eth_profile.has("surnames_pool"),
		"FATAL: [PremisesWorkplaceBuilder] Ethnicity '%s' missing 'surnames_pool'." % chosen_eth)
	return {
		"ethnicity": chosen_eth,
		"religion": chosen_rel,
		"surnames_pool": eth_profile["surnames_pool"]
	}