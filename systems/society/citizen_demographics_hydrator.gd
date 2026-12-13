# res://systems/society/citizen_demographics_hydrator.gd
class_name CitizenDemographicsHydrator
extends RefCounted

const DB_MANAGER = preload("res://systems/db_manager.gd")
const CALENDAR_HELPER = preload("res://systems/calendar_helper.gd")
const SPATIAL_RESOLVER = preload("res://systems/spatial_demand_resolver.gd")
const MANIFEST_MANAGER = preload("res://systems/scenario_manifest_manager.gd")
const HOUSEHOLD_COMPOSER = preload("res://systems/society/household_composition_generator.gd")
const PERSONALITY_HYDRATOR = preload("res://systems/society/citizen_personality_hydrator.gd")
const FAMILY_WEAVER = preload("res://systems/society/family_tree_weaver.gd")
const ANCHOR_ALLOCATOR = preload("res://systems/society/unified_anchor_allocator.gd")
const SPATIAL_RADIUS_INDEX = preload("res://systems/society/spatial_radius_index.gd")
const GENERATION_AUDITOR = preload("res://systems/society/society_generation_auditor.gd")
const ROUTE_ROUND_SEEDER = preload("res://systems/society/route_round_seeder.gd")

## Pass 3: Orchestrates household composition, OCEAN/cognitive/clinical profiles, kinship trees, labor, org governance, and calendar schedules
## Legacy single-call entry point (delegates to the 2 phased hydrators for zero duplication)
static func run(
	physical_state: Dictionary,
	demographics: Dictionary,
	lexicon: Dictionary,
	job_definitions: Dictionary,
	cultural: Dictionary,
	rng: RandomNumberGenerator,
	on_progress: Callable
) -> void:
	var hydration_ctx: Dictionary = await hydrate_households_and_residents(
		physical_state, demographics, lexicon, rng, on_progress
	)
	await allocate_roles_and_housing(
		physical_state, hydration_ctx, demographics, lexicon, job_definitions, cultural, rng, on_progress
	)

