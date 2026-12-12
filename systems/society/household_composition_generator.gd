# res://systems/society/household_composition_generator.gd
class_name HouseholdCompositionGenerator
extends RefCounted

const CONDITION_EVALUATOR = preload("res://systems/condition_evaluator.gd")

## Extracts and validates the config-driven education tier_ranks map from demographics
static func get_education_rank_map(demographics: Dictionary) -> Dictionary:
	assert(demographics.has("education_attainment_model") and demographics["education_attainment_model"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'education_attainment_model'!")
	var edu_model: Dictionary = demographics["education_attainment_model"]
	assert(edu_model.has("tier_ranks") and edu_model["tier_ranks"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] education_attainment_model missing 'tier_ranks' dictionary!")
	return edu_model["tier_ranks"]

## Creates a dynamic residual cohort tracker from demographics["population_pyramid"] and ["cohort_balancing_rules"]
static func create_cohort_tracker(demographics: Dictionary) -> Dictionary:
	assert(demographics.has("population_pyramid") and demographics["population_pyramid"] is Array,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'population_pyramid' array!")
	assert(demographics.has("cohort_balancing_rules") and demographics["cohort_balancing_rules"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'cohort_balancing_rules' dictionary!")

	var pyramid: Array = demographics["population_pyramid"]
	assert(not pyramid.is_empty(), "FATAL: [HouseholdCompositionGenerator] 'population_pyramid' must not be empty!")
	var brackets: Array[Dictionary] = []
	var total_pct: float = 0.0

	for row in pyramid:
		var m_pct: float = float(row["male_pct"])
		var f_pct: float = float(row["female_pct"])
		total_pct += m_pct + f_pct
		brackets.append({
			"min_age": int(row["min_age"]),
			"max_age": int(row["max_age"]),
			"male_pct": m_pct,
			"female_pct": f_pct,
			"male_count": 0,
			"female_count": 0
		})

	assert(total_pct > 0.0, "FATAL: [HouseholdCompositionGenerator] 'population_pyramid' total percentage must be > 0!")
	for b in brackets:
		b["target_share"] = (float(b["male_pct"]) + float(b["female_pct"])) / total_pct
		b["male_target_share"] = float(b["male_pct"]) / total_pct
		b["female_target_share"] = float(b["female_pct"]) / total_pct

	return {
		"brackets": brackets,
		"rules": demographics["cohort_balancing_rules"],
		"total_generated": 0
	}

## Resolves an ethno-religiously matched first name from lexicon pools
static func pick_first_name(
	lexicon: Dictionary,
	is_male: bool,
	surnames_pool: String,
	religion: String,
	rng: RandomNumberGenerator
) -> String:
	var gender_prefix: String = "first_names_male" if is_male else "first_names_female"
	var ethnic_suffix: String = ""
	if surnames_pool.begins_with("surnames_"):
		ethnic_suffix = "_" + surnames_pool.trim_prefix("surnames_")

	var rel_suffix: String = ""
	if not religion.is_empty():
		rel_suffix = "_" + religion.to_lower()

	# 1. Exact ethno-religious pool (e.g., first_names_male_south_asian_sikh)
	if not ethnic_suffix.is_empty() and not rel_suffix.is_empty():
		var full_key: String = gender_prefix + ethnic_suffix + rel_suffix
		if lexicon.has(full_key) and lexicon[full_key] is Array and not lexicon[full_key].is_empty():
			var pool: Array = lexicon[full_key]
			return str(pool[rng.randi() % pool.size()]).strip_edges().replace("'", "''")

	# 2. Ethnic pool (e.g., first_names_male_irish)
	if not ethnic_suffix.is_empty():
		var eth_key: String = gender_prefix + ethnic_suffix
		if lexicon.has(eth_key) and lexicon[eth_key] is Array and not lexicon[eth_key].is_empty():
			var pool: Array = lexicon[eth_key]
			return str(pool[rng.randi() % pool.size()]).strip_edges().replace("'", "''")

	# 3. Base regional pool (first_names_male / first_names_female)
	assert(lexicon.has(gender_prefix) and lexicon[gender_prefix] is Array and not lexicon[gender_prefix].is_empty(),
		"FATAL: [HouseholdCompositionGenerator] Lexicon missing required base name pool '%s'!" % gender_prefix)
	var base_pool: Array = lexicon[gender_prefix]
	return str(base_pool[rng.randi() % base_pool.size()]).strip_edges().replace("'", "''")

## Thin convenience wrapper returning only co-resident members for baseline callers
static func generate_household_composition(
	demographics: Dictionary,
	rng: RandomNumberGenerator,
	cohort_tracker: Dictionary = {}
) -> Array[Dictionary]:
	var composed: Dictionary = compose_household(demographics, rng, cohort_tracker)
	return composed["members"]

## Composes a household declaratively from demographics["household_typology_model"]["household_groups"].
## Returns { "group_code": String, "members": Array[Dictionary], "dispersed_offspring": Array[Dictionary] }.
static func compose_household(
	demographics: Dictionary,
	rng: RandomNumberGenerator,
	cohort_tracker: Dictionary = {}
) -> Dictionary:
	assert(demographics.has("legal_and_pension_thresholds") and demographics["legal_and_pension_thresholds"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'legal_and_pension_thresholds'!")
	assert(demographics.has("household_typology_model") and demographics["household_typology_model"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'household_typology_model'!")
	assert(demographics.has("sexuality_and_relationships_model") and demographics["sexuality_and_relationships_model"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'sexuality_and_relationships_model'!")

	var legal_cfg: Dictionary = demographics["legal_and_pension_thresholds"]
	var typology_model: Dictionary = demographics["household_typology_model"]
	var sexuality_cfg: Dictionary = demographics["sexuality_and_relationships_model"]
	assert(typology_model.has("household_groups") and typology_model["household_groups"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] household_typology_model missing 'household_groups'!")

	var household_groups: Dictionary = typology_model["household_groups"]
	var min_head_age: int = int(legal_cfg["majority_head_of_household_age"])
	var head_sample: Dictionary = _sample_from_population_pyramid(demographics, rng, min_head_age, cohort_tracker)
	var head_age: int = int(head_sample["age"])
	var head_is_male: bool = bool(head_sample["is_male"])

	var group_code: String = _sample_household_group(typology_model, household_groups, head_age, rng, cohort_tracker)
	assert(household_groups.has(group_code) and household_groups[group_code] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] Sampled household group '%s' not defined in 'household_groups'!" % group_code)
	var group_def: Dictionary = household_groups[group_code]

	var head_gender_rule: String = str(group_def["head_gender_rule"])
	if head_gender_rule != "PYRAMID":
		assert(typology_model.has(head_gender_rule) and typology_model[head_gender_rule] is Dictionary,
			"FATAL: [HouseholdCompositionGenerator] Missing head_gender_rule block '%s' in household_typology_model!" % head_gender_rule)
		var split_cfg: Dictionary = typology_model[head_gender_rule]
		var female_prob: float = float(split_cfg["female_parent_prob"])
		head_is_male = not (rng.randf() < female_prob)

	var head_sexuality: Dictionary = _roll_orientation_and_outness(sexuality_cfg, rng)
	var has_spouse: bool = bool(group_def["has_spouse"])
	var force_married: bool = bool(group_def["force_married"])
	var allow_unmarried_partner: bool = bool(group_def["allow_unmarried_partner"])
	var same_sex_marriage_legal: bool = bool(sexuality_cfg["same_sex_marriage_legal"])

	var is_same_sex_couple: bool = false
	if has_spouse and str(head_sexuality["sexual_orientation"]) == "HOMOSEXUAL" and not bool(head_sexuality["is_closeted"]):
		is_same_sex_couple = true
	elif has_spouse and str(head_sexuality["sexual_orientation"]) == "BISEXUAL" and not bool(head_sexuality["is_closeted"]):
		var bi_same_sex_prob: float = float(sexuality_cfg["bisexual_same_sex_partner_prob"])
		is_same_sex_couple = (rng.randf() < bi_same_sex_prob)

	var head_rel_status: String = _resolve_head_relationship_status(
		typology_model, sexuality_cfg, head_age, has_spouse, force_married,
		allow_unmarried_partner, is_same_sex_couple, same_sex_marriage_legal, rng
	)
	var head_is_married: bool = (head_rel_status == "MARRIED")

	var members: Array[Dictionary] = []
	var dispersed_offspring: Array[Dictionary] = []

	members.append({
		"role_in_home": "HEAD",
		"age": head_age,
		"is_male": head_is_male,
		"is_head": true,
		"is_married": head_is_married,
		"relationship_status": head_rel_status,
		"sexual_orientation": head_sexuality["sexual_orientation"],
		"outness_level": head_sexuality["outness_level"],
		"is_closeted": head_sexuality["is_closeted"]
	})

	var partner_age: int = head_age
	var partner_is_male: bool = not head_is_male
	if has_spouse:
		partner_is_male = head_is_male if is_same_sex_couple else (not head_is_male)
		partner_age = _calculate_spouse_age(typology_model, group_def, head_age, head_is_male, rng)
		var partner_sexuality: Dictionary = _resolve_partner_sexuality(sexuality_cfg, is_same_sex_couple, rng)
		members.append({
			"role_in_home": "SPOUSE",
			"age": partner_age,
			"is_male": partner_is_male,
			"is_head": false,
			"is_married": head_is_married,
			"relationship_status": head_rel_status,
			"sexual_orientation": partner_sexuality["sexual_orientation"],
			"outness_level": partner_sexuality["outness_level"],
			"is_closeted": partner_sexuality["is_closeted"]
		})

	var peers_rule: String = str(group_def["peers_rule"])
	if peers_rule != "NONE":
		assert(typology_model.has(peers_rule) and typology_model[peers_rule] is Dictionary,
			"FATAL: [HouseholdCompositionGenerator] Missing peers_rule block '%s' in household_typology_model!" % peers_rule)
		var shared_rules: Dictionary = typology_model[peers_rule]
		var min_peers: int = int(shared_rules["min_peers"])
		var max_peers: int = int(shared_rules["max_peers"])
		var max_diff: int = int(shared_rules["max_age_difference"])
		var max_peer_age: int = int(shared_rules["max_peer_age"])
		var peer_count: int = rng.randi_range(min_peers, max_peers)

		for _i in range(peer_count):
			var p_age: int = _pick_balanced_age_in_range(
				maxi(min_head_age, head_age - max_diff),
				mini(max_peer_age, head_age + max_diff),
				rng,
				cohort_tracker
			)
			var p_male: bool = _pick_balanced_sex_for_age(p_age, 0.5, rng, cohort_tracker)
			var p_sexuality: Dictionary = _roll_orientation_and_outness(sexuality_cfg, rng)
			var p_rel: String = _sample_single_adult_relationship_status(typology_model, sexuality_cfg, p_age, rng)
			members.append({
				"role_in_home": "PEER",
				"age": p_age,
				"is_male": p_male,
				"is_head": false,
				"is_married": (p_rel == "MARRIED"),
				"relationship_status": p_rel,
				"sexual_orientation": p_sexuality["sexual_orientation"],
				"outness_level": p_sexuality["outness_level"],
				"is_closeted": p_sexuality["is_closeted"]
			})

	var children_rule: String = str(group_def["children_rule"])
	if children_rule != "NONE":
		var mother_age: int = _resolve_mother_age(head_age, head_is_male, has_spouse, partner_age, partner_is_male, legal_cfg)
		var require_dependent: bool = (children_rule == "REQUIRE_DEPENDENT")
		var child_result: Dictionary = _generate_children(demographics, mother_age, require_dependent, rng, cohort_tracker)
		members.append_array(child_result["co_resident"])
		dispersed_offspring.append_array(child_result["dispersed"])

	_record_generated_members(cohort_tracker, members)
	return {
		"group_code": group_code,
		"members": members,
		"dispersed_offspring": dispersed_offspring
	}

static func _resolve_mother_age(
	head_age: int,
	head_is_male: bool,
	has_spouse: bool,
	partner_age: int,
	partner_is_male: bool,
	legal_cfg: Dictionary
) -> int:
	if not head_is_male:
		return head_age
	if has_spouse and not partner_is_male:
		return partner_age
	return maxi(int(legal_cfg["majority_head_of_household_age"]), head_age)

static func _roll_orientation_and_outness(sexuality_cfg: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	assert(sexuality_cfg.has("orientations") and sexuality_cfg["orientations"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] sexuality_and_relationships_model missing 'orientations'!")
	var orientations: Dictionary = sexuality_cfg["orientations"]
	var total_w: float = 0.0
	for k in orientations.keys():
		total_w += float(orientations[k]["weight"])
	assert(total_w > 0.0, "FATAL: [HouseholdCompositionGenerator] sexuality orientations total weight must be > 0!")

	var roll: float = rng.randf() * total_w
	var cum: float = 0.0
	var chosen_key: String = ""
	for k in orientations.keys():
		cum += float(orientations[k]["weight"])
		if roll <= cum:
			chosen_key = str(k)
			break
	if chosen_key.is_empty():
		chosen_key = str(orientations.keys().back())

	var entry: Dictionary = orientations[chosen_key]
	var min_out: float = float(entry["outness_min"])
	var max_out: float = float(entry["outness_max"])
	return {
		"sexual_orientation": str(entry["orientation_code"]),
		"outness_level": rng.randf_range(min_out, max_out),
		"is_closeted": bool(entry["is_closeted"])
	}

static func _resolve_partner_sexuality(sexuality_cfg: Dictionary, is_same_sex_couple: bool, rng: RandomNumberGenerator) -> Dictionary:
	if not is_same_sex_couple:
		return _roll_orientation_and_outness(sexuality_cfg, rng)
	var orientations: Dictionary = sexuality_cfg["orientations"]
	assert(orientations.has("HOMOSEXUAL_OPEN"),
		"FATAL: [HouseholdCompositionGenerator] sexuality_and_relationships_model.orientations missing 'HOMOSEXUAL_OPEN'!")
	var entry: Dictionary = orientations["HOMOSEXUAL_OPEN"]
	return {
		"sexual_orientation": str(entry["orientation_code"]),
		"outness_level": rng.randf_range(float(entry["outness_min"]), float(entry["outness_max"])),
		"is_closeted": false
	}

static func _resolve_head_relationship_status(
	typology_model: Dictionary,
	sexuality_cfg: Dictionary,
	head_age: int,
	has_spouse: bool,
	force_married: bool,
	allow_unmarried_partner: bool,
	is_same_sex_couple: bool,
	same_sex_marriage_legal: bool,
	rng: RandomNumberGenerator
) -> String:
	if has_spouse:
		if is_same_sex_couple and not same_sex_marriage_legal:
			return "IN_RELATIONSHIP"
		if force_married:
			return "MARRIED"
		if allow_unmarried_partner:
			var unm_prob: float = float(sexuality_cfg["cohabiting_unmarried_couple_prob"])
			return "IN_RELATIONSHIP" if (rng.randf() < unm_prob) else "MARRIED"
		return "MARRIED"
	return _sample_single_adult_relationship_status(typology_model, sexuality_cfg, head_age, rng)

static func _sample_single_adult_relationship_status(
	typology_model: Dictionary,
	sexuality_cfg: Dictionary,
	age_years: int,
	rng: RandomNumberGenerator
) -> String:
	var base_status: String = _sample_marital_status(typology_model, age_years, rng)
	if base_status in ["NEVER_MARRIED", "DIVORCED", "WIDOWED"]:
		var dating_prob: float = float(sexuality_cfg["non_cohabiting_in_relationship_prob"])
		if rng.randf() < dating_prob:
			return "IN_RELATIONSHIP"
		return "SINGLE" if base_status == "NEVER_MARRIED" else base_status
	return base_status

## Computes the residual deficit multiplier (>1.0 if under-represented, <1.0 if over-represented) for an age
static func _get_age_deficit_multiplier(cohort_tracker: Dictionary, age: int) -> float:
	if cohort_tracker.is_empty():
		return 1.0
	var rules: Dictionary = cohort_tracker["rules"]
	var total_gen: int = int(cohort_tracker["total_generated"])
	if total_gen < int(rules["warmup_min_generated"]):
		return 1.0

	var brackets: Array = cohort_tracker["brackets"]
	for b in brackets:
		if age >= int(b["min_age"]) and age <= int(b["max_age"]):
			var target_share: float = float(b["target_share"])
			var expected: float = float(total_gen) * target_share
			var actual: float = float(int(b["male_count"]) + int(b["female_count"]))
			var ratio: float = (expected + 1.0) / (actual + 1.0)
			return clampf(
				pow(ratio, float(rules["age_deficit_exponent"])),
				float(rules["age_deficit_min"]),
				float(rules["age_deficit_max"])
			)
	return 1.0

## Computes the average deficit multiplier across a range of ages
static func _get_range_deficit_multiplier(cohort_tracker: Dictionary, age_min: int, age_max: int) -> float:
	if cohort_tracker.is_empty():
		return 1.0
	var rules: Dictionary = cohort_tracker["rules"]
	var total_gen_int: int = int(cohort_tracker["total_generated"])
	if total_gen_int < int(rules["warmup_min_generated"]):
		return 1.0

	var brackets: Array = cohort_tracker["brackets"]
	var expected_sum: float = 0.0
	var actual_sum: float = 0.0
	var total_gen: float = float(total_gen_int)

	for b in brackets:
		var b_min: int = int(b["min_age"])
		var b_max: int = int(b["max_age"])
		var overlap_min: int = maxi(age_min, b_min)
		var overlap_max: int = mini(age_max, b_max)
		if overlap_max >= overlap_min:
			var span: float = float(b_max - b_min + 1)
			var frac: float = float(overlap_max - overlap_min + 1) / maxf(1.0, span)
			expected_sum += total_gen * float(b["target_share"]) * frac
			actual_sum += float(int(b["male_count"]) + int(b["female_count"])) * frac

	if expected_sum <= 0.0:
		return 1.0
	var smooth: float = float(rules["range_smoothing"])
	return clampf(
		(expected_sum + smooth) / (actual_sum + smooth),
		float(rules["range_deficit_min"]),
		float(rules["range_deficit_max"])
	)

## Picks an integer age within [min_age, max_age] weighted by each age's residual cohort deficit
static func _pick_balanced_age_in_range(min_age: int, max_age: int, rng: RandomNumberGenerator, cohort_tracker: Dictionary) -> int:
	if min_age >= max_age:
		return min_age
	if cohort_tracker.is_empty() or int(cohort_tracker["total_generated"]) < int(cohort_tracker["rules"]["warmup_min_generated"]):
		return rng.randi_range(min_age, max_age)

	var total_w: float = 0.0
	var weights: PackedFloat32Array = PackedFloat32Array()
	var span: int = max_age - min_age + 1
	weights.resize(span)

	for i in range(span):
		var a: int = min_age + i
		var w: float = _get_age_deficit_multiplier(cohort_tracker, a)
		weights[i] = w
		total_w += w

	var roll: float = rng.randf() * total_w
	var cum: float = 0.0
	for i in range(span):
		cum += weights[i]
		if roll <= cum:
			return min_age + i
	return max_age

## Picks sex for a given age tilted toward whichever sex is below target share in that bracket
static func _pick_balanced_sex_for_age(age: int, base_male_prob: float, rng: RandomNumberGenerator, cohort_tracker: Dictionary) -> bool:
	if cohort_tracker.is_empty():
		return rng.randf() < base_male_prob
	var rules: Dictionary = cohort_tracker["rules"]
	if int(cohort_tracker["total_generated"]) < int(rules["warmup_min_generated"]):
		return rng.randf() < base_male_prob

	var total_gen: float = float(cohort_tracker["total_generated"])
	var s_min: float = float(rules["sex_ratio_min"])
	var s_max: float = float(rules["sex_ratio_max"])
	for b in cohort_tracker["brackets"]:
		if age >= int(b["min_age"]) and age <= int(b["max_age"]):
			var exp_m: float = total_gen * float(b["male_target_share"]) + 1.0
			var exp_f: float = total_gen * float(b["female_target_share"]) + 1.0
			var act_m: float = float(b["male_count"]) + 1.0
			var act_f: float = float(b["female_count"]) + 1.0
			var m_weight: float = base_male_prob * clampf(exp_m / act_m, s_min, s_max)
			var f_weight: float = (1.0 - base_male_prob) * clampf(exp_f / act_f, s_min, s_max)
			return rng.randf() < (m_weight / (m_weight + f_weight))

	return rng.randf() < base_male_prob

## Records generated household members into the residual cohort tracker
static func _record_generated_members(cohort_tracker: Dictionary, members: Array[Dictionary]) -> void:
	if cohort_tracker.is_empty():
		return
	var brackets: Array = cohort_tracker["brackets"]
	for m in members:
		var age: int = int(m["age"])
		var is_male: bool = bool(m["is_male"])
		cohort_tracker["total_generated"] = int(cohort_tracker["total_generated"]) + 1
		for b in brackets:
			if age >= int(b["min_age"]) and age <= int(b["max_age"]):
				if is_male:
					b["male_count"] = int(b["male_count"]) + 1
				else:
					b["female_count"] = int(b["female_count"]) + 1
				break

static func _sample_from_population_pyramid(
	demographics: Dictionary,
	rng: RandomNumberGenerator,
	min_allowed_age: int,
	cohort_tracker: Dictionary = {}
) -> Dictionary:
	var pyramid: Array = demographics["population_pyramid"]
	var eligible: Array = []
	var bracket_weights: Array[float] = []
	var total_weight: float = 0.0

	for bracket in pyramid:
		var max_a: int = int(bracket["max_age"])
		if max_a < min_allowed_age:
			continue
		var min_a: int = maxi(int(bracket["min_age"]), min_allowed_age)
		var mid_a: int = int((min_a + max_a) / 2)
		var base_w: float = float(bracket["male_pct"]) + float(bracket["female_pct"])
		var mult: float = _get_age_deficit_multiplier(cohort_tracker, mid_a)
		var adj_w: float = base_w * mult

		eligible.append(bracket)
		bracket_weights.append(adj_w)
		total_weight += adj_w

	assert(not eligible.is_empty() and total_weight > 0.0,
		"FATAL: [HouseholdCompositionGenerator] No eligible pyramid brackets for min_allowed_age=%d!" % min_allowed_age)

	var roll: float = rng.randf() * total_weight
	var cumulative: float = 0.0
	var chosen: Dictionary = eligible[0]

	for idx in range(eligible.size()):
		cumulative += bracket_weights[idx]
		if roll <= cumulative:
			chosen = eligible[idx]
			break

	var b_min: int = maxi(int(chosen["min_age"]), min_allowed_age)
	var b_max: int = int(chosen["max_age"])
	var resolved_age: int = _pick_balanced_age_in_range(b_min, b_max, rng, cohort_tracker)

	var male_pct: float = float(chosen["male_pct"])
	var female_pct: float = float(chosen["female_pct"])
	var base_male_prob: float = male_pct / (male_pct + female_pct)
	var is_male: bool = _pick_balanced_sex_for_age(resolved_age, base_male_prob, rng, cohort_tracker)

	return { "age": resolved_age, "is_male": is_male }

static func _sample_household_group(
	typology_model: Dictionary,
	household_groups: Dictionary,
	head_age: int,
	rng: RandomNumberGenerator,
	cohort_tracker: Dictionary = {}
) -> String:
	var table: Array = typology_model["types_by_head_age"]
	assert(not table.is_empty(), "FATAL: [HouseholdCompositionGenerator] 'types_by_head_age' must not be empty!")
	var chosen_row: Dictionary = {}

	for row in table:
		if head_age >= int(row["age_min"]) and head_age <= int(row["age_max"]):
			chosen_row = row
			break

	assert(not chosen_row.is_empty(),
		"FATAL: [HouseholdCompositionGenerator] No 'types_by_head_age' row covers head_age=%d!" % head_age)

	var child_deficit: float = 1.0
	var trigger_threshold: float = 1.0
	var boost_max: float = 1.0
	if not cohort_tracker.is_empty():
		var rules: Dictionary = cohort_tracker["rules"]
		child_deficit = _get_range_deficit_multiplier(
			cohort_tracker,
			int(rules["child_deficit_age_min"]),
			int(rules["child_deficit_age_max"])
		)
		trigger_threshold = float(rules["child_deficit_trigger"])
		boost_max = float(rules["child_deficit_boost_max"])

	var weights: Dictionary = chosen_row["weights"]
	var total_w: float = 0.0
	var adj_weights: Dictionary = {}

	for k in weights.keys():
		var key_str: String = str(k)
		assert(household_groups.has(key_str),
			"FATAL: [HouseholdCompositionGenerator] Household group '%s' in types_by_head_age is missing from household_groups!" % key_str)
		var g_def: Dictionary = household_groups[key_str]
		var w: float = float(weights[k])
		if bool(g_def["boost_on_child_deficit"]) and child_deficit > trigger_threshold:
			w *= clampf(child_deficit, 1.0, boost_max)
		adj_weights[key_str] = w
		total_w += w

	assert(total_w > 0.0,
		"FATAL: [HouseholdCompositionGenerator] Total household group weight is 0 for head_age=%d!" % head_age)

	var roll: float = rng.randf() * total_w
	var cum: float = 0.0
	for k in adj_weights.keys():
		cum += float(adj_weights[k])
		if roll <= cum:
			return str(k)

	return str(adj_weights.keys().back())

static func _sample_marital_status(typology_model: Dictionary, head_age: int, rng: RandomNumberGenerator) -> String:
	var rows: Array = typology_model["marital_status_by_head_age"]
	for row in rows:
		if head_age >= int(row["age_min"]) and head_age <= int(row["age_max"]):
			var r: float = rng.randf()
			var m_p: float = float(row["married"])
			var nm_p: float = float(row["never_married"])
			var d_p: float = float(row["divorced"])
			if r < m_p:
				return "MARRIED"
			elif r < m_p + nm_p:
				return "NEVER_MARRIED"
			elif r < m_p + nm_p + d_p:
				return "DIVORCED"
			else:
				return "WIDOWED"
	assert(false, "FATAL: [HouseholdCompositionGenerator] No 'marital_status_by_head_age' row covers age=%d!" % head_age)
	return ""

static func _calculate_spouse_age(
	typology_model: Dictionary,
	group_def: Dictionary,
	head_age: int,
	head_is_male: bool,
	rng: RandomNumberGenerator
) -> int:
	var sp_cfg: Dictionary = typology_model["spousal_age_difference"]
	var mean_diff: float = float(sp_cfg["husband_older_mean"])
	var std_dev: float = float(sp_cfg["husband_older_std_dev"])
	var sp_min: int = int(group_def["spouse_age_min"])
	var sp_max: int = int(group_def["spouse_age_max"])

	var sampled_diff: float = rng.randfn(mean_diff, std_dev)
	var sp_age: int = head_age
	if head_is_male:
		sp_age = int(round(float(head_age) - sampled_diff))
	else:
		sp_age = int(round(float(head_age) + sampled_diff))

	return clampi(sp_age, sp_min, sp_max)

static func _generate_children(
	demographics: Dictionary,
	mother_age: int,
	require_dependent: bool,
	rng: RandomNumberGenerator,
	cohort_tracker: Dictionary = {}
) -> Dictionary:
	var co_resident: Array[Dictionary] = []
	var dispersed: Array[Dictionary] = []

	var legal_cfg: Dictionary = demographics["legal_and_pension_thresholds"]
	var dependent_max_age: int = int(legal_cfg["minimum_school_leaving_age"]) - 1
	var fert_model: Dictionary = demographics["fertility_and_family_model"]
	var sexuality_cfg: Dictionary = demographics["sexuality_and_relationships_model"]
	var parity_cfg: Dictionary = fert_model["parity_distribution"]
	var base_weights: Dictionary = parity_cfg["base_weights"]
	var continuation_p: float = float(parity_cfg["continuation_probability_beyond_4"])
	var abs_max: int = int(parity_cfg["absolute_max_children"])
	var male_birth_prob: float = float(fert_model["male_birth_probability"])

	var maternal_rules: Dictionary = fert_model["maternal_age_rules"]
	var min_m_age: int = int(maternal_rules["min_mother_age_at_birth"])
	var max_m_age: int = int(maternal_rules["max_mother_age_at_birth"])
	var first_birth_dist: Array = maternal_rules["maternal_age_first_birth_distribution"]

	if mother_age < min_m_age:
		return { "co_resident": co_resident, "dispersed": dispersed }

	var deficit_school: float = 1.0
	var rules: Dictionary = cohort_tracker["rules"] if not cohort_tracker.is_empty() else demographics["cohort_balancing_rules"]
	if not cohort_tracker.is_empty():
		deficit_school = _get_range_deficit_multiplier(
			cohort_tracker,
			int(rules["parity_deficit_age_min"]),
			int(rules["parity_deficit_age_max"])
		)

	var target_children: int = 1
	var total_w: float = 0.0
	var adj_parity: Dictionary = {}
	var parity_trigger: float = float(rules["parity_deficit_trigger"])
	var parity_exp_scale: float = float(rules["parity_deficit_exponent_scale"])
	var parity_boost_max: float = float(rules["parity_deficit_boost_max"])

	for k in base_weights.keys():
		var parity_n: int = int(k)
		var w: float = float(base_weights[k])
		if parity_n >= 2 and deficit_school > parity_trigger:
			w *= clampf(pow(deficit_school, parity_exp_scale * float(parity_n - 1)), 1.0, parity_boost_max)
		adj_parity[k] = w
		total_w += w

	var roll: float = rng.randf() * total_w
	var cum: float = 0.0
	for k in adj_parity.keys():
		cum += float(adj_parity[k])
		if roll <= cum:
			target_children = int(k)
			break

	if target_children == 4:
		var adj_cont_p: float = clampf(
			continuation_p * clampf(deficit_school, float(rules["continuation_deficit_min"]), float(rules["continuation_deficit_max"])),
			float(rules["continuation_prob_min"]),
			float(rules["continuation_prob_max"])
		)
		while target_children < abs_max and rng.randf() < adj_cont_p:
			target_children += 1

	var fb_total_w: float = 0.0
	var fb_weights: Array[float] = []
	var fb_exp: float = float(rules["first_birth_deficit_exponent"])
	var fb_min: float = float(rules["first_birth_deficit_min"])
	var fb_max: float = float(rules["first_birth_deficit_max"])

	for row in first_birth_dist:
		var r_min: int = int(row["min_age"])
		var r_max: int = int(row["max_age"])
		var mid_fb: int = int((r_min + r_max) / 2)
		var implied_oldest_child: int = mother_age - mid_fb
		var w: float = float(row["weight"])
		if implied_oldest_child >= 0:
			var age_def: float = _get_age_deficit_multiplier(cohort_tracker, implied_oldest_child)
			w *= clampf(pow(age_def, fb_exp), fb_min, fb_max)
		fb_weights.append(w)
		fb_total_w += w

	var fb_roll: float = rng.randf() * fb_total_w
	var fb_cum: float = 0.0
	var first_birth_age: int = min_m_age

	for idx in range(first_birth_dist.size()):
		fb_cum += fb_weights[idx]
		if fb_roll <= fb_cum:
			var row: Dictionary = first_birth_dist[idx]
			first_birth_age = rng.randi_range(int(row["min_age"]), int(row["max_age"]))
			break

	first_birth_age = mini(first_birth_age, mother_age)

	var twin_p: float = float(fert_model["multiple_birth_rates"]["twin_probability"])
	var triplet_p: float = float(fert_model["multiple_birth_rates"]["triplet_probability"])
	var spacing_cfg: Dictionary = fert_model["birth_spacing"]
	var min_spacing: int = int(spacing_cfg["min_spacing_years"])
	var max_spacing: int = int(spacing_cfg["max_spacing_years"])

	assert(fert_model.has("cohabiting_adult_offspring_retention") and fert_model["cohabiting_adult_offspring_retention"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] fertility_and_family_model missing 'cohabiting_adult_offspring_retention'!")
	var retention_cfg: Dictionary = fert_model["cohabiting_adult_offspring_retention"]
	assert(retention_cfg.has("start_age") and retention_cfg.has("base_leave_rate") and retention_cfg.has("leave_probability_curve") and retention_cfg["leave_probability_curve"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] cohabiting_adult_offspring_retention missing 'start_age', 'base_leave_rate', or 'leave_probability_curve'!")
	assert(retention_cfg.has("stay_prob_min") and retention_cfg.has("stay_prob_max"),
		"FATAL: [HouseholdCompositionGenerator] cohabiting_adult_offspring_retention missing 'stay_prob_min' or 'stay_prob_max'!")
	var retention_start_age: int = int(retention_cfg["start_age"])
	var retention_base_leave: float = float(retention_cfg["base_leave_rate"])
	var retention_curve_spec: Dictionary = retention_cfg["leave_probability_curve"]
	var retention_stay_min: float = float(retention_cfg["stay_prob_min"])
	var retention_stay_max: float = float(retention_cfg["stay_prob_max"])

	var youth_min: int = int(rules["youth_throttle_age_min"])
	var youth_scale: float = float(rules["youth_throttle_scale"])
	var youth_max_leave: float = float(rules["youth_throttle_max_leave_prob"])

	var current_m_age_at_birth: int = first_birth_age
	var spawned_count: int = 0
	var has_dependent_child: bool = false

	while spawned_count < target_children and current_m_age_at_birth <= max_m_age and current_m_age_at_birth <= mother_age:
		var c_age: int = mother_age - current_m_age_at_birth
		var is_twin: bool = (rng.randf() < twin_p)
		var is_triplet: bool = (rng.randf() < triplet_p)
		var birth_size: int = 3 if is_triplet else 2 if is_twin else 1

		for _b in range(birth_size):
			var retain_in_home: bool = true
			var age_mult: float = _get_age_deficit_multiplier(cohort_tracker, c_age)
			if c_age >= retention_start_age:
				var years_past_start: float = float(c_age - retention_start_age)
				var leave_prob: float = clampf(
					retention_base_leave + float(CONDITION_EVALUATOR.transform_measure(years_past_start, retention_curve_spec)),
					0.0,
					1.0
				)
				var stay_prob: float = clampf((1.0 - leave_prob) * age_mult, retention_stay_min, retention_stay_max)
				retain_in_home = (rng.randf() < stay_prob)
			elif c_age >= youth_min:
				var leave_prob: float = clampf((1.0 - age_mult) * youth_scale, 0.0, youth_max_leave)
				retain_in_home = (rng.randf() >= leave_prob)

			var c_is_male: bool = _pick_balanced_sex_for_age(c_age, male_birth_prob, rng, cohort_tracker)
			var c_sexuality: Dictionary = _roll_orientation_and_outness(sexuality_cfg, rng)

			if retain_in_home:
				if c_age <= dependent_max_age:
					has_dependent_child = true
				co_resident.append({
					"role_in_home": "CHILD",
					"age": c_age,
					"is_male": c_is_male,
					"is_head": false,
					"is_married": false,
					"relationship_status": "SINGLE",
					"sexual_orientation": c_sexuality["sexual_orientation"],
					"outness_level": c_sexuality["outness_level"],
					"is_closeted": c_sexuality["is_closeted"]
				})
			else:
				dispersed.append({
					"role_in_home": "DISPERSED_OFFSPRING",
					"age": c_age,
					"is_male": c_is_male,
					"is_head": false,
					"is_married": false,
					"relationship_status": "SINGLE",
					"sexual_orientation": c_sexuality["sexual_orientation"],
					"outness_level": c_sexuality["outness_level"],
					"is_closeted": c_sexuality["is_closeted"]
				})
			spawned_count += 1

		current_m_age_at_birth += rng.randi_range(min_spacing, max_spacing)

	# Guarantee at least one co-resident school-age/dependent child when required by household group
	if require_dependent and not has_dependent_child:
		var max_feasible_dep_age: int = mini(dependent_max_age, mother_age - min_m_age)
		if max_feasible_dep_age >= 0:
			var dep_age: int = _pick_balanced_age_in_range(0, max_feasible_dep_age, rng, cohort_tracker)
			var dep_male: bool = _pick_balanced_sex_for_age(dep_age, male_birth_prob, rng, cohort_tracker)
			var dep_sexuality: Dictionary = _roll_orientation_and_outness(sexuality_cfg, rng)
			co_resident.append({
				"role_in_home": "CHILD",
				"age": dep_age,
				"is_male": dep_male,
				"is_head": false,
				"is_married": false,
				"relationship_status": "SINGLE",
				"sexual_orientation": dep_sexuality["sexual_orientation"],
				"outness_level": dep_sexuality["outness_level"],
				"is_closeted": dep_sexuality["is_closeted"]
			})

	return {
		"co_resident": co_resident,
		"dispersed": dispersed
	}

## Resolves ordinal education attainment using config-driven tier_ranks
static func resolve_citizen_education(
	demographics: Dictionary,
	rng: RandomNumberGenerator,
	age_years: int,
	is_male: bool,
	is_high_density: bool
) -> String:
	var edu_model: Dictionary = demographics["education_attainment_model"]
	assert(edu_model.has("default_code"), "FATAL: [HouseholdCompositionGenerator] education_attainment_model missing 'default_code'!")
	assert(edu_model.has("min_attainment_probability"), "FATAL: [HouseholdCompositionGenerator] education_attainment_model missing 'min_attainment_probability'!")
	assert(edu_model.has("cohort_attainment_rates") and edu_model["cohort_attainment_rates"] is Array,
		"FATAL: [HouseholdCompositionGenerator] education_attainment_model missing 'cohort_attainment_rates' array!")

	var default_code: String = str(edu_model["default_code"]).strip_edges()
	var min_prob: float = float(edu_model["min_attainment_probability"])
	var tier_ranks: Dictionary = get_education_rank_map(demographics)
	var rates: Array = edu_model["cohort_attainment_rates"]
	var min_school_leaving_age: int = int(demographics["legal_and_pension_thresholds"]["minimum_school_leaving_age"])
	if age_years < min_school_leaving_age:
		return default_code

	var matched_row: Dictionary = {}
	for row in rates:
		if age_years >= int(row["age_min"]) and age_years <= int(row["age_max"]):
			matched_row = row
			break

	assert(not matched_row.is_empty(),
		"FATAL: [HouseholdCompositionGenerator] No 'cohort_attainment_rates' row covers age_years=%d!" % age_years)

	var penalty: float = float(matched_row["high_density_penalty"]) if is_high_density else 0.0
	var prob_dict: Dictionary = matched_row["male_probabilities"] if is_male else matched_row["female_probabilities"]

	var candidate_tiers: Array = prob_dict.keys()
	candidate_tiers.sort_custom(func(a, b) -> bool:
		return int(tier_ranks[str(a)]) > int(tier_ranks[str(b)])
	)

	for tier_code in candidate_tiers:
		var code_str: String = str(tier_code)
		var p: float = maxf(min_prob, float(prob_dict[code_str]) - penalty)
		if rng.randf() < p:
			return code_str

	return default_code

## Resolves a citizen's demographic cohort and labor market participation branch
static func resolve_citizen_demographics(
	demographics: Dictionary,
	rng: RandomNumberGenerator,
	age_years: int,
	is_male: bool,
	unemp_rate: float,
	edu_code: String,
	is_married: bool,
	youngest_child_age: int = -1
) -> Dictionary:
	assert(demographics.has("cohort_profiles") and demographics["cohort_profiles"] is Array,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'cohort_profiles'!")
	assert(demographics.has("labor_market_profiles") and demographics["labor_market_profiles"] is Dictionary,
		"FATAL: [HouseholdCompositionGenerator] demographics missing 'labor_market_profiles'!")

	var cohorts: Array = demographics["cohort_profiles"]
	var labor_profiles: Dictionary = demographics["labor_market_profiles"]
	var thresholds: Dictionary = demographics["legal_and_pension_thresholds"]
	var pen_age: int = int(thresholds["pension_age_male"] if is_male else thresholds["pension_age_female"])

	var chosen_cohort: Dictionary = {}
	for c in cohorts:
		var c_min: int = int(c["age_min"]) if not (c.has("age_min_dynamic") and c["age_min_dynamic"] == "pension_age") else pen_age
		var c_max: int = int(c["age_max"]) if not (c.has("age_max_dynamic") and c["age_max_dynamic"] == "pension_age") else (pen_age - 1)
		if age_years >= c_min and age_years <= c_max:
			chosen_cohort = c
			break

	assert(not chosen_cohort.is_empty(),
		"FATAL: [HouseholdCompositionGenerator] No 'cohort_profiles' entry covers age_years=%d!" % age_years)

	var strategy: String = str(chosen_cohort["strategy"])
	var profile_data: Dictionary = {}

	match strategy:
		"FIXED":
			profile_data = chosen_cohort
		"PROBABILISTIC":
			var prob: float = float(chosen_cohort["condition_probability"])
			profile_data = chosen_cohort["if_true"] if (rng.randf() < prob) else chosen_cohort["if_false"]
		"LABOR_MARKET":
			var participates_in_formal_labor: bool = true
			if not is_male:
				var part_mods: Dictionary = demographics["fertility_and_family_model"]["female_labor_participation_modifiers"]
				var base_rate: float = float(part_mods["base_married_rate"] if is_married else part_mods["base_unmarried_rate"])

				if youngest_child_age >= 0:
					assert(part_mods.has("childcare_penalty_curve") and part_mods["childcare_penalty_curve"] is Dictionary,
						"FATAL: [HouseholdCompositionGenerator] female_labor_participation_modifiers missing 'childcare_penalty_curve'!")
					var care_cfg: Dictionary = part_mods["childcare_penalty_curve"]
					assert(care_cfg.has("max_dependent_age") and care_cfg.has("base_multiplier") and care_cfg.has("min_multiplier") and care_cfg.has("max_multiplier") and care_cfg.has("curve_spec") and care_cfg["curve_spec"] is Dictionary,
						"FATAL: [HouseholdCompositionGenerator] childcare_penalty_curve missing required keys!")
					if youngest_child_age <= int(care_cfg["max_dependent_age"]):
						var care_mult: float = float(care_cfg["base_multiplier"]) + float(CONDITION_EVALUATOR.transform_measure(float(youngest_child_age), care_cfg["curve_spec"]))
						base_rate *= clampf(care_mult, float(care_cfg["min_multiplier"]), float(care_cfg["max_multiplier"]))
				assert(part_mods.has("education_boost_curve") and part_mods["education_boost_curve"] is Dictionary,
					"FATAL: [HouseholdCompositionGenerator] female_labor_participation_modifiers missing 'education_boost_curve'!")
				var boost_cfg: Dictionary = part_mods["education_boost_curve"]
				assert(boost_cfg.has("base_multiplier") and boost_cfg.has("curve_spec") and boost_cfg["curve_spec"] is Dictionary,
					"FATAL: [HouseholdCompositionGenerator] education_boost_curve missing 'base_multiplier' or 'curve_spec'!")
				var tier_ranks: Dictionary = get_education_rank_map(demographics)
				assert(tier_ranks.has(edu_code),
					"FATAL: [HouseholdCompositionGenerator] education_attainment_model.tier_ranks missing '%s'!" % edu_code)
				var edu_rank: float = float(tier_ranks[edu_code])
				var boost_mult: float = float(boost_cfg["base_multiplier"]) + float(CONDITION_EVALUATOR.transform_measure(edu_rank, boost_cfg["curve_spec"]))
				base_rate *= boost_mult

				if rng.randf() > base_rate:
					participates_in_formal_labor = false

			if not participates_in_formal_labor:
				assert(labor_profiles.has("homemaker_profile"),
					"FATAL: [HouseholdCompositionGenerator] labor_market_profiles missing 'homemaker_profile'!")
				profile_data = labor_profiles["homemaker_profile"]
			elif rng.randf() < unemp_rate:
				profile_data = chosen_cohort["unemployed_branch"]
			else:
				assert(labor_profiles.has("worker_seeker_profile"),
					"FATAL: [HouseholdCompositionGenerator] labor_market_profiles missing 'worker_seeker_profile'!")
				profile_data = labor_profiles["worker_seeker_profile"]
		_:
			assert(false, "FATAL: [HouseholdCompositionGenerator] Unknown cohort strategy '%s'!" % strategy)

	return {
		"age": age_years,
		"occupation": str(profile_data["role"]),
		"anchor_category": str(profile_data["anchor_category"]),
		"contract_class": str(profile_data["contract_class"]),
		"weekly_hours": float(profile_data["weekly_hours"]),
		"compensation_rate": float(profile_data["compensation_rate"])
	}