## Phase 1 (Pre-Index Wave 1): Hydrates households, residents, OCEAN/clinical profiles, and nuclear kinship without job/school allocation
static func hydrate_households_and_residents(
	physical_state: Dictionary,
	demographics: Dictionary,
	lexicon: Dictionary,
	rng: RandomNumberGenerator,
	on_progress: Callable = Callable()
) -> Dictionary:
	var districts: Dictionary = physical_state.get("districts", {})
	var generated_households: Array[Dictionary] = physical_state["households"]
	var district_residents_map: Dictionary = physical_state["district_residents_map"]

	var archetypes_cfg: Dictionary = MANIFEST_MANAGER.load_module("archetypes")
	assert(archetypes_cfg.has("setup") and archetypes_cfg["setup"] is Dictionary and archetypes_cfg["setup"].has("education_penalty_zone_health_threshold"),
		"FATAL: [CitizenDemographicsHydrator] archetypes.setup missing 'education_penalty_zone_health_threshold'!")
	var edu_zone_health_threshold: float = float(archetypes_cfg["setup"]["education_penalty_zone_health_threshold"])

	assert(demographics.has("hydration_rules") and demographics["hydration_rules"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] demographics missing 'hydration_rules'!")
	var hydration_rules: Dictionary = demographics["hydration_rules"]
	assert(hydration_rules.has("deprivation_unemp_multiplier"),
		"FATAL: [CitizenDemographicsHydrator] hydration_rules missing 'deprivation_unemp_multiplier'!")
	var deprivation_unemp_mult: float = float(hydration_rules["deprivation_unemp_multiplier"])

	var ocean_rules: Dictionary = MANIFEST_MANAGER.load_module("ocean_personality")
	var kinship_rules: Dictionary = FAMILY_WEAVER.get_kinship_rules(demographics)

	var cfg := ConfigFile.new()
	var err: int = cfg.load(MANIFEST_MANAGER.BUSINESS_RULES_PATH)
	assert(err == OK, "FATAL: [CitizenDemographicsHydrator] Could not load business_rules.cfg")
	var hh_flush_batch: int = maxi(25, int(cfg.get_value("city_generation", "household_flush_batch_size", 250)))

	var sim_start_day: int = CALENDAR_HELPER.get_simulation_start_day()
	var reason_world_gen_id: int = DB_MANAGER.get_label_id("CHANGE_REASON", "WORLD_GENERATION")
	var male_gender_id: int = DB_MANAGER.get_label_id("GENDER", "M")
	var female_gender_id: int = DB_MANAGER.get_label_id("GENDER", "F")

	var behavioral_tag_label_ids: Dictionary = {}
	var profiles_cfg: Dictionary = ocean_rules.get("neurodivergence_and_clinical_profiles", {})
	for tag_code in profiles_cfg.keys():
		behavioral_tag_label_ids[str(tag_code)] = DB_MANAGER.get_label_id("BEHAVIORAL_TAG", str(tag_code))
	var personality_flag_label_ids: Dictionary = _resolve_personality_flag_label_ids(ocean_rules)

	var resident_inserts: Array[String] = []
	var behavioral_tag_inserts: Array[String] = []
	var edge_inserts: Array[String] = []
	var resident_updates: Array[String] = []

	var residents_by_id: Dictionary = {}
	var household_members_by_hh: Dictionary = {}
	var household_meta: Dictionary = {}
	var kin_graph: Dictionary = {}

	var current_resident_id: int = 1
	var total_hh: int = generated_households.size()
	var hh_idx: int = 0
	var is_headless: bool = (DisplayServer.get_name() == "headless")
	var pass3_start_ms: int = Time.get_ticks_msec()
	var chunk_start_ms: int = pass3_start_ms
	var cohort_tracker: Dictionary = HOUSEHOLD_COMPOSER.create_cohort_tracker(demographics)

	SystemLogger.log_info("  [Pass 3A] Hydrating %d households (residents, OCEAN/clinical profiles, nuclear kinship)..." % total_hh)

	for hh in generated_households:
		hh_idx += 1
		var hh_surnames_pool: String = str(hh["surnames_pool"])
		assert(lexicon.has(hh_surnames_pool) and lexicon[hh_surnames_pool] is Array and not lexicon[hh_surnames_pool].is_empty(),
			"FATAL: [CitizenDemographicsHydrator] Lexicon missing required surname pool '%s'!" % hh_surnames_pool)
		var surname_list: Array = lexicon[hh_surnames_pool]
		var family_surname: String = str(surname_list[rng.randi() % surname_list.size()]).replace("'", "''")
		var district_type: String = str(hh["district_type"])
		assert(hh.has("unemp_rate"), "FATAL: [CitizenDemographicsHydrator] Household payload missing 'unemp_rate'!")
		var unemp_rate: float = float(hh["unemp_rate"])
		var deprivation_ratio: float = clampf(unemp_rate * deprivation_unemp_mult, 0.0, 1.0)
		var home_estab_id: int = int(hh["establishment_id"])
		var hh_id: int = int(hh["household_id"])
		var hh_dist_id: String = str(hh["district_id"])
		assert(districts.has(hh_dist_id),
			"FATAL: [CitizenDemographicsHydrator] Missing district '%s' in physical_state['districts']!" % hh_dist_id)
		var dist_data: Dictionary = districts[hh_dist_id]
		assert(dist_data.has("zone_health_index"),
			"FATAL: [CitizenDemographicsHydrator] District '%s' missing 'zone_health_index'!" % hh_dist_id)
		var is_deprived_zone: bool = float(dist_data["zone_health_index"]) < edu_zone_health_threshold
		var home_pos: Vector2 = SPATIAL_RESOLVER._resolve_vector2(dist_data.get("spatial_anchor", Vector2.ZERO))

		var arch_nudges: Dictionary = PERSONALITY_HYDRATOR.get_archetype_nudges(archetypes_cfg, district_type)
		var planned_members: Array[Dictionary] = HOUSEHOLD_COMPOSER.generate_household_composition(demographics, rng, cohort_tracker)

		var youngest_child_age: int = -1
		var is_married_couple: bool = false
		for m in planned_members:
			var m_role: String = str(m.get("role_in_home", ""))
			if m_role == "CHILD":
				var c_age: int = int(m["age"])
				if youngest_child_age < 0 or c_age < youngest_child_age:
					youngest_child_age = c_age
			elif m_role == "SPOUSE":
				is_married_couple = bool(m.get("is_married", true))

		household_meta[hh_id] = {
			"household_id": hh_id,
			"establishment_id": home_estab_id,
			"district_id": hh_dist_id,
			"district_type": district_type,
			"home_pos": home_pos,
			"ethnicity_id": int(hh["ethnicity_id"]),
			"religion": str(hh.get("religion", "")),
			"religion_id": int(hh["religion_id"]),
			"surnames_pool": str(hh.get("surnames_pool", "surnames")),
			"unemp_rate": unemp_rate,
			"youngest_child_age": youngest_child_age,
			"is_married_couple": is_married_couple,
			"relocated_to_tied": false
		}

		var hh_member_records: Array[Dictionary] = []
		var head_traits: Dictionary = {}
		var spouse_traits: Dictionary = {}

		for member in planned_members:
			var r_id := current_resident_id
			current_resident_id += 1
			district_residents_map[hh_dist_id].append(r_id)

			var is_male: bool = bool(member["is_male"])
			var gender_code: String = "MALE" if is_male else "FEMALE"
			var age_years: int = int(member["age"])
			var is_head: bool = bool(member.get("is_head", false))
			var is_married: bool = bool(member.get("is_married", false))
			var role_in_home: String = str(member.get("role_in_home", "CHILD"))

			if is_head:
				resident_updates.append("UPDATE households SET head_resident_id = %d WHERE household_id = %d;" % [r_id, hh_id])

			var gender_id: int = male_gender_id if is_male else female_gender_id
			var hh_religion: String = str(hh.get("religion", ""))
			var first_name: String = HOUSEHOLD_COMPOSER.pick_first_name(lexicon, is_male, hh_surnames_pool, hh_religion, rng)
			var member_surname: String = family_surname

			if role_in_home == "PEER":
				member_surname = str(surname_list[rng.randi() % surname_list.size()]).replace("'", "''")

			var days_old: int = int(round(float(age_years) * 365.25)) + rng.randi_range(0, 364)
			var dob_day: int = sim_start_day - days_old

			var edu_code: String = HOUSEHOLD_COMPOSER.resolve_citizen_education(demographics, rng, age_years, is_male, is_deprived_zone)
			var edu_id: int = DB_MANAGER.get_label_id("EDUCATION_LEVEL", edu_code)
			var edu_nudges: Dictionary = PERSONALITY_HYDRATOR.get_education_nudges(demographics, edu_code)

			var ocean_traits: Dictionary = {}
			if role_in_home == "HEAD":
				ocean_traits = PERSONALITY_HYDRATOR.roll_independent_adult_traits(ocean_rules, arch_nudges, edu_nudges, rng)
				head_traits = ocean_traits
			elif role_in_home == "SPOUSE":
				ocean_traits = PERSONALITY_HYDRATOR.roll_spouse_traits(head_traits, ocean_rules, arch_nudges, edu_nudges, rng)
				spouse_traits = ocean_traits
			elif role_in_home == "CHILD":
				ocean_traits = PERSONALITY_HYDRATOR.roll_child_traits(head_traits, spouse_traits, ocean_rules, arch_nudges, edu_nudges, rng)
			else:
				ocean_traits = PERSONALITY_HYDRATOR.roll_independent_adult_traits(ocean_rules, arch_nudges, edu_nudges, rng)

			PERSONALITY_HYDRATOR.populate_cognitive_and_clinical_profile(
				ocean_traits, ocean_rules, float(age_years), edu_code, deprivation_ratio, rng
			)

			var res_record: Dictionary = {
				"resident_id": r_id,
				"household_id": hh_id,
				"household_role": role_in_home,
				"is_head": is_head,
				"is_married": is_married,
				"is_male": is_male,
				"birth_surname": member_surname,
				"ethnicity_id": int(hh["ethnicity_id"]),
				"gender_code": gender_code,
				"age_years": age_years,
				"dob": dob_day,
				"education_code": edu_code,
				"home_pos": home_pos,
				"church_id": -1,
				"local_pub_id": -1,
				"employer_establishment_id": 0,
				"role_code": "",
				"ocean_traits": ocean_traits
			}
			residents_by_id[r_id] = res_record
			hh_member_records.append(res_record)

			resident_inserts.append("""
				INSERT INTO residents (
					resident_id, household_id, first_name, birth_surname, current_surname,
					dob, dod, death_reason_id, gender_id, education_level_id,
					ethnicity_id, religion_id, church_id, local_pub_id,
					openness, conscientiousness, extraversion, agreeableness, neuroticism,
					iq_score, mental_agility, machiavellianism, empathy_affective, power_entitlement,
					available_hours_week, is_active_agent, valid_from, valid_to, change_reason_id
				) VALUES (
					%d, %d, '%s', '%s', '%s', %d, NULL, NULL, %d, %d, %d, %d, NULL, NULL,
					%.3f, %.3f, %.3f, %.3f, %.3f,
					%.1f, %.3f, %.3f, %.3f, %.3f,
					NULL, 0, %d, NULL, %d
				);
			""" % [
				r_id, hh_id, first_name, member_surname, member_surname,
				dob_day, gender_id, edu_id, int(hh["ethnicity_id"]), int(hh["religion_id"]),
				float(ocean_traits["openness"]), float(ocean_traits["conscientiousness"]),
				float(ocean_traits["extraversion"]), float(ocean_traits["agreeableness"]),
				float(ocean_traits["neuroticism"]),
				float(ocean_traits["iq_score"]), float(ocean_traits["mental_agility"]),
				float(ocean_traits["machiavellianism"]), float(ocean_traits["empathy_affective"]),
				float(ocean_traits["power_entitlement"]),
				sim_start_day, reason_world_gen_id
			])

			_append_resident_tag_inserts(
				behavioral_tag_inserts, r_id, ocean_traits,
				behavioral_tag_label_ids, personality_flag_label_ids,
				sim_start_day, reason_world_gen_id
			)

		household_members_by_hh[hh_id] = hh_member_records

		if hh_member_records.size() > 1:
			FAMILY_WEAVER.weave_intra_household_edges(
				edge_inserts, hh_member_records, is_married_couple,
				home_estab_id, kinship_rules, reason_world_gen_id, kin_graph
			)

		if hh_idx % hh_flush_batch == 0:
			var gen_time: int = Time.get_ticks_msec() - chunk_start_ms
			var db_t0: int = Time.get_ticks_msec()
			var empty_a: Array[String] = []
			_flush_stage1_batches(
				resident_inserts, behavioral_tag_inserts, empty_a, empty_a, edge_inserts,
				empty_a, empty_a, resident_updates
			)
			var db_time: int = Time.get_ticks_msec() - db_t0
			if hh_idx % 1000 == 0:
				SystemLogger.log_info("  [Pass 3A Benchmark] HH %5d/%d | Pop %5d | Gen: %4dms | DB Batch: %4dms" % [
					hh_idx, total_hh, current_resident_id - 1, gen_time, db_time
				])
			if on_progress.is_valid():
				var pct: float = 50.0 + ((float(hh_idx) / float(max(1, total_hh))) * 12.0)
				on_progress.call(pct, 100.0, "Hydrating Households: ~%d pop (%d/%d homes)" % [current_resident_id - 1, hh_idx, total_hh])
				if not is_headless:
					var main_loop = Engine.get_main_loop()
					if main_loop is SceneTree:
						await (main_loop as SceneTree).process_frame
			chunk_start_ms = Time.get_ticks_msec()

	var empty_tail: Array[String] = []
	_flush_stage1_batches(
		resident_inserts, behavioral_tag_inserts, empty_tail, empty_tail, edge_inserts,
		empty_tail, empty_tail, resident_updates
	)

	return {
		"residents_by_id": residents_by_id,
		"household_members_by_hh": household_members_by_hh,
		"household_meta": household_meta,
		"kin_graph": kin_graph,
		"current_resident_id": current_resident_id,
		"next_household_id": total_hh + 1,
		"pass3_start_ms": pass3_start_ms,
		"behavioral_tag_label_ids": behavioral_tag_label_ids,
		"personality_flag_label_ids": personality_flag_label_ids,
		"hh_flush_batch": hh_flush_batch
	}

## Phase 2 (Post-Index Wave 2): Allocates job roles, students, tied accommodation (with family/unmarried rules), pubs/churches, extended kinship, and schedules
static func allocate_roles_and_housing(
	physical_state: Dictionary,
	hydration_ctx: Dictionary,
	demographics: Dictionary,
	lexicon: Dictionary,
	job_definitions: Dictionary,
	cultural: Dictionary,
	rng: RandomNumberGenerator,
	on_progress: Callable = Callable()
) -> void:
	var districts: Dictionary = physical_state.get("districts", {})
	var by_cat: Dictionary = physical_state["by_cat"]
	var district_residents_map: Dictionary = physical_state["district_residents_map"]
	var open_job_slots: Array[Dictionary] = physical_state["available_job_slots"]
	var available_tied_housing: Dictionary = physical_state.get("available_tied_housing", {})
	var proprietor_hints: Dictionary = physical_state.get("proprietor_hints", {})

	var ocean_rules: Dictionary = MANIFEST_MANAGER.load_module("ocean_personality")
	var civic_cfg: Dictionary = MANIFEST_MANAGER.load_module("civic_hierarchy")
	var building_classes_cfg: Dictionary = MANIFEST_MANAGER.load_module("building_classes")
	assert(civic_cfg.has("anchor_controls") and civic_cfg["anchor_controls"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] civic_hierarchy missing 'anchor_controls'")
	assert(civic_cfg.has("wealth_bracket_rules") and civic_cfg["wealth_bracket_rules"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] civic_hierarchy missing 'wealth_bracket_rules'")
	assert(civic_cfg.has("org_leadership_rules") and civic_cfg["org_leadership_rules"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] civic_hierarchy missing 'org_leadership_rules'")
	assert(demographics.has("legal_and_pension_thresholds") and demographics["legal_and_pension_thresholds"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] demographics missing 'legal_and_pension_thresholds'")
	assert(demographics.has("hydration_rules") and demographics["hydration_rules"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] demographics missing 'hydration_rules'")

	var anchor_controls: Dictionary = civic_cfg["anchor_controls"]
	var wealth_rules: Dictionary = civic_cfg["wealth_bracket_rules"]
	var org_lead_rules: Dictionary = civic_cfg["org_leadership_rules"]
	var legal_thresholds: Dictionary = demographics["legal_and_pension_thresholds"]
	var hydration_rules: Dictionary = demographics["hydration_rules"]
	assert(hydration_rules.has("discretionary_hours") and hydration_rules["discretionary_hours"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] hydration_rules missing 'discretionary_hours'")
	var hours_rules: Dictionary = hydration_rules["discretionary_hours"]
	var migrant_culture_arch: String = str(hydration_rules["migrant_culture_archetype"])
	var migrant_default_deprivation: float = float(hydration_rules["migrant_default_deprivation_ratio"])

	var majority_age: int = int(legal_thresholds["majority_head_of_household_age"])
	var pension_age_male: int = int(legal_thresholds["pension_age_male"])
	var pension_age_female: int = int(legal_thresholds["pension_age_female"])
	var mgmt_clearance_min: float = float(org_lead_rules["management_clearance_threshold"])
	var exec_clearance_min: float = float(org_lead_rules["executive_clearance_threshold"])
	var mgmt_auth_mask: int = int(org_lead_rules["management_authority_mask"])
	var exec_auth_mask: int = int(org_lead_rules["executive_authority_mask"])
	var hh_wealth_stats: Dictionary = {}
	var kinship_rules: Dictionary = FAMILY_WEAVER.get_kinship_rules(demographics)
	var edu_rank_map: Dictionary = HOUSEHOLD_COMPOSER.get_education_rank_map(demographics)
	var job_roles_cfg: Dictionary = job_definitions.get("roles", job_definitions)

	var cfg := ConfigFile.new()
	var err: int = cfg.load(MANIFEST_MANAGER.BUSINESS_RULES_PATH)
	assert(err == OK, "FATAL: [CitizenDemographicsHydrator] Could not load business_rules.cfg")
	var enable_commute: bool = bool(cfg.get_value("labor_market", "enable_commute_distances", false))

	var sim_start_day: int = CALENDAR_HELPER.get_simulation_start_day()
	var reason_world_gen_id: int = DB_MANAGER.get_label_id("CHANGE_REASON", "WORLD_GENERATION")
	var male_gender_id: int = DB_MANAGER.get_label_id("GENDER", "M")
	var female_gender_id: int = DB_MANAGER.get_label_id("GENDER", "F")
	var contract_std_id: int = DB_MANAGER.get_label_id("CONTRACT_TYPE", "STANDARD")
	var rel_civic_peer_id: int = DB_MANAGER.get_label_id("RELATIONSHIP_TYPE", "CIVIC_PEER")
	var default_daytime_id: int = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", "DAYTIME")

	var residents_by_id: Dictionary = hydration_ctx["residents_by_id"]
	var household_members_by_hh: Dictionary = hydration_ctx["household_members_by_hh"]
	var household_meta: Dictionary = hydration_ctx["household_meta"]
	var kin_graph: Dictionary = hydration_ctx["kin_graph"]
	var current_resident_id: int = int(hydration_ctx["current_resident_id"])
	var next_household_id: int = int(hydration_ctx["next_household_id"])
	var pass3_start_ms: int = int(hydration_ctx["pass3_start_ms"])
	var behavioral_tag_label_ids: Dictionary = hydration_ctx["behavioral_tag_label_ids"]
	var personality_flag_label_ids: Dictionary = hydration_ctx["personality_flag_label_ids"]
	var hh_flush_batch: int = int(hydration_ctx.get("hh_flush_batch", 250))

	# Build spatial position, capacity, and category ID indexes
	var by_cat_and_district: Dictionary = {}
	var cat_estab_ids: Dictionary = {}
	var estab_positions: Dictionary = {}
	var estab_capacities: Dictionary = {}
	var enrolled_counts: Dictionary = {}

	for cat in by_cat.keys():
		by_cat_and_district[cat] = {}
		cat_estab_ids[cat] = []
		for item in by_cat[cat]:
			var est_id: int = int(item["id"])
			var d_id: String = str(item.get("district_id", ""))
			if not by_cat_and_district[cat].has(d_id):
				by_cat_and_district[cat][d_id] = []
			by_cat_and_district[cat][d_id].append(item)
			cat_estab_ids[cat].append(est_id)
			var d_pos: Vector2 = Vector2.ZERO
			if districts.has(d_id):
				d_pos = SPATIAL_RESOLVER._resolve_vector2(districts[d_id].get("spatial_anchor", Vector2.ZERO))
			estab_positions[est_id] = d_pos
			estab_capacities[est_id] = int(item.get("capacity", 250))

	var anchor_cats_by_type: Dictionary = _collect_anchor_categories(building_classes_cfg, anchor_controls)
	var church_cats: Array = anchor_cats_by_type.get("CHURCH", [])
	var pub_cats: Array = anchor_cats_by_type.get("PUB", [])
	var school_cats: Array = anchor_cats_by_type.get("SCHOOL", [])
	var dole_cats: Array = anchor_cats_by_type.get("DOLE", [])
	assert(anchor_controls.has("default_spatial_radius_m"),
		"FATAL: [CitizenDemographicsHydrator] anchor_controls missing 'default_spatial_radius_m'")
	var anchor_radius_m: float = float(anchor_controls["default_spatial_radius_m"])

	var church_estabs: Array = []
	for ch_cat in church_cats:
		if cat_estab_ids.has(ch_cat):
			for cid in cat_estab_ids[ch_cat]:
				if not church_estabs.has(cid):
					church_estabs.append(cid)

	var pub_estabs: Array = []
	for pb_cat in pub_cats:
		if cat_estab_ids.has(pb_cat):
			for pid in cat_estab_ids[pb_cat]:
				if not pub_estabs.has(pid):
					pub_estabs.append(pid)

	open_job_slots.shuffle()
	for slot in open_job_slots:
		if not slot.has("establishment_id") and slot.has("estab_id"):
			slot["establishment_id"] = int(slot["estab_id"])
		if not slot.has("role_code") and slot.has("role_title"):
			slot["role_code"] = str(slot["role_title"])
		if not slot.has("min_education_code"):
			var r_code: String = str(slot.get("role_code", ""))
			assert(job_roles_cfg.has(r_code) and job_roles_cfg[r_code] is Dictionary,
				"FATAL: [CitizenDemographicsHydrator] Unknown role '%s' in job_definitions" % r_code)
			var r_def: Dictionary = job_roles_cfg[r_code]
			assert(r_def.has("education_required"),
				"FATAL: [CitizenDemographicsHydrator] Role '%s' missing 'education_required'" % r_code)
			slot["min_education_code"] = str(slot.get("edu_req", r_def["education_required"]))

	var job_slot_index: SpatialRadiusIndex = ANCHOR_ALLOCATOR.build_job_slot_spatial_index(open_job_slots, estab_positions, anchor_radius_m)
	var church_spatial_index: SpatialRadiusIndex = ANCHOR_ALLOCATOR.build_establishment_spatial_index(church_estabs, estab_positions, anchor_radius_m)
	var pub_spatial_index: SpatialRadiusIndex = ANCHOR_ALLOCATOR.build_establishment_spatial_index(pub_estabs, estab_positions, anchor_radius_m)
	var school_spatial_indexes: Dictionary = {}
	for s_cat in school_cats:
		var s_ids: Array = cat_estab_ids.get(s_cat, [])
		if not s_ids.is_empty():
			school_spatial_indexes[s_cat] = ANCHOR_ALLOCATOR.build_establishment_spatial_index(s_ids, estab_positions, anchor_radius_m)

	var contract_inserts: Array[String] = []
	var org_member_inserts: Array[String] = []
	var slot_updates: Array[String] = []
	var resident_updates: Array[String] = []
	var tied_household_inserts: Array[String] = []
	var workplace_cohort_pubs: Dictionary = {}
	var tied_occupants: Array[Dictionary] = []
	var local_tied_relocated_count := 0
	var external_tied_influx_count := 0

	var is_headless: bool = (DisplayServer.get_name() == "headless")
	var total_hh: int = household_meta.size()
	var hh_idx: int = 0
	var stage3b_start_ms: int = Time.get_ticks_msec()
	var chunk_start_ms: int = stage3b_start_ms

	SystemLogger.log_info("  [Pass 3B] Allocating roles, students, tied accommodation, and social anchors for %d households..." % total_hh)

	for hh_id in household_meta.keys():
		hh_idx += 1
		var h_meta: Dictionary = household_meta[hh_id]
		var hh_members: Array = household_members_by_hh.get(hh_id, [])
		var home_estab_id: int = int(h_meta["establishment_id"])
		var hh_dist_id: String = str(h_meta["district_id"])
		var home_pos: Vector2 = h_meta["home_pos"]
		var unemp_rate: float = float(h_meta["unemp_rate"])
		var youngest_child_age: int = int(h_meta["youngest_child_age"])
		var hh_religion: String = str(h_meta["religion"])

		var head_church_id: int = -1
		var spouse_church_id: int = -1
		var hh_sibling_school_by_cat: Dictionary = {}

		for res_record in hh_members:
			var r_id: int = int(res_record["resident_id"])
			var role_in_home: String = str(res_record["household_role"])
			var is_head: bool = bool(res_record["is_head"])
			var is_married: bool = bool(res_record["is_married"])
			var is_male: bool = bool(res_record["is_male"])
			var age_years: int = int(res_record["age_years"])
			var edu_code: String = str(res_record["education_code"])
			var ocean_traits: Dictionary = res_record["ocean_traits"]

			# 1. Church / Parish Anchor
			var church_id: int = ANCHOR_ALLOCATOR.resolve_individual_church_id(
				role_in_home, hh_religion, home_pos, head_church_id, spouse_church_id,
				church_estabs, estab_positions, ocean_rules, rng, church_spatial_index
			)
			if role_in_home == "HEAD":
				head_church_id = church_id
			elif role_in_home == "SPOUSE":
				spouse_church_id = church_id
			res_record["church_id"] = church_id

			# 2. Role / Student Allocation
			var demo_profile: Dictionary = HOUSEHOLD_COMPOSER.resolve_citizen_demographics(
				demographics, rng, age_years, is_male, unemp_rate, edu_code,
				is_married, youngest_child_age
			)
			var occ_title: String = demo_profile["occupation"]
			var anchor_cat: String = demo_profile["anchor_category"]
			var contract_class: String = demo_profile["contract_class"]
			var weekly_hours: float = float(demo_profile["weekly_hours"])
			var compensation_rate: float = float(demo_profile["compensation_rate"])
			var assigned_est_id: int = 0
			var active_contract_class_id: int = -1
			var active_role_title_id: int = -1
			var active_sched_id: int = default_daytime_id

			var candidate_ctx: Dictionary = {
				"resident_id": r_id,
				"age_years": age_years,
				"education_code": edu_code,
				"home_pos": home_pos,
				"ocean_traits": ocean_traits
			}

			if anchor_cat == "RESIDENTIAL_UNIT":
				assigned_est_id = home_estab_id
			elif contract_class == "FORMAL_LEGAL":
				var matched_idx: int = ANCHOR_ALLOCATOR.match_best_job_slot_for_resident(
					candidate_ctx, open_job_slots, edu_rank_map, job_roles_cfg,
					ocean_rules, estab_positions, enable_commute, rng, job_slot_index
				)

				if matched_idx >= 0:
					var slot: Dictionary = open_job_slots[matched_idx]
					slot["_claimed"] = true
					slot["_index"] = -1
					var back_slot: Dictionary = open_job_slots.back()
					open_job_slots[matched_idx] = back_slot
					back_slot["_index"] = matched_idx
					open_job_slots.pop_back()

					assigned_est_id = int(slot["estab_id"])
					occ_title = str(slot["role_title"])
					weekly_hours = float(slot["hours"])
					compensation_rate = float(slot["rate"])
					active_contract_class_id = int(slot["contract_class_id"])
					active_role_title_id = int(slot["role_title_id"])
					active_sched_id = int(slot.get("schedule_window_id", default_daytime_id))

					if slot.has("slot_id"):
						slot_updates.append("UPDATE workplace_job_slots SET is_filled = 1, active_resident_id = %d WHERE slot_id = %d;" % [
							r_id, int(slot["slot_id"])
						])

					var slot_tier: String = str(slot.get("social_tier", "STAFF"))
					var slot_clearance: float = float(slot.get("intel_clearance", 0.3))
					if slot_tier == "MANAGEMENT" or slot_clearance >= mgmt_clearance_min:
						var auth_mask: int = exec_auth_mask if slot_clearance >= exec_clearance_min else mgmt_auth_mask
						org_member_inserts.append("""
							INSERT OR IGNORE INTO organization_members (
								org_id, resident_id, role_code, authority_mask, valid_from, valid_to, change_reason_id
							)
							SELECT owner_org_id, %d, '%s', %d, %d, NULL, %d
							FROM establishments
							WHERE establishment_id = %d AND owner_org_id IS NOT NULL AND owner_org_id != '';
						""" % [r_id, occ_title, auth_mask, sim_start_day, reason_world_gen_id, assigned_est_id])

					if proprietor_hints.has(assigned_est_id) and is_head:
						var hint: Dictionary = proprietor_hints[assigned_est_id]
						proprietor_hints.erase(assigned_est_id)
						var prop_surname: String = str(hint["surname"]).replace("'", "''")
						var prop_eth_id: int = DB_MANAGER.get_label_id("ETHNICITY", str(hint["ethnicity"]))
						var prop_rel_id: int = DB_MANAGER.get_label_id("RELIGION", str(hint["religion"]))
						var prop_first: String = HOUSEHOLD_COMPOSER.pick_first_name(lexicon, is_male, str(hint["surnames_pool"]), str(hint["religion"]), rng)
						res_record["birth_surname"] = prop_surname
						resident_updates.append("UPDATE residents SET birth_surname = '%s', current_surname = '%s', ethnicity_id = %d, religion_id = %d WHERE household_id = %d;" % [
							prop_surname, prop_surname, prop_eth_id, prop_rel_id, hh_id
						])
						resident_updates.append("UPDATE residents SET first_name = '%s' WHERE resident_id = %d;" % [
							prop_first, r_id
						])

					# Tied Accommodation Relocation (Archetype-driven require_unmarried & relocates_family)
					var tied_type: String = str(slot.get("tied_accomodation", ""))
					if not tied_type.is_empty() and available_tied_housing.has(tied_type):
						var unit_list: Array = available_tied_housing[tied_type]
						if not unit_list.is_empty():
							var peek_unit: Dictionary = unit_list.back()
							var req_unmarried: bool = bool(peek_unit.get("require_unmarried", false))
							var reloc_family: bool = bool(peek_unit.get("relocates_family", false))

							if reloc_family and not bool(h_meta["relocated_to_tied"]):
								var tied_unit: Dictionary = unit_list.pop_back()
								var tied_est_id: int = int(tied_unit["establishment_id"])
								var tied_res_type_id: int = int(tied_unit["residence_type_id"])
								h_meta["relocated_to_tied"] = true
								resident_updates.append("UPDATE households SET establishment_id = %d, residence_type_id = %d WHERE household_id = %d;" % [
									tied_est_id, tied_res_type_id, hh_id
								])
								resident_updates.append("UPDATE establishments SET is_vacant = 0 WHERE establishment_id = %d;" % tied_est_id)
								resident_updates.append("UPDATE establishments SET is_vacant = 1 WHERE establishment_id = %d;" % home_estab_id)
								tied_occupants.append({
									"resident_id": r_id,
									"establishment_id": tied_est_id,
									"workplace_id": assigned_est_id,
									"residence_type_id": tied_res_type_id,
									"age": age_years
								})
								local_tied_relocated_count += 1
							elif (not req_unmarried or not is_married) and not is_head:
								var tied_unit: Dictionary = unit_list.pop_back()
								var tied_h_id: int = next_household_id
								next_household_id += 1
								var tied_est_id: int = int(tied_unit["establishment_id"])
								var tied_res_type_id: int = int(tied_unit["residence_type_id"])
								var tied_wealth_id: int = int(tied_unit["wealth_bracket_id"])

								tied_household_inserts.append("""
									INSERT INTO households (
										household_id, establishment_id, head_resident_id, residence_type_id,
										wealth_bracket_id, ethnicity_id, religion_id,
										valid_from, valid_to, change_reason_id
									) VALUES (%d, %d, %d, %d, %d, %d, %d, %d, NULL, %d);
								""" % [
									tied_h_id, tied_est_id, r_id, tied_res_type_id,
									tied_wealth_id, int(h_meta["ethnicity_id"]), int(h_meta["religion_id"]), sim_start_day, reason_world_gen_id
								])
								res_record["household_id"] = tied_h_id
								resident_updates.append("UPDATE residents SET household_id = %d WHERE resident_id = %d;" % [tied_h_id, r_id])
								resident_updates.append("UPDATE establishments SET is_vacant = 0 WHERE establishment_id = %d;" % tied_est_id)
								tied_occupants.append({
									"resident_id": r_id,
									"establishment_id": tied_est_id,
									"workplace_id": assigned_est_id,
									"residence_type_id": tied_res_type_id,
									"age": age_years
								})
								local_tied_relocated_count += 1
				else:
					assigned_est_id = _transition_to_dole(by_cat, dole_cats, anchor_controls, home_estab_id, rng)
					occ_title = "UNEMPLOYED"
					contract_class = "INFORMAL_GREY"
					weekly_hours = 0.0
					compensation_rate = 0.0
			elif contract_class == "ENCLAVE_STUDENT" or anchor_cat in school_cats:
				var school_candidates: Array = cat_estab_ids.get(anchor_cat, [])
				var pref_sib_school: int = int(hh_sibling_school_by_cat.get(anchor_cat, -1))
				assigned_est_id = ANCHOR_ALLOCATOR.allocate_school_or_enclave_anchor(
					home_pos, school_candidates, estab_positions, estab_capacities,
					enrolled_counts, pref_sib_school, rng, school_spatial_indexes.get(anchor_cat, null)
				)
				if assigned_est_id > 0 and role_in_home == "CHILD":
					hh_sibling_school_by_cat[anchor_cat] = assigned_est_id
				if assigned_est_id <= 0:
					assigned_est_id = pick_anchor(demographics, dole_cats, anchor_controls, by_cat, by_cat_and_district, anchor_cat, hh_dist_id, rng)
				if job_roles_cfg.has(occ_title):
					var comp: Dictionary = PremisesWorkplaceBuilder.resolve_standardized_compensation(job_roles_cfg[occ_title], job_definitions, 0.0)
					weekly_hours = float(comp["weekly_hours"])
					compensation_rate = float(comp["hourly_rate"])
					active_sched_id = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", str(comp["schedule_window"]))
			else:
				assigned_est_id = pick_anchor(demographics, dole_cats, anchor_controls, by_cat, by_cat_and_district, anchor_cat, hh_dist_id, rng)
				if job_roles_cfg.has(occ_title):
					var comp: Dictionary = PremisesWorkplaceBuilder.resolve_standardized_compensation(job_roles_cfg[occ_title], job_definitions, 0.0)
					weekly_hours = float(comp["weekly_hours"])
					compensation_rate = float(comp["hourly_rate"])
					active_sched_id = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", str(comp["schedule_window"]))

			if assigned_est_id <= 0:
				assigned_est_id = _transition_to_dole(by_cat, dole_cats, anchor_controls, home_estab_id, rng)

			res_record["employer_establishment_id"] = assigned_est_id
			res_record["role_code"] = occ_title

			var active_hh_id: int = int(res_record["household_id"])
			if not hh_wealth_stats.has(active_hh_id):
				hh_wealth_stats[active_hh_id] = {"weekly_earnings": 0.0, "adults": 0, "dependents": 0}
			var h_stat: Dictionary = hh_wealth_stats[active_hh_id]
			h_stat["weekly_earnings"] = float(h_stat["weekly_earnings"]) + (weekly_hours * compensation_rate)
			if age_years < majority_age:
				h_stat["dependents"] = int(h_stat["dependents"]) + 1
			else:
				h_stat["adults"] = int(h_stat["adults"]) + 1

			var res_pension_age: int = pension_age_male if is_male else pension_age_female
			var avail_week: String = _compute_available_hours_week(weekly_hours, contract_class, age_years, res_pension_age, ocean_traits, hours_rules)
			resident_updates.append("UPDATE residents SET available_hours_week = '%s' WHERE resident_id = %d;" % [avail_week, r_id])

			# 3. Social-Cohort Pub Anchor
			var local_pub_id: int = ANCHOR_ALLOCATOR.resolve_individual_pub_id(
				res_record, pub_estabs, estab_positions, estab_capacities,
				workplace_cohort_pubs, kin_graph, residents_by_id,
				job_roles_cfg, ocean_rules, rng, pub_spatial_index
			)
			res_record["local_pub_id"] = local_pub_id

			if church_id > 0 or local_pub_id > 0:
				var c_sql: String = "NULL" if church_id <= 0 else str(church_id)
				var p_sql: String = "NULL" if local_pub_id <= 0 else str(local_pub_id)
				resident_updates.append("UPDATE residents SET church_id = %s, local_pub_id = %s WHERE resident_id = %d;" % [c_sql, p_sql, r_id])

			var class_id: int = active_contract_class_id if active_contract_class_id > 0 else DB_MANAGER.get_label_id("CONTRACT_CLASS", contract_class)
			var role_id: int = active_role_title_id if active_role_title_id > 0 else DB_MANAGER.get_label_id("ROLE_TITLE", occ_title)

			contract_inserts.append("""
				INSERT INTO livelihood_contracts (
					resident_id, employer_org_id, employer_establishment_id, contract_class_id, role_title_id,
					contract_type_id, schedule_window_id, weekly_hours, compensation_rate, 
					valid_from, valid_to, change_reason_id
				) VALUES (
					%d, (SELECT owner_org_id FROM establishments WHERE establishment_id = %d), %d, %d, %d, %d, %d, %.1f, %.2f, %d, NULL, %d
				);
			""" % [
				r_id, assigned_est_id, assigned_est_id, class_id, role_id, contract_std_id, active_sched_id,
				weekly_hours, compensation_rate, sim_start_day, reason_world_gen_id
			])

		if hh_idx % hh_flush_batch == 0:
			var gen_time: int = Time.get_ticks_msec() - chunk_start_ms
			var db_t0: int = Time.get_ticks_msec()
			var empty_a: Array[String] = []
			_flush_stage1_batches(
				empty_a, empty_a, contract_inserts, org_member_inserts, empty_a,
				slot_updates, tied_household_inserts, resident_updates
			)
			var db_time: int = Time.get_ticks_msec() - db_t0
			if hh_idx % 2000 == 0:
				SystemLogger.log_info("  [Pass 3B Benchmark] HH %5d/%d | Gen: %4dms | DB Batch: %4dms" % [
					hh_idx, total_hh, gen_time, db_time
				])
			if on_progress.is_valid():
				var pct: float = 62.0 + ((float(hh_idx) / float(max(1, total_hh))) * 13.0)
				on_progress.call(pct, 100.0, "Allocating Roles & Housing: %d/%d homes" % [hh_idx, total_hh])
				if not is_headless:
					var main_loop = Engine.get_main_loop()
					if main_loop is SceneTree:
						await (main_loop as SceneTree).process_frame
			chunk_start_ms = Time.get_ticks_msec()

	var empty_end: Array[String] = []
	_flush_stage1_batches(
		empty_end, empty_end, contract_inserts, org_member_inserts, empty_end,
		slot_updates, tied_household_inserts, resident_updates
	)
	household_members_by_hh.clear()
	household_meta.clear()
	SystemLogger.log_info("  ✓ [Pass 3B.1] Role, student & venue allocation finished in %dms." % (Time.get_ticks_msec() - stage3b_start_ms))

	# --------------------------------------------------------------------------
	# STAGE 2: External Migrant Influx (Single Newcomers for Remaining Tied Slots)
	# --------------------------------------------------------------------------
	if on_progress.is_valid():
		on_progress.call(75.5, 100.0, "Assigning Work-Tied Housing & Migrant Influx...")
		if not is_headless:
			var main_loop = Engine.get_main_loop()
			if main_loop is SceneTree:
				await (main_loop as SceneTree).process_frame

	var influx_resident_inserts: Array[String] = []
	var influx_tag_inserts: Array[String] = []
	var influx_contract_inserts: Array[String] = []
	var influx_org_member_inserts: Array[String] = []
	var influx_hh_inserts: Array[String] = []
	var influx_slot_updates: Array[String] = []
	var remaining_unfilled_slots: Array[Dictionary] = []

	for slot in open_job_slots:
		var tied_type: String = str(slot.get("tied_accomodation", ""))
		if not tied_type.is_empty() and available_tied_housing.has(tied_type) and not available_tied_housing[tied_type].is_empty():
			var tied_unit: Dictionary = available_tied_housing[tied_type].pop_back()
			var r_id: int = current_resident_id
			current_resident_id += 1

			var role_key: String = str(slot["role_title"])
			var master_def: Dictionary = job_roles_cfg.get(role_key, {})
			var age_min: int = int(master_def.get("age_min", 20))
			var age_max: int = int(master_def.get("age_max", 30))
			var migrant_age: int = rng.randi_range(age_min, age_max)
			var is_male: bool = (rng.randf() > 0.5)
			var gender_code: String = "MALE" if is_male else "FEMALE"

			var gender_id: int = male_gender_id if is_male else female_gender_id
			var cult: Dictionary = PremisesWorkplaceBuilder.roll_household_culture(cultural, rng, migrant_culture_arch)
			var cult_pool_key: String = str(cult["surnames_pool"])
			assert(lexicon.has(cult_pool_key) and lexicon[cult_pool_key] is Array and not lexicon[cult_pool_key].is_empty(),
				"FATAL: [CitizenDemographicsHydrator] Lexicon missing surname pool '%s'!" % cult_pool_key)
			var first_name: String = HOUSEHOLD_COMPOSER.pick_first_name(lexicon, is_male, cult_pool_key, str(cult["religion"]), rng)
			var eth_id: int = DB_MANAGER.get_label_id("ETHNICITY", cult["ethnicity"])
			var rel_id: int = DB_MANAGER.get_label_id("RELIGION", cult["religion"])
			var surname_pool: Array = lexicon[cult_pool_key]
			var migrant_surname: String = str(surname_pool[rng.randi() % surname_pool.size()]).replace("'", "''")

			var days_old: int = int(round(float(migrant_age) * 365.25)) + rng.randi_range(0, 364)
			var dob_day: int = sim_start_day - days_old

			assert(slot.has("min_education_code"),
				"FATAL: [CitizenDemographicsHydrator] Tied job slot missing 'min_education_code'!")
			var edu_req: String = str(slot["min_education_code"])
			var edu_id: int = DB_MANAGER.get_label_id("EDUCATION_LEVEL", edu_req)
			var edu_nudges: Dictionary = PERSONALITY_HYDRATOR.get_education_nudges(demographics, edu_req)
			var ocean_traits: Dictionary = PERSONALITY_HYDRATOR.roll_independent_adult_traits(ocean_rules, {}, edu_nudges, rng)
			PERSONALITY_HYDRATOR.populate_cognitive_and_clinical_profile(
				ocean_traits, ocean_rules, float(migrant_age), edu_req, migrant_default_deprivation, rng
			)

			var tied_h_id: int = next_household_id
			next_household_id += 1
			var tied_est_id: int = int(tied_unit["establishment_id"])
			var tied_res_type_id: int = int(tied_unit["residence_type_id"])
			var tied_wealth_id: int = int(tied_unit["wealth_bracket_id"])
			var influx_est_id: int = int(slot["estab_id"])
			var home_pos: Vector2 = estab_positions.get(tied_est_id, estab_positions.get(influx_est_id, Vector2.ZERO))

			var church_id: int = ANCHOR_ALLOCATOR.resolve_individual_church_id(
				"HEAD", str(cult["religion"]), home_pos, -1, -1,
				church_estabs, estab_positions, ocean_rules, rng, church_spatial_index
			)

			var res_record: Dictionary = {
				"resident_id": r_id,
				"household_id": tied_h_id,
				"household_role": "HEAD",
				"birth_surname": migrant_surname,
				"ethnicity_id": eth_id,
				"gender_code": gender_code,
				"age_years": migrant_age,
				"dob": dob_day,
				"home_pos": home_pos,
				"church_id": church_id,
				"local_pub_id": -1,
				"employer_establishment_id": influx_est_id,
				"role_code": role_key,
				"ocean_traits": ocean_traits
			}

			var local_pub_id: int = ANCHOR_ALLOCATOR.resolve_individual_pub_id(
				res_record, pub_estabs, estab_positions, estab_capacities,
				workplace_cohort_pubs, kin_graph, residents_by_id,
				job_roles_cfg, ocean_rules, rng, pub_spatial_index
			)
			res_record["local_pub_id"] = local_pub_id
			residents_by_id[r_id] = res_record

			var church_sql_str: String = "NULL" if church_id <= 0 else str(church_id)
			var pub_sql_str: String = "NULL" if local_pub_id <= 0 else str(local_pub_id)
			var slot_hours: float = float(slot["hours"])
			var migrant_pension_age: int = pension_age_male if is_male else pension_age_female
			var avail_week: String = _compute_available_hours_week(slot_hours, "FORMAL_LEGAL", migrant_age, migrant_pension_age, ocean_traits, hours_rules)

			influx_hh_inserts.append("""
				INSERT INTO households (
					household_id, establishment_id, head_resident_id, residence_type_id,
					wealth_bracket_id, ethnicity_id, religion_id,
					valid_from, valid_to, change_reason_id
				) VALUES (%d, %d, %d, %d, %d, %d, %d, %d, NULL, %d);
			""" % [
				tied_h_id, tied_est_id, r_id, tied_res_type_id,
				tied_wealth_id, eth_id, rel_id, sim_start_day, reason_world_gen_id
			])

			influx_resident_inserts.append("""
				INSERT INTO residents (
					resident_id, household_id, first_name, birth_surname, current_surname,
					dob, dod, death_reason_id, gender_id, education_level_id,
					ethnicity_id, religion_id, church_id, local_pub_id,
					openness, conscientiousness, extraversion, agreeableness, neuroticism,
					iq_score, mental_agility, machiavellianism, empathy_affective, power_entitlement,
					available_hours_week, is_active_agent, valid_from, valid_to, change_reason_id
				) VALUES (
					%d, %d, '%s', '%s', '%s', %d, NULL, NULL, %d, %d, %d, %d, %s, %s,
					%.3f, %.3f, %.3f, %.3f, %.3f,
					%.1f, %.3f, %.3f, %.3f, %.3f,
					'%s', 0, %d, NULL, %d
				);
			""" % [
				r_id, tied_h_id, first_name, migrant_surname, migrant_surname,
				dob_day, gender_id, edu_id, eth_id, rel_id,
				church_sql_str, pub_sql_str,
				float(ocean_traits["openness"]), float(ocean_traits["conscientiousness"]),
				float(ocean_traits["extraversion"]), float(ocean_traits["agreeableness"]),
				float(ocean_traits["neuroticism"]),
				float(ocean_traits["iq_score"]), float(ocean_traits["mental_agility"]),
				float(ocean_traits["machiavellianism"]), float(ocean_traits["empathy_affective"]),
				float(ocean_traits["power_entitlement"]),
				avail_week, sim_start_day, reason_world_gen_id
			])

			_append_resident_tag_inserts(
				influx_tag_inserts, r_id, ocean_traits,
				behavioral_tag_label_ids, personality_flag_label_ids,
				sim_start_day, reason_world_gen_id
			)

			var class_id: int = int(slot["contract_class_id"])
			var role_id: int = int(slot["role_title_id"])
			var slot_sched_id: int = int(slot.get("schedule_window_id", default_daytime_id))

			influx_contract_inserts.append("""
				INSERT INTO livelihood_contracts (
					resident_id, employer_org_id, employer_establishment_id, contract_class_id, role_title_id,
					contract_type_id, schedule_window_id, weekly_hours, compensation_rate, 
					valid_from, valid_to, change_reason_id
				) VALUES (
					%d, (SELECT owner_org_id FROM establishments WHERE establishment_id = %d), %d, %d, %d, %d, %d, %.1f, %.2f, %d, NULL, %d
				);
			""" % [
				r_id, influx_est_id, influx_est_id, class_id, role_id, contract_std_id, slot_sched_id,
				slot_hours, float(slot["rate"]), sim_start_day, reason_world_gen_id
			])

			var slot_tier: String = str(slot.get("social_tier", "STAFF"))
			var slot_clearance: float = float(slot.get("intel_clearance", 0.3))
			if slot_tier == "MANAGEMENT" or slot_clearance >= mgmt_clearance_min:
				var auth_mask: int = exec_auth_mask if slot_clearance >= exec_clearance_min else mgmt_auth_mask
				influx_org_member_inserts.append("""
					INSERT OR IGNORE INTO organization_members (
						org_id, resident_id, role_code, authority_mask, valid_from, valid_to, change_reason_id
					)
					SELECT owner_org_id, %d, '%s', %d, %d, NULL, %d
					FROM establishments
					WHERE establishment_id = %d AND owner_org_id IS NOT NULL AND owner_org_id != '';
				""" % [r_id, role_key, auth_mask, sim_start_day, reason_world_gen_id, influx_est_id])

			if slot.has("slot_id"):
				influx_slot_updates.append("UPDATE workplace_job_slots SET is_filled = 1, active_resident_id = %d WHERE slot_id = %d;" % [
					r_id, int(slot["slot_id"])
				])
			influx_slot_updates.append("UPDATE establishments SET is_vacant = 0 WHERE establishment_id = %d;" % tied_est_id)
			hh_wealth_stats[tied_h_id] = {
				"weekly_earnings": slot_hours * float(slot["rate"]),
				"adults": 0 if migrant_age < majority_age else 1,
				"dependents": 1 if migrant_age < majority_age else 0
			}

			tied_occupants.append({
				"resident_id": r_id,
				"establishment_id": tied_est_id,
				"workplace_id": influx_est_id,
				"residence_type_id": tied_res_type_id,
				"age": migrant_age
			})
			external_tied_influx_count += 1
		else:
			remaining_unfilled_slots.append(slot)

	open_job_slots.clear()
	open_job_slots.append_array(remaining_unfilled_slots)

	# Stage 2B: Guarantee zero vacancies in auto-fillable tied housing per building_classes
	assert(building_classes_cfg.has("tied_accommodations") and building_classes_cfg["tied_accommodations"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] building_classes missing 'tied_accommodations'")
	var tied_accomms_cfg: Dictionary = building_classes_cfg["tied_accommodations"]
	for tied_type in available_tied_housing.keys():
		var tied_key: String = str(tied_type)
		assert(tied_accomms_cfg.has(tied_key) and tied_accomms_cfg[tied_key] is Dictionary,
			"FATAL: [CitizenDemographicsHydrator] Unknown tied accommodation '%s' in building_classes" % tied_key)
		var tied_spec: Dictionary = tied_accomms_cfg[tied_key]
		assert(tied_spec.has("auto_fill_vacant"),
			"FATAL: [CitizenDemographicsHydrator] tied_accommodations['%s'] missing 'auto_fill_vacant'" % tied_key)
		if not bool(tied_spec["auto_fill_vacant"]):
			continue
		var unit_queue: Array = available_tied_housing[tied_type]
		assert(tied_spec.has("role_title") and tied_spec.has("contract_class") and tied_spec.has("education_required"),
			"FATAL: [CitizenDemographicsHydrator] tied_accommodations['%s'] missing role_title/contract_class/education_required" % tied_key)
		var role_key: String = str(tied_spec["role_title"])
		var c_class_code: String = str(tied_spec["contract_class"])
		assert(job_roles_cfg.has(role_key) and job_roles_cfg[role_key] is Dictionary,
			"FATAL: [CitizenDemographicsHydrator] Tied role '%s' not found in job_definitions" % role_key)
		var master_def: Dictionary = job_roles_cfg[role_key]
		var comp: Dictionary = PremisesWorkplaceBuilder.resolve_standardized_compensation(master_def, job_definitions, 0.0)
		var class_id: int = DB_MANAGER.get_label_id("CONTRACT_CLASS", c_class_code)
		var role_id: int = DB_MANAGER.get_label_id("ROLE_TITLE", role_key)
		var slot_sched_id: int = DB_MANAGER.get_label_id("SCHEDULE_WINDOW", str(comp["schedule_window"]))
		assert(master_def.has("age_min") and master_def.has("age_max"),
			"FATAL: [CitizenDemographicsHydrator] Tied role '%s' missing age_min/age_max" % role_key)
		var age_min: int = int(master_def["age_min"])
		var age_max: int = int(master_def["age_max"])
		var edu_req: String = str(tied_spec["education_required"])
		var edu_id: int = DB_MANAGER.get_label_id("EDUCATION_LEVEL", edu_req)
		var edu_nudges: Dictionary = PERSONALITY_HYDRATOR.get_education_nudges(demographics, edu_req)

		while not unit_queue.is_empty():
			var tied_unit: Dictionary = unit_queue.pop_back()
			var r_id: int = current_resident_id
			current_resident_id += 1

			var migrant_age: int = rng.randi_range(age_min, age_max)
			var is_male: bool = (rng.randf() > 0.5)
			var gender_code: String = "MALE" if is_male else "FEMALE"
			var gender_id: int = male_gender_id if is_male else female_gender_id
			var cult: Dictionary = PremisesWorkplaceBuilder.roll_household_culture(cultural, rng, migrant_culture_arch)
			var cult_pool_key: String = str(cult["surnames_pool"])
			assert(lexicon.has(cult_pool_key) and lexicon[cult_pool_key] is Array and not lexicon[cult_pool_key].is_empty(),
				"FATAL: [CitizenDemographicsHydrator] Lexicon missing surname pool '%s'!" % cult_pool_key)
			var first_name: String = HOUSEHOLD_COMPOSER.pick_first_name(lexicon, is_male, cult_pool_key, str(cult["religion"]), rng)
			var eth_id: int = DB_MANAGER.get_label_id("ETHNICITY", cult["ethnicity"])
			var rel_id: int = DB_MANAGER.get_label_id("RELIGION", cult["religion"])
			var surname_pool: Array = lexicon[cult_pool_key]
			var migrant_surname: String = str(surname_pool[rng.randi() % surname_pool.size()]).replace("'", "''")

			var days_old: int = int(round(float(migrant_age) * 365.25)) + rng.randi_range(0, 364)
			var dob_day: int = sim_start_day - days_old
			var ocean_traits: Dictionary = PERSONALITY_HYDRATOR.roll_independent_adult_traits(ocean_rules, {}, edu_nudges, rng)
			PERSONALITY_HYDRATOR.populate_cognitive_and_clinical_profile(
				ocean_traits, ocean_rules, float(migrant_age), edu_req, migrant_default_deprivation, rng
			)

			var tied_h_id: int = next_household_id
			next_household_id += 1
			var tied_est_id: int = int(tied_unit["establishment_id"])
			var tied_res_type_id: int = int(tied_unit["residence_type_id"])
			var tied_wealth_id: int = int(tied_unit["wealth_bracket_id"])
			var influx_est_id: int = int(tied_unit.get("parent_workplace_id", tied_unit.get("parent_establishment_id", tied_est_id)))
			var home_pos: Vector2 = estab_positions.get(tied_est_id, estab_positions.get(influx_est_id, Vector2.ZERO))

			var church_id: int = ANCHOR_ALLOCATOR.resolve_individual_church_id(
				"HEAD", str(cult["religion"]), home_pos, -1, -1,
				church_estabs, estab_positions, ocean_rules, rng, church_spatial_index
			)

			var res_record: Dictionary = {
				"resident_id": r_id,
				"household_id": tied_h_id,
				"household_role": "HEAD",
				"birth_surname": migrant_surname,
				"ethnicity_id": eth_id,
				"gender_code": gender_code,
				"age_years": migrant_age,
				"dob": dob_day,
				"home_pos": home_pos,
				"church_id": church_id,
				"local_pub_id": -1,
				"employer_establishment_id": influx_est_id,
				"role_code": role_key,
				"ocean_traits": ocean_traits
			}

			var local_pub_id: int = ANCHOR_ALLOCATOR.resolve_individual_pub_id(
				res_record, pub_estabs, estab_positions, estab_capacities,
				workplace_cohort_pubs, kin_graph, residents_by_id,
				job_roles_cfg, ocean_rules, rng, pub_spatial_index
			)
			res_record["local_pub_id"] = local_pub_id
			residents_by_id[r_id] = res_record

			var church_sql_str: String = "NULL" if church_id <= 0 else str(church_id)
			var pub_sql_str: String = "NULL" if local_pub_id <= 0 else str(local_pub_id)
			var comp_hours: float = float(comp["weekly_hours"])
			var migrant_pension_age: int = pension_age_male if is_male else pension_age_female
			var avail_week: String = _compute_available_hours_week(comp_hours, c_class_code, migrant_age, migrant_pension_age, ocean_traits, hours_rules)

			influx_hh_inserts.append("""
				INSERT INTO households (
					household_id, establishment_id, head_resident_id, residence_type_id,
					wealth_bracket_id, ethnicity_id, religion_id,
					valid_from, valid_to, change_reason_id
				) VALUES (%d, %d, %d, %d, %d, %d, %d, %d, NULL, %d);
			""" % [
				tied_h_id, tied_est_id, r_id, tied_res_type_id,
				tied_wealth_id, eth_id, rel_id, sim_start_day, reason_world_gen_id
			])

			influx_resident_inserts.append("""
				INSERT INTO residents (
					resident_id, household_id, first_name, birth_surname, current_surname,
					dob, dod, death_reason_id, gender_id, education_level_id,
					ethnicity_id, religion_id, church_id, local_pub_id,
					openness, conscientiousness, extraversion, agreeableness, neuroticism,
					iq_score, mental_agility, machiavellianism, empathy_affective, power_entitlement,
					available_hours_week, is_active_agent, valid_from, valid_to, change_reason_id
				) VALUES (
					%d, %d, '%s', '%s', '%s', %d, NULL, NULL, %d, %d, %d, %d, %s, %s,
					%.3f, %.3f, %.3f, %.3f, %.3f,
					%.1f, %.3f, %.3f, %.3f, %.3f,
					'%s', 0, %d, NULL, %d
				);
			""" % [
				r_id, tied_h_id, first_name, migrant_surname, migrant_surname,
				dob_day, gender_id, edu_id, eth_id, rel_id,
				church_sql_str, pub_sql_str,
				float(ocean_traits["openness"]), float(ocean_traits["conscientiousness"]),
				float(ocean_traits["extraversion"]), float(ocean_traits["agreeableness"]),
				float(ocean_traits["neuroticism"]),
				float(ocean_traits["iq_score"]), float(ocean_traits["mental_agility"]),
				float(ocean_traits["machiavellianism"]), float(ocean_traits["empathy_affective"]),
				float(ocean_traits["power_entitlement"]),
				avail_week, sim_start_day, reason_world_gen_id
			])

			_append_resident_tag_inserts(
				influx_tag_inserts, r_id, ocean_traits,
				behavioral_tag_label_ids, personality_flag_label_ids,
				sim_start_day, reason_world_gen_id
			)

			influx_contract_inserts.append("""
				INSERT INTO livelihood_contracts (
					resident_id, employer_org_id, employer_establishment_id, contract_class_id, role_title_id,
					contract_type_id, schedule_window_id, weekly_hours, compensation_rate, 
					valid_from, valid_to, change_reason_id
				) VALUES (
					%d, (SELECT owner_org_id FROM establishments WHERE establishment_id = %d), %d, %d, %d, %d, %d, %.1f, %.2f, %d, NULL, %d
				);
			""" % [
				r_id, influx_est_id, influx_est_id, class_id, role_id, contract_std_id, slot_sched_id,
				comp_hours, float(comp["hourly_rate"]), sim_start_day, reason_world_gen_id
			])

			influx_slot_updates.append("UPDATE establishments SET is_vacant = 0 WHERE establishment_id = %d;" % tied_est_id)
			hh_wealth_stats[tied_h_id] = {
				"weekly_earnings": comp_hours * float(comp["hourly_rate"]),
				"adults": 0 if migrant_age < majority_age else 1,
				"dependents": 1 if migrant_age < majority_age else 0
			}
			tied_occupants.append({
				"resident_id": r_id,
				"establishment_id": tied_est_id,
				"workplace_id": influx_est_id,
				"residence_type_id": tied_res_type_id,
				"age": migrant_age
			})
			external_tied_influx_count += 1

	job_slot_index.clear()
	church_spatial_index.clear()
	pub_spatial_index.clear()
	school_spatial_indexes.clear()

	if not influx_hh_inserts.is_empty():
		DB_MANAGER.execute_batch(influx_hh_inserts)
		DB_MANAGER.execute_batch(influx_resident_inserts)
		if not influx_tag_inserts.is_empty():
			DB_MANAGER.execute_batch(influx_tag_inserts)
		DB_MANAGER.execute_batch(influx_contract_inserts)
		if not influx_org_member_inserts.is_empty():
			DB_MANAGER.execute_batch(influx_org_member_inserts)
		DB_MANAGER.execute_batch(influx_slot_updates)

	_recalculate_household_wealth_brackets(hh_wealth_stats, wealth_rules)
	hh_wealth_stats.clear()
	_backfill_seeded_org_leadership(sim_start_day, reason_world_gen_id, org_lead_rules)

	for res_key in residents_by_id.keys():
		var r_entry: Dictionary = residents_by_id[res_key]
		r_entry.erase("ocean_traits")
		r_entry.erase("local_pub_id")
		r_entry.erase("employer_establishment_id")
		r_entry.erase("role_code")
	var kin_t0: int = Time.get_ticks_msec()
	SystemLogger.log_info("  [Pass 3B.3] Weaving extended kinship trees across %d residents..." % residents_by_id.size())
	var extended_kin_edges: Array[String] = []
	var extended_kin_count: int = await FAMILY_WEAVER.weave_extended_family_trees(
		extended_kin_edges, residents_by_id, kinship_rules,
		reason_world_gen_id, kin_graph, rng, on_progress
	)
	SystemLogger.log_info("  ✓ [Pass 3B.3] Extended kinship weaving finished in %dms (%d edges)." % [
		Time.get_ticks_msec() - kin_t0, extended_kin_count
	])

	residents_by_id.clear()
	kin_graph.clear()
	workplace_cohort_pubs.clear()

	var cohort_groups: Dictionary = {}
	for occ in tied_occupants:
		var key := "%d_%d_%d" % [occ["workplace_id"], occ["residence_type_id"], occ["age"]]
		if not cohort_groups.has(key):
			cohort_groups[key] = []
		cohort_groups[key].append(occ["resident_id"])

	var cohort_edge_inserts: Array[String] = []
	for group in cohort_groups.values():
		if group.size() > 1:
			for i in range(group.size()):
				for j in range(i + 1, group.size()):
					var a: int = group[i]
					var b: int = group[j]
					cohort_edge_inserts.append("""
						INSERT OR IGNORE INTO social_relationships (
							from_resident_id, to_resident_id, relationship_type_id,
							context_establishment_id, affinity_score, valid_from, valid_to, change_reason_id
						) VALUES (%d, %d, %d, NULL, 0.75, %d, NULL, %d);
					""" % [a, b, rel_civic_peer_id, sim_start_day, reason_world_gen_id])
					cohort_edge_inserts.append("""
						INSERT OR IGNORE INTO social_relationships (
							from_resident_id, to_resident_id, relationship_type_id,
							context_establishment_id, affinity_score, valid_from, valid_to, change_reason_id
						) VALUES (%d, %d, %d, NULL, 0.75, %d, NULL, %d);
					""" % [b, a, rel_civic_peer_id, sim_start_day, reason_world_gen_id])
					if cohort_edge_inserts.size() >= 1000:
						DB_MANAGER.execute_batch(cohort_edge_inserts)
						cohort_edge_inserts.clear()

	if not cohort_edge_inserts.is_empty():
		DB_MANAGER.execute_batch(cohort_edge_inserts)

	_seed_layer_a_calendar_schedules(civic_cfg, sim_start_day)
	ROUTE_ROUND_SEEDER.seed_service_routes(physical_state, sim_start_day)

	for d_id in districts.keys():
		districts[d_id]["population"] = district_residents_map.get(d_id, []).size()

	if on_progress.is_valid():
		on_progress.call(85.0, 100.0, "Pass 3 Complete: %d Citizens Hydrated" % (current_resident_id - 1))

	var total_time_ms: int = Time.get_ticks_msec() - pass3_start_ms
	SystemLogger.log_info("  ✓ Pass 3 Completed in %dms | Created %d citizens (%d local relocated, %d external influx, %d extended kin edges)." % [
		total_time_ms, current_resident_id - 1, local_tied_relocated_count, external_tied_influx_count, extended_kin_count
	])
	GENERATION_AUDITOR.log_tied_housing_audit(available_tied_housing, local_tied_relocated_count, external_tied_influx_count)
	GENERATION_AUDITOR.audit_generated_jobs_by_education()

## Computes compact 28-char weekly discretionary hours string in 15-minute sector lots (00-96; 97-99 reserved)
static func _compute_available_hours_week(
	weekly_hours: float,
	contract_class: String,
	age_years: int,
	pension_age: int,
	ocean_traits: Dictionary,
	hours_rules: Dictionary
) -> String:
	var conc: float = float(ocean_traits["conscientiousness"])
	var neur: float = float(ocean_traits["neuroticism"])
	var ocean_scale: float = float(hours_rules["ocean_lot_scale"])
	var ocean_lot_delta: int = int(round(((conc - 0.5) * ocean_scale) - ((neur - 0.5) * ocean_scale)))
	var weekday_lots: int = int(hours_rules["weekday_base_lots"]) + ocean_lot_delta
	var weekend_lots: int = int(hours_rules["weekend_base_lots"]) + ocean_lot_delta

	if weekly_hours > 0.0:
		var work_days: float = float(hours_rules["work_days_per_week"])
		var lots_per_hour: float = float(hours_rules["lots_per_hour"])
		var work_lots_per_day: int = int(round((weekly_hours / work_days) * lots_per_hour))
		weekday_lots -= work_lots_per_day
	elif contract_class == "ENCLAVE_STUDENT":
		weekday_lots -= int(hours_rules["student_weekday_lots"])

	if age_years >= pension_age:
		var pen_bonus: int = int(hours_rules["pensioner_bonus_lots"])
		weekday_lots += pen_bonus
		weekend_lots += pen_bonus

	var max_lots: int = int(hours_rules["max_lots_per_day"])
	weekday_lots = clampi(weekday_lots, 0, max_lots)
	weekend_lots = clampi(weekend_lots, 0, max_lots)

	var prefixes: PackedStringArray = ["mo", "tu", "we", "th", "fr", "sa", "su"]
	var out: String = ""
	for i in range(7):
		var lots: int = weekend_lots if i >= 5 else weekday_lots
		out += "%s%02d" % [prefixes[i], lots]
	return out

## Recalculates household wealth_bracket_id post-allocation from resident earnings and dependents per civic_hierarchy
static func _recalculate_household_wealth_brackets(hh_wealth_stats: Dictionary, wealth_rules: Dictionary) -> void:
	if hh_wealth_stats.is_empty():
		return
	assert(wealth_rules.has("dependent_weight") and wealth_rules.has("brackets") and wealth_rules["brackets"] is Array,
		"FATAL: [CitizenDemographicsHydrator] wealth_bracket_rules missing 'dependent_weight' or 'brackets'")
	var dep_weight: float = float(wealth_rules["dependent_weight"])
	var brackets_raw: Array = wealth_rules["brackets"]
	assert(not brackets_raw.is_empty(),
		"FATAL: [CitizenDemographicsHydrator] wealth_bracket_rules['brackets'] must not be empty")

	var sorted_brackets: Array[Dictionary] = []
	for b in brackets_raw:
		if b is Dictionary:
			assert(b.has("bracket_id") and b.has("min_effective_income"),
				"FATAL: [CitizenDemographicsHydrator] wealth_bracket_rules entry missing bracket_id or min_effective_income")
			sorted_brackets.append({
				"bracket_id": int(b["bracket_id"]),
				"min_effective_income": float(b["min_effective_income"])
			})
	sorted_brackets.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["min_effective_income"]) < float(b["min_effective_income"])
	)

	var default_bracket: int = int(sorted_brackets[0]["bracket_id"])
	var updates: Array[String] = []
	for hh_id in hh_wealth_stats.keys():
		var stat: Dictionary = hh_wealth_stats[hh_id]
		var earnings: float = float(stat["weekly_earnings"])
		var adults: int = int(stat["adults"])
		var deps: int = int(stat["dependents"])
		var equiv_members: float = maxf(1.0, float(adults) + (dep_weight * float(deps)))
		var effective_income: float = earnings / equiv_members

		var chosen_bracket: int = default_bracket
		for br in sorted_brackets:
			if effective_income >= float(br["min_effective_income"]):
				chosen_bracket = int(br["bracket_id"])
			else:
				break
		updates.append("UPDATE households SET wealth_bracket_id = %d WHERE household_id = %d;" % [chosen_bracket, int(hh_id)])
		if updates.size() >= 1000:
			DB_MANAGER.execute_batch(updates)
			updates.clear()

	if not updates.is_empty():
		DB_MANAGER.execute_batch(updates)

## Ensures seeded organizations have senior contracted staff registered in organization_members
static func _backfill_seeded_org_leadership(sim_start_day: int, reason_id: int, org_lead_rules: Dictionary) -> void:
	var min_rate: float = float(org_lead_rules["backfill_min_compensation_rate"])
	var auth_mask: int = int(org_lead_rules["backfill_authority_mask"])
	DB_MANAGER.execute_batch(["""
		INSERT OR IGNORE INTO organization_members (
			org_id, resident_id, role_code, authority_mask, valid_from, valid_to, change_reason_id
		)
		SELECT c.employer_org_id, c.resident_id, l_role.code, %d, %d, NULL, %d
		FROM livelihood_contracts c
		JOIN system_labels l_role ON c.role_title_id = l_role.label_id
		WHERE c.employer_org_id IS NOT NULL
		  AND c.employer_org_id != ''
		  AND c.valid_to IS NULL
		  AND c.compensation_rate >= %.4f
		GROUP BY c.employer_org_id, c.resident_id;
	""" % [auth_mask, sim_start_day, reason_id, min_rate]])

## Seeds Layer A recurring civic, benefit, holiday, and employer payday rules into calendar_events
static func _seed_layer_a_calendar_schedules(civic_cfg: Dictionary, sim_start_day: int) -> void:
	var schedules: Dictionary = civic_cfg.get("civic_schedules", {})
	var authority_org: String = str(schedules.get("authority_org_id", "ORG:CIVIC"))
	var events_sql: Array[String] = []

	# 1. 5-Cohort Balanced Unemployment Sign-On (Mon-Fri Fortnightly) & Cascaded Giro Disbursement
	var sign_on_cfg: Dictionary = schedules.get("unemployment_sign_on", {})
	var cohort_weekdays: Array = sign_on_cfg.get("cohort_weekdays", [1, 2, 3, 4, 5])
	var sign_on_rec: int = int(sign_on_cfg.get("recurrence_days", 14))
	var giro_offset_wd: int = int(sign_on_cfg.get("giro_settlement_working_days", 3))
	var sign_on_cat: String = str(sign_on_cfg.get("sign_on_location_category", "JOBCENTRE"))
	var giro_cat: String = str(sign_on_cfg.get("giro_encash_location_category", "POST_OFFICE"))

	for idx in range(cohort_weekdays.size()):
		var cohort_num: int = idx + 1
		var target_dow: int = int(cohort_weekdays[idx])
		var first_sign_day: int = _next_day_for_weekday(sim_start_day, target_dow)
		var first_giro_day: int = CALENDAR_HELPER.add_working_days(first_sign_day, giro_offset_wd, "POSTAL")

		var sign_impacts := JSON.stringify([ {"cohort": "CLAIMANT_COHORT_%d" % cohort_num, "action": "SIGN_ON"}])
		events_sql.append("""
			INSERT INTO calendar_events (
				event_type, title_token, organizer_scope, organizer_id,
				location_scope, location_id, start_day, end_day, recurrence_days,
				visibility_scope, impacts_json, status, created_day
			) VALUES (
				'SIGN_ON_DAY', 'UI_CAL_SIGN_ON_COHORT_%d', 'ORG', '%s',
				'CATEGORY', '%s', %d, %d, %d,
				'PUBLIC', '%s', 'SCHEDULED', %d
			);
		""" % [cohort_num, authority_org, sign_on_cat, first_sign_day, first_sign_day, sign_on_rec, sign_impacts, sim_start_day])

		var giro_impacts := JSON.stringify([ {"cohort": "CLAIMANT_COHORT_%d" % cohort_num, "action": "GIRO_ENCASH"}])
		events_sql.append("""
			INSERT INTO calendar_events (
				event_type, title_token, organizer_scope, organizer_id,
				location_scope, location_id, start_day, end_day, recurrence_days,
				visibility_scope, impacts_json, status, created_day
			) VALUES (
				'GIRO_DAY', 'UI_CAL_GIRO_COHORT_%d', 'ORG', '%s',
				'CATEGORY', '%s', %d, %d, %d,
				'PUBLIC', '%s', 'SCHEDULED', %d
			);
		""" % [cohort_num, authority_org, giro_cat, first_giro_day, first_giro_day, sign_on_rec, giro_impacts, sim_start_day])

	# 2. State Pension Weekly Payday at Post Offices
	var pension_cfg: Dictionary = schedules.get("state_pension", {})
	var pension_dow: int = int(pension_cfg.get("weekday", 1))
	var pension_rec: int = int(pension_cfg.get("recurrence_days", 7))
	var pension_cat: String = str(pension_cfg.get("encash_location_category", "POST_OFFICE"))
	var first_pension_day: int = _next_day_for_weekday(sim_start_day, pension_dow)
	var pension_impacts := JSON.stringify([ {"cohort": "PENSIONERS", "action": "STATE_PENSION_DISBURSEMENT"}])
	events_sql.append("""
		INSERT INTO calendar_events (
			event_type, title_token, organizer_scope, organizer_id,
			location_scope, location_id, start_day, end_day, recurrence_days,
			visibility_scope, impacts_json, status, created_day
		) VALUES (
			'PENSION_DAY', 'UI_CAL_STATE_PENSION_DAY', 'ORG', '%s',
			'CATEGORY', '%s', %d, %d, %d,
			'PUBLIC', '%s', 'SCHEDULED', %d
		);
	""" % [authority_org, pension_cat, first_pension_day, first_pension_day, pension_rec, pension_impacts, sim_start_day])

	# 3. Organization-Inherited & Default Employer Paydays
	var default_paydays: Dictionary = schedules.get("employer_default_paydays", {})
	var weekly_cfg: Dictionary = default_paydays.get("WEEKLY", {"weekday": 5, "recurrence_days": 7})
	var monthly_cfg: Dictionary = default_paydays.get("MONTHLY", {"recurrence_days": 28})
	var first_weekly_pay: int = _next_day_for_weekday(sim_start_day, int(weekly_cfg.get("weekday", 5)))
	var weekly_rec: int = int(weekly_cfg.get("recurrence_days", 7))
	var monthly_rec: int = int(monthly_cfg.get("recurrence_days", 28))

	# Global fallback paydays for independent single-site employers
	events_sql.append("""
		INSERT INTO calendar_events (
			event_type, title_token, organizer_scope, organizer_id,
			location_scope, location_id, start_day, end_day, recurrence_days,
			visibility_scope, impacts_json, status, created_day
		) VALUES (
			'WEEKLY_PAYDAY', 'UI_CAL_WEEKLY_PAYDAY', 'GLOBAL', 'INDEPENDENT_EMPLOYERS',
			'GLOBAL', 'ALL', %d, %d, %d,
			'PUBLIC', '[{"pay_cadence":"WEEKLY"}]', 'SCHEDULED', %d
		);
	""" % [first_weekly_pay, first_weekly_pay, weekly_rec, sim_start_day])

	events_sql.append("""
		INSERT INTO calendar_events (
			event_type, title_token, organizer_scope, organizer_id,
			location_scope, location_id, start_day, end_day, recurrence_days,
			visibility_scope, impacts_json, status, created_day
		) VALUES (
			'MONTHLY_PAYDAY', 'UI_CAL_MONTHLY_PAYDAY', 'GLOBAL', 'INDEPENDENT_EMPLOYERS',
			'GLOBAL', 'ALL', %d, %d, %d,
			'PUBLIC', '[{"pay_cadence":"MONTHLY"}]', 'SCHEDULED', %d
		);
	""" % [sim_start_day + monthly_rec, sim_start_day + monthly_rec, monthly_rec, sim_start_day])

	# Organization-specific payday schedules inherited from civic_hierarchy institutions
	var seeded_orgs: Array = civic_cfg.get("institutions", {}).get("seeded_organizations", [])
	for org_def in seeded_orgs:
		if not (org_def is Dictionary):
			continue
		var oid: String = str(org_def.get("org_id", "")).strip_edges()
		if oid.is_empty():
			continue
		var cadence_raw: String = str(org_def.get("default_pay_cadence", "MONTHLY"))
		var is_weekly: bool = cadence_raw.begins_with("WEEKLY")
		var ev_type: String = "WEEKLY_PAYDAY" if is_weekly else "MONTHLY_PAYDAY"
		var start_d: int = first_weekly_pay if is_weekly else (sim_start_day + monthly_rec)
		var rec_d: int = weekly_rec if is_weekly else monthly_rec
		var org_impacts := JSON.stringify([ {"org_id": oid, "pay_cadence": "WEEKLY" if is_weekly else "MONTHLY"}])
		events_sql.append("""
			INSERT INTO calendar_events (
				event_type, title_token, organizer_scope, organizer_id,
				location_scope, location_id, start_day, end_day, recurrence_days,
				visibility_scope, impacts_json, status, created_day
			) VALUES (
				'%s', 'UI_CAL_%s', 'ORG', '%s',
				'ORG', '%s', %d, %d, %d,
				'PUBLIC', '%s', 'SCHEDULED', %d
			);
		""" % [ev_type, ev_type, oid, oid, start_d, start_d, rec_d, org_impacts, sim_start_day])

	# 4. Public Holidays for Current & Next Simulation Year
	var start_year: int = CALENDAR_HELPER.day_to_year(sim_start_day)
	for yr in [start_year, start_year + 1]:
		var yr_holidays: Dictionary = CALENDAR_HELPER._get_holidays_for_year(yr)
		var postal_map: Dictionary = yr_holidays.get("POSTAL", {})
		for h_day_raw in postal_map.keys():
			var h_day: int = int(h_day_raw)
			if h_day < sim_start_day:
				continue
			var h_id: String = str(postal_map[h_day_raw])
			var hol_impacts := JSON.stringify([ {"holiday_id": h_id, "uplift": "BANK_HOLIDAY"}])
			events_sql.append("""
				INSERT INTO calendar_events (
					event_type, title_token, organizer_scope, organizer_id,
					location_scope, location_id, start_day, end_day, recurrence_days,
					visibility_scope, impacts_json, status, created_day
				) VALUES (
					'PUBLIC_HOLIDAY', 'UI_HOLIDAY_%s', 'ORG', '%s',
					'GLOBAL', 'ALL', %d, %d, 0,
					'PUBLIC', '%s', 'SCHEDULED', %d
				);
			""" % [h_id, authority_org, h_day, h_day, hol_impacts, sim_start_day])

	if not events_sql.is_empty():
		DB_MANAGER.execute_batch(events_sql)
		SystemLogger.log_info("  ✓ Seeded %d Layer A recurring civic, holiday, and employer calendar schedules." % events_sql.size())

static func _next_day_for_weekday(base_day: int, target_dow: int) -> int:
	var current_dow: int = CALENDAR_HELPER.day_of_week(base_day)
	var delta: int = posmod(target_dow - current_dow, 7)
	return base_day + delta

static func _resolve_personality_flag_label_ids(ocean_rules: Dictionary) -> Dictionary:
	assert(ocean_rules.has("personality_flag_rules") and ocean_rules["personality_flag_rules"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] ocean_rules missing 'personality_flag_rules'!")
	var rules: Dictionary = ocean_rules["personality_flag_rules"]
	assert(rules.has("label_domain") and rules.has("axis_flags") and rules["axis_flags"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] personality_flag_rules missing 'label_domain' or 'axis_flags'!")
	var label_domain: String = str(rules["label_domain"]).strip_edges()
	var axis_flags: Dictionary = rules["axis_flags"]
	var label_ids: Dictionary = {}
	for raw_axis in axis_flags.keys():
		var axis_def: Dictionary = axis_flags[raw_axis]
		for key_name in ["high_code", "low_code"]:
			var code: String = str(axis_def[key_name]).strip_edges()
			var label_id: int = DB_MANAGER.get_label_id(label_domain, code)
			assert(label_id > 0, "FATAL: [CitizenDemographicsHydrator] Missing system_labels entry for (%s, %s)!" % [label_domain, code])
			label_ids[code] = label_id
	return label_ids

static func _append_resident_tag_inserts(
	target_inserts: Array[String],
	r_id: int,
	ocean_traits: Dictionary,
	behavioral_tag_label_ids: Dictionary,
	personality_flag_label_ids: Dictionary,
	sim_start_day: int,
	reason_world_gen_id: int
) -> void:
	for tag_entry in ocean_traits.get("behavioral_tags", []):
		var t_code: String = str(tag_entry["code"])
		var t_label_id: int = int(behavioral_tag_label_ids[t_code])
		target_inserts.append("""
			INSERT INTO resident_behavioral_tags (
				resident_id, tag_label_id, severity, is_diagnosed, valid_from, valid_to, change_reason_id
			) VALUES (%d, %d, %.2f, 0, %d, NULL, %d);
		""" % [r_id, t_label_id, float(tag_entry["severity"]), sim_start_day, reason_world_gen_id])

	for flag_entry in ocean_traits.get("personality_flags", []):
		var p_code: String = str(flag_entry["code"])
		var p_label_id: int = int(personality_flag_label_ids[p_code])
		var is_obs: int = int(flag_entry["is_diagnosed"])
		target_inserts.append("""
			INSERT INTO resident_behavioral_tags (
				resident_id, tag_label_id, severity, is_diagnosed, valid_from, valid_to, change_reason_id
			) VALUES (%d, %d, %.2f, %d, %d, NULL, %d);
		""" % [r_id, p_label_id, float(flag_entry["severity"]), is_obs, sim_start_day, reason_world_gen_id])

static func _flush_stage1_batches(
	resident_inserts: Array[String],
	behavioral_tag_inserts: Array[String],
	contract_inserts: Array[String],
	org_member_inserts: Array[String],
	edge_inserts: Array[String],
	slot_updates: Array[String],
	tied_household_inserts: Array[String],
	resident_updates: Array[String]
) -> void:
	if not resident_inserts.is_empty():
		DB_MANAGER.execute_batch(resident_inserts)
		resident_inserts.clear()
	if not behavioral_tag_inserts.is_empty():
		DB_MANAGER.execute_batch(behavioral_tag_inserts)
		behavioral_tag_inserts.clear()
	if not contract_inserts.is_empty():
		DB_MANAGER.execute_batch(contract_inserts)
		contract_inserts.clear()
	if not org_member_inserts.is_empty():
		DB_MANAGER.execute_batch(org_member_inserts)
		org_member_inserts.clear()
	if not edge_inserts.is_empty():
		DB_MANAGER.execute_batch(edge_inserts)
		edge_inserts.clear()
	if not slot_updates.is_empty():
		DB_MANAGER.execute_batch(slot_updates)
		slot_updates.clear()
	if not tied_household_inserts.is_empty():
		DB_MANAGER.execute_batch(tied_household_inserts)
		tied_household_inserts.clear()
	if not resident_updates.is_empty():
		DB_MANAGER.execute_batch(resident_updates)
		resident_updates.clear()

static func _collect_anchor_categories(building_classes_cfg: Dictionary, anchor_controls: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for top_key in building_classes_cfg.keys():
		if str(top_key).begins_with("_") or str(top_key).begins_with("default_"):
			continue
		var group = building_classes_cfg[top_key]
		if not (group is Dictionary):
			continue
		for class_key in group.keys():
			var class_def = group[class_key]
			if not (class_def is Dictionary):
				continue
			var class_str: String = str(class_key)
			var types_raw = class_def.get("anchor_types", [])
			if types_raw is Array:
				for a_type in types_raw:
					var t_str: String = str(a_type)
					if not result.has(t_str):
						result[t_str] = []
					if not result[t_str].has(class_str):
						result[t_str].append(class_str)
	var aliases: Dictionary = anchor_controls.get("category_aliases", {})
	for alias_type in aliases.keys():
		var t_str: String = str(alias_type)
		if not result.has(t_str):
			result[t_str] = []
		var alias_list = aliases[alias_type]
		if alias_list is Array:
			for c_name in alias_list:
				var c_str: String = str(c_name)
				if not result[t_str].has(c_str):
					result[t_str].append(c_str)
	var school_cfg: Variant = anchor_controls.get("school_categories", {})
	var school_entries: Array = []
	if school_cfg is Dictionary:
		school_entries = (school_cfg as Dictionary).values()
	elif school_cfg is Array:
		school_entries = school_cfg
	else:
		assert(false, "FATAL: [CitizenDemographicsHydrator] anchor_controls['school_categories'] must be a Dictionary or Array")
	if not school_entries.is_empty():
		if not result.has("SCHOOL"):
			result["SCHOOL"] = []
		for s_cat in school_entries:
			var s_str: String = str(s_cat)
			if not result["SCHOOL"].has(s_str):
				result["SCHOOL"].append(s_str)
	return result

static func _transition_to_dole(by_cat: Dictionary, dole_cats: Array, anchor_controls: Dictionary, fallback_estab_id: int, rng: RandomNumberGenerator) -> int:
	for dole_key in dole_cats:
		var d_str: String = str(dole_key)
		if by_cat.has(d_str) and not by_cat[d_str].is_empty():
			var d_list: Array = by_cat[d_str]
			return int(d_list[rng.randi() % d_list.size()]["id"])

	assert(anchor_controls.has("dole_civic_categories") and anchor_controls["dole_civic_categories"] is Array,
		"FATAL: [CitizenDemographicsHydrator] anchor_controls missing 'dole_civic_categories'")
	for civic_key in anchor_controls["dole_civic_categories"]:
		var key_str: String = str(civic_key)
		if by_cat.has(key_str) and not by_cat[key_str].is_empty():
			var c_list: Array = by_cat[key_str]
			return int(c_list[rng.randi() % c_list.size()]["id"])

	assert(fallback_estab_id > 0 or anchor_controls.has("fallback_establishment_id"),
		"FATAL: [CitizenDemographicsHydrator] No dole/civic anchor found and no valid fallback establishment")
	return fallback_estab_id if fallback_estab_id > 0 else int(anchor_controls["fallback_establishment_id"])

static func pick_anchor(
	demographics: Dictionary,
	dole_cats: Array,
	anchor_controls: Dictionary,
	by_cat: Dictionary,
	by_cat_and_district: Dictionary,
	requested_category: String,
	dist_id: String,
	rng: RandomNumberGenerator
) -> int:
	if requested_category in dole_cats:
		assert(anchor_controls.has("fallback_establishment_id"),
			"FATAL: [CitizenDemographicsHydrator] anchor_controls missing 'fallback_establishment_id'")
		return _transition_to_dole(by_cat, dole_cats, anchor_controls, int(anchor_controls["fallback_establishment_id"]), rng)

	var target_cat: String = requested_category
	assert(demographics.has("anchor_category_fallbacks") and demographics["anchor_category_fallbacks"] is Dictionary,
		"FATAL: [CitizenDemographicsHydrator] demographics missing 'anchor_category_fallbacks'")
	var fallbacks: Dictionary = demographics["anchor_category_fallbacks"]
	var visited: Dictionary = {}

	while not by_cat.has(target_cat) or by_cat[target_cat].is_empty():
		visited[target_cat] = true
		if fallbacks.has(target_cat) and not visited.has(fallbacks[target_cat]):
			target_cat = str(fallbacks[target_cat])
		elif fallbacks.has("DEFAULT") and not visited.has(fallbacks["DEFAULT"]):
			target_cat = str(fallbacks["DEFAULT"])
		else:
			break

	var prefer_district: bool = bool(anchor_controls.get("prefer_same_district", true))
	if prefer_district and by_cat_and_district.has(target_cat) and by_cat_and_district[target_cat].has(dist_id):
		var local_matches: Array = by_cat_and_district[target_cat][dist_id]
		if not local_matches.is_empty():
			return int(local_matches[rng.randi() % local_matches.size()]["id"])

	if by_cat.has(target_cat) and not by_cat[target_cat].is_empty():
		var list: Array = by_cat[target_cat]
		return int(list[rng.randi() % list.size()]["id"])

	assert(anchor_controls.has("fallback_establishment_id"),
		"FATAL: [CitizenDemographicsHydrator] Anchor category '%s' unresolved and missing 'fallback_establishment_id'" % requested_category)
	return int(anchor_controls["fallback_establishment_id"])