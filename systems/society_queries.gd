# res://systems/society_queries.gd
class_name SocietyQueries
extends RefCounted

const IntelManagerScript = preload("res://systems/multilayer_info_loop/intel_manager.gd")
const CalendarHelperScript = preload("res://systems/calendar_helper.gd")

## Returns an inspectable dossier for an establishment, applying continuous 0-100 Fog-of-War masking when player_context is supplied
static func get_establishment_docket(estab_id: int, current_sim_day: int = 0, player_context: Dictionary = {}) -> Dictionary:
	assert(estab_id > 0, "FATAL: [SocietyQueries] estab_id must be a positive integer.")

	# 1. Base metadata
	var base_rows = DBManager.query_rows("""
		SELECT 
			e.establishment_id,
			e.name,
			e.district_id,
			d.display_name AS district_name,
			d.grid_x,
			d.grid_z,
			e.owner_org_id,
			o.display_name AS owner_org_name,
			e.unit_door_number,
			l_cat.code AS category_code,
			l_cat.title AS category_title,
			e.capacity,
			e.is_vacant
		FROM establishments e
		JOIN districts d ON e.district_id = d.district_id
		LEFT JOIN organizations o ON e.owner_org_id = o.org_id
		JOIN system_labels l_cat ON e.category_id = l_cat.label_id
		WHERE e.establishment_id = %d;
	""" % estab_id)
	if base_rows.is_empty():
		return {}

	var docket: Dictionary = base_rows[0]
	var cat_code: String = docket["category_code"]

	if current_sim_day <= 0:
		current_sim_day = CalendarHelperScript.get_current_sim_day()

	var apply_fow: bool = not player_context.is_empty()
	var known_res_lookup: Dictionary = {}
	var known_hh_lookup: Dictionary = {}
	var estab_score: float = 100.0
	var ws_ref = player_context.get("world_state", null)
	var observers_ref = player_context.get("observers", null)

	if apply_fow:
		var intel: Dictionary = _resolve_crew_intel_sets(player_context)
		known_res_lookup = intel["known_residents"]
		known_hh_lookup = intel["known_households"]
		var own_estabs: Dictionary = intel["own_establishments"]

		if own_estabs.has(estab_id):
			estab_score = 100.0
		elif ws_ref is Dictionary and observers_ref is Array:
			estab_score = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "ESTABLISHMENT", str(estab_id))
		else:
			estab_score = 0.0

		if not IntelManagerScript.is_field_exposed(estab_score, "ESTABLISHMENT", "capacity"):
			docket["capacity"] = null
			docket["owner_org_id"] = ""
			docket["owner_org_name"] = "UI_INTEL_UNKNOWN"

	docket["intel_score"] = estab_score
	var all_staff_exposed: bool = not apply_fow or IntelManagerScript.is_field_exposed(estab_score, "ESTABLISHMENT", "employees.all")
	var all_residents_exposed: bool = not apply_fow or IntelManagerScript.is_field_exposed(estab_score, "ESTABLISHMENT", "residents.all")
	var pay_exposed_by_estab: bool = not apply_fow or IntelManagerScript.is_field_exposed(estab_score, "ESTABLISHMENT", "market_catchment")

	# 2. Branch: Residential Unit
	if cat_code == "RESIDENTIAL_UNIT":
		var hh_rows: Array = DBManager.query_rows("""
			SELECT 
				h.household_id,
				h.head_resident_id,
				l_res.title AS residence_type,
				h.wealth_bracket_id,
				l_eth.title AS ethnicity,
				l_rel.title AS religion,
				e_pub.name AS local_pub_name
			FROM households h
			JOIN system_labels l_res ON h.residence_type_id = l_res.label_id
			JOIN system_labels l_eth ON h.ethnicity_id = l_eth.label_id
			JOIN system_labels l_rel ON h.religion_id = l_rel.label_id
			LEFT JOIN residents r_head ON h.head_resident_id = r_head.resident_id
			LEFT JOIN establishments e_pub ON r_head.local_pub_id = e_pub.establishment_id
			WHERE h.establishment_id = %d AND h.valid_to IS NULL;
		""" % estab_id)

		var res_rows: Array = DBManager.query_rows("""
			SELECT 
				r.resident_id,
				r.household_id,
				r.first_name || ' ' || r.current_surname AS full_name,
				l_gen.code AS gender_code,
				l_gen.title AS gender,
				CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
				l_edu.title AS education,
				l_role.title AS occupation,
				c.compensation_rate * c.weekly_hours AS weekly_wage,
				r.church_id,
				e_church.name AS church_name,
				r.local_pub_id,
				e_pub.name AS local_pub_name,
				r.openness,
				r.conscientiousness,
				r.extraversion,
				r.agreeableness,
				r.neuroticism
			FROM residents r
			JOIN households h ON r.household_id = h.household_id
			JOIN system_labels l_gen ON r.gender_id = l_gen.label_id
			JOIN system_labels l_edu ON r.education_level_id = l_edu.label_id
			LEFT JOIN establishments e_church ON r.church_id = e_church.establishment_id
			LEFT JOIN establishments e_pub ON r.local_pub_id = e_pub.establishment_id
			LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
			LEFT JOIN system_labels l_role ON c.role_title_id = l_role.label_id
			WHERE h.establishment_id = %d AND r.dod IS NULL;
		""" % [current_sim_day, estab_id])

		var any_occupant_known: bool = all_residents_exposed
		if apply_fow:
			var masked_residents: Array = []
			for row in res_rows:
				var r_id: int = int(row.get("resident_id", 0))
				var hh_id: int = int(row.get("household_id", 0))
				var res_score: float = 0.0
				if ws_ref is Dictionary and observers_ref is Array and r_id > 0:
					res_score = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "RESIDENT", str(r_id))
				var is_known: bool = all_residents_exposed or known_res_lookup.has(r_id) or known_hh_lookup.has(hh_id) or IntelManagerScript.is_entity_known(res_score, "RESIDENT")
				if is_known:
					any_occupant_known = true
					var clear_row: Dictionary = row.duplicate()
					clear_row["is_masked"] = false
					if not pay_exposed_by_estab and not known_res_lookup.has(r_id) and not known_hh_lookup.has(hh_id) and not IntelManagerScript.is_field_exposed(res_score, "RESIDENT", "hourly_wage"):
						clear_row["weekly_wage"] = null
					masked_residents.append(clear_row)
			res_rows = masked_residents

		if apply_fow and not any_occupant_known and not hh_rows.is_empty():
			var masked_hh: Array = []
			for h_row in hh_rows:
				var m_h: Dictionary = h_row.duplicate()
				m_h["ethnicity"] = "UI_INTEL_UNKNOWN"
				m_h["religion"] = "UI_INTEL_UNKNOWN"
				m_h["local_pub_name"] = "UI_INTEL_UNKNOWN"
				m_h["is_masked"] = true
				masked_hh.append(m_h)
			hh_rows = masked_hh

		docket["household"] = hh_rows
		docket["residents"] = res_rows

	# 3. Branch: Commercial, Industrial, or Civic Anchor
	else:
		var emp_rows: Array = DBManager.query_rows("""
			SELECT 
				r.resident_id,
				r.household_id,
				r.first_name || ' ' || r.current_surname AS full_name,
				l_role.title AS role_title,
				l_class.title AS contract_class,
				l_sch.title AS schedule_window,
				c.weekly_hours,
				c.compensation_rate,
				(c.weekly_hours * c.compensation_rate) AS weekly_pay
			FROM livelihood_contracts c
			JOIN residents r ON c.resident_id = r.resident_id
			JOIN system_labels l_role ON c.role_title_id = l_role.label_id
			JOIN system_labels l_class ON c.contract_class_id = l_class.label_id
			JOIN system_labels l_sch ON c.schedule_window_id = l_sch.label_id
			WHERE c.employer_establishment_id = %d AND c.valid_to IS NULL AND r.dod IS NULL;
		""" % estab_id)

		if apply_fow:
			var masked_emps: Array = []
			for emp in emp_rows:
				var r_id: int = int(emp.get("resident_id", 0))
				var hh_id: int = int(emp.get("household_id", 0))
				var res_score: float = 0.0
				if ws_ref is Dictionary and observers_ref is Array and r_id > 0:
					res_score = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "RESIDENT", str(r_id))
				var is_known: bool = all_staff_exposed or known_res_lookup.has(r_id) or known_hh_lookup.has(hh_id) or IntelManagerScript.is_entity_known(res_score, "RESIDENT")
				if is_known:
					var clear_emp: Dictionary = emp.duplicate()
					clear_emp["is_masked"] = false
					if not pay_exposed_by_estab and not known_res_lookup.has(r_id) and not known_hh_lookup.has(hh_id) and not IntelManagerScript.is_field_exposed(res_score, "RESIDENT", "hourly_wage"):
						clear_emp["weekly_pay"] = null
						clear_emp["compensation_rate"] = 0.0
					masked_emps.append(clear_emp)
			emp_rows = masked_emps

		docket["employees"] = emp_rows

		# Market Catchment (Surrounding 9 Chebyshev blocks) — gated by ESTABLISHMENT threshold
		if not apply_fow or IntelManagerScript.is_field_exposed(estab_score, "ESTABLISHMENT", "market_catchment"):
			var gx: int = int(docket["grid_x"])
			var gz: int = int(docket["grid_z"])
			var catchment = DBManager.query_rows("""
				SELECT 
					COUNT(DISTINCT r.resident_id) AS total_catchment_population,
					COUNT(DISTINCT h.household_id) AS total_catchment_households,
					ROUND(AVG(d.base_disposable_income), 2) AS avg_neighbor_disposable_income
				FROM districts d
				JOIN establishments e ON d.district_id = e.district_id
				JOIN households h ON e.establishment_id = h.establishment_id
				JOIN residents r ON h.household_id = r.household_id
				WHERE r.dod IS NULL
				  AND d.grid_x BETWEEN %d AND %d
				  AND d.grid_z BETWEEN %d AND %d;
			""" % [gx - 1, gx + 1, gz - 1, gz + 1])

			docket["market_catchment"] = catchment[0] if not catchment.is_empty() else {}
		else:
			docket["market_catchment"] = {}

	return docket

## Resolves 1st-degree known residents, crew households, and own home/work establishments while blocking 2nd-degree leaks
static func _resolve_crew_intel_sets(player_context: Dictionary) -> Dictionary:
	var crew_ids: Array[int] = []
	for raw_id in player_context.get("crew_resident_ids", []):
		var id_int: int = int(raw_id)
		if id_int > 0 and not crew_ids.has(id_int):
			crew_ids.append(id_int)

	var known_residents: Dictionary = {}
	var known_households: Dictionary = {}
	var own_establishments: Dictionary = {}

	if crew_ids.is_empty():
		return {
			"known_residents": known_residents,
			"known_households": known_households,
			"own_establishments": own_establishments
		}

	var id_strings: Array[String] = []
	for c_id in crew_ids:
		known_residents[c_id] = true
		id_strings.append(str(c_id))
	var in_clause: String = ", ".join(id_strings)

	# 1. Crew members' own households and home establishments
	var crew_hh_rows: Array = DBManager.query_rows("""
		SELECT r.household_id, h.establishment_id
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		WHERE r.resident_id IN (%s);
	""" % in_clause)
	var hh_id_strings: Array[String] = []
	for row in crew_hh_rows:
		var hh_id: int = int(row["household_id"])
		known_households[hh_id] = true
		own_establishments[int(row["establishment_id"])] = true
		if hh_id > 0 and not hh_id_strings.has(str(hh_id)):
			hh_id_strings.append(str(hh_id))

	if not hh_id_strings.is_empty():
		var co_res_rows: Array = DBManager.query_rows("""
			SELECT resident_id
			FROM residents
			WHERE household_id IN (%s) AND dod IS NULL;
		""" % ", ".join(hh_id_strings))
		for cr in co_res_rows:
			var co_id: int = int(cr.get("resident_id", 0))
			if co_id > 0:
				known_residents[co_id] = true

	# 2. Crew members' active workplaces
	var crew_work_rows: Array = DBManager.query_rows("""
		SELECT employer_establishment_id
		FROM livelihood_contracts
		WHERE resident_id IN (%s) AND valid_to IS NULL AND employer_establishment_id IS NOT NULL;
	""" % in_clause)
	for row in crew_work_rows:
		var work_est_id: int = int(row.get("employer_establishment_id", 0))
		if work_est_id > 0:
			own_establishments[work_est_id] = true

	# 3. Strict 1st-degree social_relationships from crew members (blocks 2nd-degree family acquaintances)
	var direct_edges: Array = DBManager.query_rows("""
		SELECT DISTINCT to_resident_id
		FROM social_relationships
		WHERE from_resident_id IN (%s) AND valid_to IS NULL;
	""" % in_clause)
	for edge in direct_edges:
		var target_id: int = int(edge.get("to_resident_id", 0))
		if target_id > 0:
			known_residents[target_id] = true

	return {
		"known_residents": known_residents,
		"known_households": known_households,
		"own_establishments": own_establishments
	}

## Returns 1st-degree known contacts (kin, co-residents, and knowledge_pool acquaintances) for the crew, excluding 2nd-degree leaks
static func get_known_contacts_for_crew(player_context: Dictionary, current_sim_day: int = 29219) -> Array[Dictionary]:
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	var crew_set: Dictionary = {}
	var id_strings: Array[String] = []
	for raw_id in player_context.get("crew_resident_ids", []):
		var c_id: int = int(raw_id)
		if c_id > 0 and not crew_set.has(c_id):
			crew_set[c_id] = true
			id_strings.append(str(c_id))

	if id_strings.is_empty():
		return []

	var in_clause: String = ", ".join(id_strings)
	var candidate_ids: Dictionary = {}

	# A. Co-residents sharing a household with any crew member
	var co_res_rows: Array = DBManager.query_rows("""
		SELECT DISTINCT r2.resident_id
		FROM residents r1
		JOIN residents r2 ON r1.household_id = r2.household_id
		WHERE r1.resident_id IN (%s) AND r2.dod IS NULL;
	""" % in_clause)
	for row in co_res_rows:
		var r_id: int = int(row["resident_id"])
		if not crew_set.has(r_id):
			candidate_ids[r_id] = "HOUSEHOLD"

	# Resolve crew member first names for multi-crew contact/kin attribution
	var crew_name_rows: Array = DBManager.query_rows("""
		SELECT resident_id, first_name
		FROM residents
		WHERE resident_id IN (%s);
	""" % in_clause)
	var crew_first_names: Dictionary = {}
	for cn in crew_name_rows:
		crew_first_names[int(cn["resident_id"])] = str(cn.get("first_name", ""))

	var links_by_contact: Dictionary = {}
	var add_contact_link := func(contact_id: int, crew_id: int, rel_label: String) -> void:
		if contact_id <= 0 or crew_set.has(contact_id):
			return
		if not links_by_contact.has(contact_id):
			links_by_contact[contact_id] = []
		var c_first: String = str(crew_first_names.get(crew_id, ""))
		var tag: String = "%s (%s)" % [rel_label, c_first] if not c_first.is_empty() else rel_label
		if not links_by_contact[contact_id].has(tag):
			links_by_contact[contact_id].append(tag)

	for row in co_res_rows:
		var r_id: int = int(row["resident_id"])
		if not crew_set.has(r_id):
			add_contact_link.call(r_id, 0, "HOUSEHOLD")

	# B. Bidirectional 1st-degree social_relationships for ALL crew members (strictly 1 hop)
	var edge_rows: Array = DBManager.query_rows("""
		SELECT
			sr.from_resident_id AS crew_id,
			sr.to_resident_id AS other_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		WHERE sr.from_resident_id IN (%s) AND sr.valid_to IS NULL
		UNION
		SELECT
			sr.to_resident_id AS crew_id,
			sr.from_resident_id AS other_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		WHERE sr.to_resident_id IN (%s) AND sr.valid_to IS NULL;
	""" % [in_clause, in_clause])
	for row in edge_rows:
		var c_id: int = int(row.get("crew_id", 0))
		var t_id: int = int(row.get("other_id", 0))
		if not crew_set.has(t_id):
			if not candidate_ids.has(t_id):
				candidate_ids[t_id] = str(row.get("rel_code", "CONTACT"))
			add_contact_link.call(t_id, c_id, str(row.get("rel_title", row.get("rel_code", "CONTACT"))))

	# C. Continuous 0-100 knowledge_pools contacts meeting RESIDENT discovery threshold
	var ws_ref = player_context.get("world_state", null)
	var observers_ref = player_context.get("observers", null)
	if ws_ref is Dictionary and observers_ref is Array:
		var res_pools: Dictionary = ws_ref.get("knowledge_pools", {}).get("RESIDENT", {})
		var seen_subjects: Dictionary = {}
		for obs in observers_ref:
			var obs_id: String = str(obs.get("observer_id", ""))
			var dossier = res_pools.get(obs_id, null)
			if not (dossier is Dictionary):
				continue
			for target_key in dossier.keys():
				var tk_str := str(target_key)
				if tk_str.begins_with("RESIDENT:"):
					var subj_id_str := tk_str.trim_prefix("RESIDENT:")
					if subj_id_str.is_valid_int() and not seen_subjects.has(subj_id_str):
						seen_subjects[subj_id_str] = true
						var k_id: int = int(subj_id_str)
						if k_id > 0 and not crew_set.has(k_id) and not candidate_ids.has(k_id):
							var score: float = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "RESIDENT", subj_id_str)
							if IntelManagerScript.is_entity_known(score, "RESIDENT"):
								candidate_ids[k_id] = "INTRODUCED"

	if candidate_ids.is_empty():
		return []

	var contact_id_strs: Array[String] = []
	for c_id in candidate_ids.keys():
		contact_id_strs.append(str(c_id))

	var rows: Array = DBManager.query_rows("""
		SELECT 
			r.resident_id,
			r.household_id,
			h.establishment_id,
			e.name AS home_address,
			e.district_id,
			d.display_name AS district_name,
			r.first_name || ' ' || r.current_surname AS full_name,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			l_role.title AS occupation
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		JOIN districts d ON e.district_id = d.district_id
		LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
		LEFT JOIN system_labels l_role ON c.role_title_id = l_role.label_id
		WHERE r.resident_id IN (%s) AND r.dod IS NULL
		ORDER BY r.current_surname ASC, r.first_name ASC;
	""" % [effective_day, ", ".join(contact_id_strs)])

	var contacts: Array[Dictionary] = []
	for row in rows:
		var r_id: int = int(row["resident_id"])
		var entry: Dictionary = row.duplicate()
		entry["relationship_source"] = candidate_ids.get(r_id, "CONTACT")
		var link_tags: Array = links_by_contact.get(r_id, [])
		entry["crew_links_summary"] = ", ".join(link_tags) if not link_tags.is_empty() else ""
		contacts.append(entry)

	return contacts

## Builds a HierarchyNavigator-compatible Family & Associate tree across ALL crew members
static func get_crew_social_and_kinship_hierarchy(player_context: Dictionary, current_sim_day: int = 0) -> Dictionary:
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	var crew_ids: Array[int] = []
	var id_strings: Array[String] = []
	for raw_id in player_context.get("crew_resident_ids", []):
		var c_id: int = int(raw_id)
		if c_id > 0 and not crew_ids.has(c_id):
			crew_ids.append(c_id)
			id_strings.append(str(c_id))

	var root_node: Dictionary = {
		"node_id": "NETWORK:CREW_KIN_AND_ASSOCIATES",
		"parent_id": "",
		"depth": 0,
		"node_type": "KNOWN",
		"entity_scope": "ORG",
		"entity_id": "",
		"label_text": "UI_HIERARCHY_KIN_AND_ASSOCIATES",
		"sublabel_text": "%d Operatives" % crew_ids.size(),
		"badge_token": "INTEL_STATUS_VERIFIED",
		"detail_route": "",
		"drillable": false,
		"metrics": {},
		"feedback_digests": [],
		"children": []
	}
	if id_strings.is_empty():
		return root_node

	var in_clause: String = ", ".join(id_strings)
	var crew_rows: Array = DBManager.query_rows("""
		SELECT
			r.resident_id,
			r.first_name || ' ' || r.current_surname AS full_name,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			e.name AS home_address
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		WHERE r.resident_id IN (%s)
		ORDER BY r.resident_id ASC;
	""" % [effective_day, in_clause])

	var rel_rows: Array = DBManager.query_rows("""
		SELECT
			sr.from_resident_id AS crew_id,
			sr.to_resident_id AS target_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title,
			r.first_name || ' ' || r.current_surname AS full_name,
			r.dod,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			e.name AS home_address,
			l_role.title AS occupation
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		JOIN residents r ON sr.to_resident_id = r.resident_id
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
		LEFT JOIN system_labels l_role ON c.role_title_id = l_role.label_id
		WHERE sr.from_resident_id IN (%s) AND sr.valid_to IS NULL
		UNION
		SELECT
			sr.to_resident_id AS crew_id,
			sr.from_resident_id AS target_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title,
			r.first_name || ' ' || r.current_surname AS full_name,
			r.dod,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			e.name AS home_address,
			l_role.title AS occupation
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		JOIN residents r ON sr.from_resident_id = r.resident_id
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
		LEFT JOIN system_labels l_role ON c.role_title_id = l_role.label_id
		WHERE sr.to_resident_id IN (%s) AND sr.valid_to IS NULL;
	""" % [effective_day, in_clause, effective_day, in_clause])

	const NON_KIN_CODES: Array[String] = [
		"CIVIC_PEER", "DRINKING_MATE", "CONGREGATIONAL", "WORK_COLLEAGUE", "ACQUAINTANCE", "CONTACT"
	]

	var kin_by_crew: Dictionary = {}
	var assoc_by_crew: Dictionary = {}
	var seen_pair: Dictionary = {}

	for rr in rel_rows:
		var c_id: int = int(rr.get("crew_id", 0))
		var t_id: int = int(rr.get("target_id", 0))
		if c_id <= 0 or t_id <= 0 or c_id == t_id:
			continue
		var pair_key := "%d:%d:%s" % [c_id, t_id, str(rr.get("rel_code", ""))]
		if seen_pair.has(pair_key):
			continue
		seen_pair[pair_key] = true

		var rel_code: String = str(rr.get("rel_code", "")).to_upper()
		var rel_title: String = str(rr.get("rel_title", rel_code))
		var t_name: String = str(rr.get("full_name", ""))
		var is_deceased: bool = rr.get("dod", null) != null
		var occ: String = str(rr.get("occupation", ""))
		var addr: String = str(rr.get("home_address", ""))
		var sub_parts: PackedStringArray = [rel_title]
		if is_deceased:
			sub_parts.append(TranslationServer.translate("UI_VITAL_DEATH"))
		elif not occ.is_empty():
			sub_parts.append(occ)
		if not addr.is_empty():
			sub_parts.append(addr)

		var is_assoc: bool = NON_KIN_CODES.has(rel_code)
		var leaf_node: Dictionary = {
			"node_id": "%s:%d:%d" % ["ASSOC" if is_assoc else "KIN", c_id, t_id],
			"parent_id": "%s_GRP:%d" % ["ASSOC" if is_assoc else "KIN", c_id],
			"depth": 3,
			"node_type": "KNOWN",
			"entity_scope": "RESIDENT",
			"entity_id": "" if is_deceased else str(t_id),
			"label_text": t_name,
			"sublabel_text": " • ".join(sub_parts),
			"badge_token": "INTEL_STATUS_VERIFIED",
			"detail_route": "" if is_deceased else ("OPERATIVE_DETAIL" if crew_ids.has(t_id) else "CONTACT_DETAIL"),
			"drillable": not is_deceased,
			"metrics": {},
			"feedback_digests": [],
			"children": []
		}
		if is_assoc:
			if not assoc_by_crew.has(c_id):
				assoc_by_crew[c_id] = []
			assoc_by_crew[c_id].append(leaf_node)
		else:
			if not kin_by_crew.has(c_id):
				kin_by_crew[c_id] = []
			kin_by_crew[c_id].append(leaf_node)

	for cr in crew_rows:
		var c_id: int = int(cr.get("resident_id", 0))
		var c_name: String = str(cr.get("full_name", ""))
		var kin_list: Array = kin_by_crew.get(c_id, [])
		var assoc_list: Array = assoc_by_crew.get(c_id, [])

		var crew_node: Dictionary = {
			"node_id": "CREW_NET:%d" % c_id,
			"parent_id": root_node["node_id"],
			"depth": 1,
			"node_type": "KNOWN",
			"entity_scope": "RESIDENT",
			"entity_id": str(c_id),
			"label_text": c_name,
			"sublabel_text": "%d Kin • %d Associates" % [kin_list.size(), assoc_list.size()],
			"badge_token": "INTEL_STATUS_VERIFIED",
			"detail_route": "OPERATIVE_DETAIL",
			"drillable": true,
			"metrics": {},
			"feedback_digests": [],
			"children": []
		}

		var kin_branch: Dictionary = {
			"node_id": "KIN_GRP:%d" % c_id,
			"parent_id": crew_node["node_id"],
			"depth": 2,
			"node_type": "KNOWN",
			"entity_scope": "GROUP",
			"entity_id": "",
			"label_text": "UI_SEC_FAMILY_LINEAGES",
			"sublabel_text": "%d" % kin_list.size(),
			"badge_token": "",
			"detail_route": "",
			"drillable": false,
			"metrics": {},
			"feedback_digests": [],
			"children": kin_list
		}
		crew_node["children"].append(kin_branch)

		var assoc_branch: Dictionary = {
			"node_id": "ASSOC_GRP:%d" % c_id,
			"parent_id": crew_node["node_id"],
			"depth": 2,
			"node_type": "KNOWN",
			"entity_scope": "GROUP",
			"entity_id": "",
			"label_text": "UI_HDR_KNOWN_CONTACTS",
			"sublabel_text": "%d" % assoc_list.size(),
			"badge_token": "",
			"detail_route": "",
			"drillable": false,
			"metrics": {},
			"feedback_digests": [],
			"children": assoc_list
		}
		crew_node["children"].append(assoc_branch)

		root_node["children"].append(crew_node)

	return root_node

## Ensures reciprocal household peer/family edges exist in social_relationships for all living members of a household
static func ensure_household_kinship_edges(household_id: int, sim_start_day: int = 0) -> void:
	assert(household_id > 0, "FATAL: [SocietyQueries] household_id must be positive.")
	var effective_start_day: int = sim_start_day if sim_start_day > 0 else CalendarHelperScript.get_simulation_start_day()
	var members: Array = DBManager.query_rows("""
		SELECT resident_id
		FROM residents
		WHERE household_id = %d AND dod IS NULL;
	""" % household_id)

	if members.size() <= 1:
		return

	var rel_family_id: int = DBManager.get_label_id("RELATIONSHIP_TYPE", "HOUSEHOLD_PEER")
	var reason_id: int = DBManager.get_label_id("CHANGE_REASON", "WORLD_GENERATION")
	var statements: Array[String] = []

	for i in range(members.size()):
		for j in range(members.size()):
			if i == j:
				continue
			var a: int = int(members[i]["resident_id"])
			var b: int = int(members[j]["resident_id"])
			statements.append("""
				INSERT OR IGNORE INTO social_relationships (
					from_resident_id, to_resident_id, relationship_type_id,
					context_establishment_id, affinity_score, valid_from, valid_to, change_reason_id
				) VALUES (%d, %d, %d, NULL, 0.90, %d, NULL, %d);
			""" % [a, b, rel_family_id, effective_start_day, reason_id])

	if not statements.is_empty():
		DBManager.execute_batch(statements)

## Queries the active living contracted workforce headcount for an establishment
static func get_establishment_headcount(estab_id: int) -> int:
	assert(estab_id > 0, "FATAL: [SocietyQueries] estab_id must be a positive integer.")

	var rows = DBManager.query_rows("""
		SELECT COUNT(*) AS staff_count
		FROM livelihood_contracts c
		JOIN residents r ON c.resident_id = r.resident_id
		WHERE c.employer_establishment_id = %d
		  AND c.valid_to IS NULL
		  AND r.dod IS NULL;
	""" % estab_id)

	if rows.is_empty():
		return 0
	return int(rows[0].get("staff_count", 0))

## Queries the database for eligible young adult kinship clusters within a district using temporal DOB bounds
static func find_kinship_crew_candidates(district_id: String, min_age: int = 18, max_age: int = 26, current_sim_day: int = 0) -> Array:
	assert(not district_id.is_empty(), "FATAL: [SocietyQueries] district_id cannot be empty.")
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	
	var dob_max: int = effective_day - int(round(float(min_age) * 365.25))
	var dob_min: int = effective_day - int(round(float(max_age + 1) * 365.25))

	var sql := """
		SELECT 
			r.resident_id,
			r.household_id,
			h.establishment_id,
			r.first_name,
			r.current_surname,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			sr.to_resident_id AS relative_id,
			l_rel.code AS relationship_code,
			sr.affinity_score
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		LEFT JOIN social_relationships sr ON r.resident_id = sr.from_resident_id
		LEFT JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
			AND l_rel.code NOT IN ('CIVIC_PEER', 'DRINKING_MATE', 'CONGREGATIONAL')
		WHERE e.district_id = '%s'
		  AND r.dod IS NULL
		  AND r.dob <= %d AND r.dob >= %d
		ORDER BY r.household_id, r.resident_id;
	""" % [effective_day, district_id, dob_max, dob_min]
	
	return DBManager.query_rows(sql)

## Returns core profile, OCEAN traits, individual anchors, and primary livelihood for an operative
## Returns core profile, OCEAN traits, individual anchors, primary livelihood, shift, and peer affinity
static func get_resident_profile(resident_id: int, current_sim_day: int = 0) -> Dictionary:
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	var sql := """
		SELECT 
			r.resident_id,
			r.household_id,
			h.establishment_id,
			h.establishment_id AS home_establishment_id,
			e.name AS home_address,
			e.unit_door_number AS home_door_number,
			e.district_id,
			d.display_name AS home_district_name,
			r.first_name || ' ' || r.current_surname AS full_name,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			r.gender_id,
			l_gen.code AS gender_code,
			l_gen.title AS gender_title,
			l_edu.title AS education,
			r.church_id,
			e_church.name AS church_name,
			r.local_pub_id,
			e_pub.name AS local_pub_name,
			r.openness,
			r.conscientiousness,
			r.extraversion,
			r.agreeableness,
			r.neuroticism,
			c.role_title_id,
			l_role.code AS role_code,
			l_role.title AS occupation,
			l_role.title AS role_title,
			c.contract_class_id,
			l_class.code AS contract_class_code,
			l_class.title AS contract_class,
			c.contract_type_id,
			l_type.code AS contract_type_code,
			l_type.title AS contract_type,
			c.schedule_window_id,
			l_sched.code AS schedule_window_code,
			l_sched.title AS schedule_window,
			c.weekly_hours,
			c.compensation_rate,
			c.employer_org_id,
			c.employer_establishment_id,
			COALESCE(e_work.name, o_emp.display_name, '') AS employer_name,
			COALESCE(e_work.name, '') AS workplace_address,
			(SELECT AVG(sr.affinity_score)
			 FROM social_relationships sr
			 WHERE sr.to_resident_id = r.resident_id
			   AND sr.valid_to IS NULL) AS avg_affinity
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		JOIN districts d ON e.district_id = d.district_id
		LEFT JOIN system_labels l_gen ON r.gender_id = l_gen.label_id
		LEFT JOIN system_labels l_edu ON r.education_level_id = l_edu.label_id
		LEFT JOIN establishments e_church ON r.church_id = e_church.establishment_id
		LEFT JOIN establishments e_pub ON r.local_pub_id = e_pub.establishment_id
		LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
		LEFT JOIN system_labels l_role ON c.role_title_id = l_role.label_id
		LEFT JOIN system_labels l_class ON c.contract_class_id = l_class.label_id
		LEFT JOIN system_labels l_type ON c.contract_type_id = l_type.label_id
		LEFT JOIN system_labels l_sched ON c.schedule_window_id = l_sched.label_id
		LEFT JOIN establishments e_work ON c.employer_establishment_id = e_work.establishment_id
		LEFT JOIN organizations o_emp ON c.employer_org_id = o_emp.org_id
		WHERE r.resident_id = %d
		ORDER BY
			CASE
				WHEN l_type.code = 'SECONDARY' OR c.employer_org_id = 'ORG:CREW_ENTERPRISE' THEN 1
				ELSE 0
			END ASC,
			c.contract_id ASC
		LIMIT 1;
	""" % [effective_day, resident_id]
	
	var rows: Array = DBManager.query_rows(sql)
	return rows[0] if not rows.is_empty() else {}

## Returns active persisted OCEAN personality trait flags for a resident (explicitly scoped to PERSONALITY_TRAIT)
static func get_resident_personality_traits(resident_id: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if resident_id <= 0:
		return result

	var rows: Array = DBManager.query_rows("""
		SELECT
			rbt.resident_id,
			l.domain AS label_domain,
			l.code AS trait_code,
			rbt.severity,
			rbt.is_diagnosed
		FROM resident_behavioral_tags rbt
		JOIN system_labels l ON rbt.tag_label_id = l.label_id
		WHERE rbt.resident_id = %d
		  AND rbt.valid_to IS NULL
		  AND l.domain = 'PERSONALITY_TRAIT'
		ORDER BY rbt.severity DESC, l.code ASC;
	""" % resident_id)

	for row in rows:
		if row is Dictionary:
			result.append(row)
	return result

## Batch-returns active persisted OCEAN personality trait flags keyed by resident_id (explicitly scoped to PERSONALITY_TRAIT)
static func get_residents_personality_traits_batch(resident_ids: Array) -> Dictionary:
	var grouped: Dictionary = {}
	var id_strings: Array[String] = []
	var seen: Dictionary = {}

	for raw_id in resident_ids:
		var r_id: int = int(raw_id)
		if r_id > 0 and not seen.has(r_id):
			seen[r_id] = true
			id_strings.append(str(r_id))
			grouped[r_id] = []

	if id_strings.is_empty():
		return grouped

	var rows: Array = DBManager.query_rows("""
		SELECT
			rbt.resident_id,
			l.domain AS label_domain,
			l.code AS trait_code,
			rbt.severity,
			rbt.is_diagnosed
		FROM resident_behavioral_tags rbt
		JOIN system_labels l ON rbt.tag_label_id = l.label_id
		WHERE rbt.resident_id IN (%s)
		  AND rbt.valid_to IS NULL
		  AND l.domain = 'PERSONALITY_TRAIT'
		ORDER BY rbt.resident_id ASC, rbt.severity DESC, l.code ASC;
	""" % ", ".join(id_strings))

	for row in rows:
		if row is Dictionary:
			var r_id: int = int(row.get("resident_id", 0))
			if grouped.has(r_id):
				grouped[r_id].append(row)
	return grouped

## Binds secondary crew enterprise contracts and activates agent flags in batch
static func bind_crew_contracts_and_activate(bindings: Array) -> bool:
	if bindings.is_empty():
		return false

	var type_secondary_id: int = DBManager.get_label_id("CONTRACT_TYPE", "SECONDARY")
	if type_secondary_id <= 0:
		type_secondary_id = 1
	var default_start_day: int = CalendarHelperScript.get_simulation_start_day()

	var statements: Array[String] = []

	for b in bindings:
		var r_id: int = int(b.get("resident_id", 0))
		var employer_org_id: String = str(b.get("employer_org_id", "ORG:CREW_ENTERPRISE"))
		if not employer_org_id.is_empty() and not employer_org_id.begins_with("ORG:"):
			employer_org_id = "ORG:%s" % employer_org_id
		var employer_org_sql: String = "'%s'" % employer_org_id.replace("'", "''") if not employer_org_id.is_empty() else "NULL"
		var raw_estab = b.get("employer_establishment_id", null)
		var employer_estab_sql: String = str(int(raw_estab)) if (raw_estab != null and int(raw_estab) > 0) else "NULL"
		var class_id: int = int(b.get("contract_class_id", 1))
		var role_id: int = int(b.get("role_title_id", 1))
		var sched_id: int = int(b.get("schedule_window_id", 1))
		var hours: float = float(b.get("weekly_hours", 20.0))
		var rate: float = float(b.get("compensation_rate", 0.0))
		var start_day: int = int(b.get("start_day", default_start_day))
		var c_type_id: int = int(b.get("contract_type_id", type_secondary_id))

		statements.append("""
			INSERT INTO livelihood_contracts (
				resident_id, employer_org_id, employer_establishment_id, contract_class_id, contract_type_id,
				role_title_id, schedule_window_id, weekly_hours, 
				compensation_rate, valid_from
			) VALUES (
				%d, %s, %s, %d, %d, %d, %d, %.2f, %.2f, %d
			);
		""" % [r_id, employer_org_sql, employer_estab_sql, class_id, c_type_id, role_id, sched_id, hours, rate, start_day])

		statements.append("UPDATE residents SET is_active_agent = 1 WHERE resident_id = %d;" % r_id)

	return DBManager.execute_batch(statements)

## Aggregates total population, active households, and average metrics for a district
static func get_district_census(district_id: String) -> Dictionary:
	assert(not district_id.is_empty(), "FATAL: [SocietyQueries] district_id cannot be empty.")
	
	var sql := """
		SELECT 
			COUNT(DISTINCT r.resident_id) AS active_population,
			COUNT(DISTINCT h.household_id) AS total_households,
			COUNT(DISTINCT e.establishment_id) AS total_establishments
		FROM establishments e
		LEFT JOIN households h ON e.establishment_id = h.establishment_id
		LEFT JOIN residents r ON h.household_id = r.household_id AND r.dod IS NULL
		WHERE e.district_id = '%s';
	""" % district_id
	
	var rows: Array = DBManager.query_rows(sql)
	if rows.is_empty():
		return {
			"active_population": 0,
			"total_households": 0,
			"total_establishments": 0
		}
	return rows[0]

## Fetches all establishments located in a given district for list views
static func get_district_establishments(district_id: String) -> Array:
	assert(not district_id.is_empty(), "FATAL: [SocietyQueries] district_id cannot be empty.")
	
	return DBManager.query_rows("""
		SELECT 
			e.establishment_id,
			e.name,
			e.unit_door_number,
			l_cat.code AS category_code,
			l_cat.title AS category_title,
			e.capacity,
			(SELECT COUNT(*) 
			 FROM livelihood_contracts c 
			 WHERE c.employer_establishment_id = e.establishment_id 
			   AND c.valid_to IS NULL) AS worker_count
		FROM establishments e
		JOIN system_labels l_cat ON e.category_id = l_cat.label_id
		WHERE e.district_id = '%s'
		ORDER BY e.category_id ASC, e.establishment_id ASC;
	""" % district_id)

# ==============================================================================
# CONSOLIDATED READ-ONLY CITY AUDIT QUERIES (Merged from city_auditor_queries.sql)
# ==============================================================================

static func get_audit_entity_counts(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT 'boroughs' AS entity, COUNT(*) AS count FROM boroughs
		UNION ALL SELECT 'districts', COUNT(*) FROM districts
		UNION ALL SELECT 'establishments', COUNT(*) FROM establishments
		UNION ALL SELECT 'households', COUNT(*) FROM households
		UNION ALL SELECT 'residents', COUNT(*) FROM residents
		UNION ALL SELECT 'workplace_job_slots', COUNT(*) FROM workplace_job_slots
		UNION ALL SELECT 'contracts', COUNT(*) FROM livelihood_contracts
		UNION ALL SELECT 'relationships', COUNT(*) FROM social_relationships;
	""")

static func get_audit_district_distribution(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			district_id,
			district_name,
			total_households,
			active_population AS active_population,
			formally_employed_count,
			street_informal_count,
			incarcerated_count
		FROM v_district_census
		ORDER BY active_population DESC, district_id ASC;
	""")

static func get_audit_borough_distribution(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			borough_id,
			borough_name,
			total_districts,
			total_households,
			active_population AS active_population,
			formally_employed_count,
			street_informal_count,
			incarcerated_count
		FROM v_borough_census
		ORDER BY active_population DESC, borough_id ASC;
	""")

static func get_audit_establishment_categories(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			l.code AS category,
			COUNT(*) AS establishment_count,
			SUM(e.capacity) AS total_capacity,
			SUM(CASE WHEN e.is_vacant = 1 THEN 1 ELSE 0 END) AS vacant_count
		FROM establishments e
		JOIN system_labels l ON e.category_id = l.label_id
		GROUP BY l.code
		ORDER BY establishment_count DESC, category ASC;
	""")

static func get_audit_employment_classes(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			l.code AS contract_class,
			COUNT(*) AS contract_count,
			ROUND(AVG(c.weekly_hours), 2) AS average_weekly_hours,
			ROUND(AVG(c.compensation_rate), 2) AS average_compensation_rate
		FROM livelihood_contracts c
		JOIN system_labels l ON c.contract_class_id = l.label_id
		WHERE c.valid_to IS NULL
		GROUP BY l.code
		ORDER BY contract_count DESC, contract_class ASC;
	""")

static func get_audit_social_degree(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			degree_bucket,
			COUNT(*) AS resident_count
		FROM (
			SELECT
				r.resident_id,
				CASE
					WHEN COUNT(sr.relationship_id) = 0 THEN '0'
					WHEN COUNT(sr.relationship_id) BETWEEN 1 AND 2 THEN '1-2'
					WHEN COUNT(sr.relationship_id) BETWEEN 3 AND 5 THEN '3-5'
					WHEN COUNT(sr.relationship_id) BETWEEN 6 AND 10 THEN '6-10'
					ELSE '11+'
				END AS degree_bucket
			FROM residents r
			LEFT JOIN social_relationships sr
				ON sr.from_resident_id = r.resident_id
				OR sr.to_resident_id = r.resident_id
			WHERE r.dod IS NULL
			GROUP BY r.resident_id
		)
		GROUP BY degree_bucket
		ORDER BY CASE degree_bucket
			WHEN '0' THEN 0
			WHEN '1-2' THEN 1
			WHEN '3-5' THEN 2
			WHEN '6-10' THEN 3
			ELSE 4
		END;
	""")

static func get_audit_integrity_checks(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			'orphan_establishments' AS check_name,
			COUNT(*) AS failures
		FROM establishments e
		LEFT JOIN districts d ON d.district_id = e.district_id
		WHERE d.district_id IS NULL
		UNION ALL
		SELECT
			'orphan_households',
			COUNT(*)
		FROM households h
		LEFT JOIN establishments e ON e.establishment_id = h.establishment_id
		WHERE e.establishment_id IS NULL
		UNION ALL
		SELECT
			'orphan_residents',
			COUNT(*)
		FROM residents r
		LEFT JOIN households h ON h.household_id = r.household_id
		WHERE h.household_id IS NULL
		UNION ALL
		SELECT
			'orphan_relationships',
			COUNT(*)
		FROM social_relationships sr
		LEFT JOIN residents rf ON rf.resident_id = sr.from_resident_id
		LEFT JOIN residents rt ON rt.resident_id = sr.to_resident_id
		WHERE rf.resident_id IS NULL OR rt.resident_id IS NULL
		UNION ALL
		SELECT
			'orphan_contracts',
			COUNT(*)
		FROM livelihood_contracts c
		LEFT JOIN residents r ON r.resident_id = c.resident_id
		WHERE r.resident_id IS NULL;
	""")

static func get_audit_district_capacity(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT
			d.district_id,
			d.display_name AS district_name,
			COUNT(DISTINCT CASE WHEN r.dod IS NULL THEN r.resident_id END) AS active_population,
			COALESCE(SUM(
				CASE
					WHEN l.code IN ('RESIDENTIAL_UNIT', 'RESIDENTIAL') THEN e.capacity
					ELSE 0
				END
			), 0) AS residential_capacity
		FROM districts d
		LEFT JOIN establishments e ON e.district_id = d.district_id
		LEFT JOIN system_labels l ON l.label_id = e.category_id
		LEFT JOIN households h ON h.establishment_id = e.establishment_id
		LEFT JOIN residents r ON r.household_id = h.household_id
		GROUP BY d.district_id, d.display_name
		ORDER BY d.district_id ASC;
	""")

static func get_audit_labor_vacancies(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT 
			role.code AS role_title,
			edu.code AS required_education,
			COUNT(w.slot_id) AS budgeted_slots,
			SUM(CASE WHEN w.is_filled = 1 THEN 1 ELSE 0 END) AS filled_slots,
			SUM(CASE WHEN w.is_filled = 0 THEN 1 ELSE 0 END) AS vacant_slots,
			ROUND(AVG(w.hourly_rate), 2) AS avg_hourly_wage
		FROM workplace_job_slots w
		JOIN system_labels role ON w.role_title_id = role.label_id
		JOIN system_labels edu ON w.min_education_level_id = edu.label_id
		GROUP BY role.code, edu.code
		ORDER BY vacant_slots DESC, budgeted_slots DESC;
	""")

static func get_audit_labor_by_sector(db = DBManager) -> Array:
	return db.query_rows("""
		SELECT 
			sec.code AS sector,
			COUNT(w.slot_id) AS budgeted_slots,
			SUM(CASE WHEN w.is_filled = 1 THEN 1 ELSE 0 END) AS filled_slots,
			SUM(CASE WHEN w.is_filled = 0 THEN 1 ELSE 0 END) AS vacant_slots
		FROM workplace_job_slots w
		JOIN system_labels sec ON w.sector_category_id = sec.label_id
		GROUP BY sec.code
		ORDER BY budgeted_slots DESC;
	""")

# ==============================================================================
# DIARY & CALENDAR OBLIGATION QUERIES
# ==============================================================================

## Returns a lookup dictionary { event_id: true } of active crew obligations linked to calendar_events
static func get_crew_linked_event_ids(crew_ids: Array[String], db = DBManager) -> Dictionary:
	var result: Dictionary = {}
	if crew_ids.is_empty():
		return result
	var escaped_ids: Array[String] = []
	for cid in crew_ids:
		var clean := cid.strip_edges()
		if not clean.is_empty():
			escaped_ids.append("'%s'" % clean.replace("'", "''"))
	if escaped_ids.is_empty():
		return result
	var crew_in := ", ".join(escaped_ids)
	var rows: Array = db.query_rows("""
		SELECT DISTINCT linked_event_id FROM obligations
		WHERE linked_event_id IS NOT NULL AND linked_event_id > 0
		  AND status = 'ACTIVE'
		  AND ((debtor_scope = 'RESIDENT' AND debtor_id IN (%s)) OR (creditor_scope = 'RESIDENT' AND creditor_id IN (%s)));
	""" % [crew_in, crew_in])
	for r in rows:
		result[int(r["linked_event_id"])] = true
	return result

## Returns active crew obligations due within [start_day, end_day] that are not tied to a calendar_events row
static func get_crew_standalone_obligations_in_window(crew_ids: Array[String], start_day: int, end_day: int, db = DBManager) -> Array:
	if crew_ids.is_empty():
		return []
	var escaped_ids: Array[String] = []
	for cid in crew_ids:
		var clean := cid.strip_edges()
		if not clean.is_empty():
			escaped_ids.append("'%s'" % clean.replace("'", "''"))
	if escaped_ids.is_empty():
		return []
	var crew_in := ", ".join(escaped_ids)
	return db.query_rows("""
		SELECT * FROM obligations
		WHERE (linked_event_id IS NULL OR linked_event_id = 0)
		  AND status = 'ACTIVE'
		  AND due_day BETWEEN %d AND %d
		  AND ((debtor_scope = 'RESIDENT' AND debtor_id IN (%s)) OR (creditor_scope = 'RESIDENT' AND creditor_id IN (%s)))
		ORDER BY due_day ASC, obligation_id ASC;
	""" % [start_day, end_day, crew_in, crew_in])

# ==============================================================================
# MULTILAYER INFO LOOP & CREW SCOUTING QUERIES
# ==============================================================================

## Resolves child { "target_scope": String, "target_id": String } targets for declarative org intel sharing
static func resolve_intel_share_targets(share_scope: String, subject_id: String) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var norm_scope := share_scope.to_upper().strip_edges()
	var clean_id := subject_id.strip_edges()
	if norm_scope.is_empty() or clean_id.is_empty():
		return targets

	var escaped_id := clean_id.replace("'", "''")

	if norm_scope == "RESIDENT" and clean_id.is_valid_int():
		var r_id := int(clean_id)
		var home_rows: Array = DBManager.query_rows("""
			SELECT h.establishment_id, e.district_id
			FROM residents r
			JOIN households h ON r.household_id = h.household_id
			JOIN establishments e ON h.establishment_id = e.establishment_id
			WHERE r.resident_id = %d;
		""" % r_id)
		for row in home_rows:
			var est_id := int(row.get("establishment_id", 0))
			if est_id > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(est_id)})
			var dist_id := str(row.get("district_id", ""))
			if not dist_id.is_empty():
				targets.append({"target_scope": "DISTRICT", "target_id": dist_id})

		var work_rows: Array = DBManager.query_rows("""
			SELECT DISTINCT employer_establishment_id
			FROM livelihood_contracts
			WHERE resident_id = %d AND valid_to IS NULL AND employer_establishment_id IS NOT NULL;
		""" % r_id)
		for row in work_rows:
			var w_est := int(row.get("employer_establishment_id", 0))
			if w_est > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(w_est)})

	elif norm_scope == "HOUSEHOLD" and clean_id.is_valid_int():
		var hh_id := int(clean_id)
		var hh_rows: Array = DBManager.query_rows("""
			SELECT establishment_id FROM households WHERE household_id = %d;
		""" % hh_id)
		for row in hh_rows:
			var est_id := int(row.get("establishment_id", 0))
			if est_id > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(est_id)})

		var mem_rows: Array = DBManager.query_rows("""
			SELECT resident_id FROM residents WHERE household_id = %d AND dod IS NULL;
		""" % hh_id)
		for row in mem_rows:
			var m_id := int(row.get("resident_id", 0))
			if m_id > 0:
				targets.append({"target_scope": "RESIDENT", "target_id": str(m_id)})

	elif norm_scope == "ESTABLISHMENT" and clean_id.is_valid_int():
		var est_id := int(clean_id)
		var res_rows: Array = DBManager.query_rows("""
			SELECT r.resident_id
			FROM residents r
			JOIN households h ON r.household_id = h.household_id
			WHERE h.establishment_id = %d AND r.dod IS NULL;
		""" % est_id)
		for row in res_rows:
			var r_id := int(row.get("resident_id", 0))
			if r_id > 0:
				targets.append({"target_scope": "RESIDENT", "target_id": str(r_id)})

		var emp_rows: Array = DBManager.query_rows("""
			SELECT DISTINCT resident_id
			FROM livelihood_contracts
			WHERE employer_establishment_id = %d AND valid_to IS NULL;
		""" % est_id)
		for row in emp_rows:
			var e_id := int(row.get("resident_id", 0))
			if e_id > 0:
				targets.append({"target_scope": "RESIDENT", "target_id": str(e_id)})

	elif norm_scope == "ORG":
		var hq_rows: Array = DBManager.query_rows("""
			SELECT hq_establishment_id FROM organizations
			WHERE org_id = '%s' AND hq_establishment_id IS NOT NULL;
		""" % escaped_id)
		for row in hq_rows:
			var hq_id := int(row.get("hq_establishment_id", 0))
			if hq_id > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(hq_id)})

		var owned_rows: Array = DBManager.query_rows("""
			SELECT establishment_id FROM establishments
			WHERE owner_org_id = '%s' AND is_vacant = 0;
		""" % escaped_id)
		for row in owned_rows:
			var o_est := int(row.get("establishment_id", 0))
			if o_est > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(o_est)})

		var staff_rows: Array = DBManager.query_rows("""
			SELECT resident_id FROM organization_members
			WHERE org_id = '%s' AND valid_to IS NULL;
		""" % escaped_id)
		for row in staff_rows:
			var s_id := int(row.get("resident_id", 0))
			if s_id > 0:
				targets.append({"target_scope": "RESIDENT", "target_id": str(s_id)})

	elif norm_scope == "DISTRICT":
		var est_rows: Array = DBManager.query_rows("""
			SELECT establishment_id FROM establishments
			WHERE district_id = '%s' AND is_vacant = 0;
		""" % escaped_id)
		for row in est_rows:
			var d_est := int(row.get("establishment_id", 0))
			if d_est > 0:
				targets.append({"target_scope": "ESTABLISHMENT", "target_id": str(d_est)})

	elif norm_scope == "EVENT" and clean_id.is_valid_int():
		var ev_id := int(clean_id)
		var ev_rows: Array = DBManager.query_rows("""
			SELECT location_scope, location_id FROM calendar_events WHERE event_id = %d;
		""" % ev_id)
		for row in ev_rows:
			var loc_scope := str(row.get("location_scope", "")).to_upper()
			var loc_id := str(row.get("location_id", "")).strip_edges()
			if not loc_scope.is_empty() and not loc_id.is_empty():
				targets.append({"target_scope": loc_scope, "target_id": loc_id})

	return targets

## Returns active establishment IDs in a district (optionally including residential street addresses)
static func get_district_establishment_ids(district_id: String, include_residential: bool = true) -> Array[int]:
	var ids: Array[int] = []
	if district_id.is_empty():
		return ids
	var escaped_dist := district_id.replace("'", "''")
	var filter_sql := "" if include_residential else "AND l.code != 'RESIDENTIAL_UNIT'"
	var rows: Array = DBManager.query_rows("""
		SELECT e.establishment_id
		FROM establishments e
		JOIN system_labels l ON e.category_id = l.label_id
		WHERE e.district_id = '%s'
		  AND e.is_vacant = 0
		  %s;
	""" % [escaped_dist, filter_sql])
	for row in rows:
		var eid := int(row.get("establishment_id", 0))
		if eid > 0:
			ids.append(eid)
	return ids

## Returns active 1st-degree contacts (family & friends) for a resident along with their home and workplace establishment IDs
static func get_resident_direct_contacts_and_anchors(resident_id: int) -> Array[Dictionary]:
	if resident_id <= 0:
		return []
	return DBManager.query_rows("""
		SELECT DISTINCT
			r.resident_id AS contact_id,
			l.code AS relationship_code,
			sr.affinity_score,
			h.establishment_id AS home_establishment_id,
			c.employer_establishment_id AS work_establishment_id
		FROM social_relationships sr
		JOIN residents r ON sr.to_resident_id = r.resident_id
		JOIN households h ON r.household_id = h.household_id
		JOIN system_labels l ON sr.relationship_type_id = l.label_id
		LEFT JOIN livelihood_contracts c ON r.resident_id = c.resident_id AND c.valid_to IS NULL
		WHERE sr.from_resident_id = %d
		  AND sr.valid_to IS NULL
		  AND r.dod IS NULL;
	""" % resident_id)

## Returns active commercial/non-residential establishments in all districts within radius_m of center_district_id
static func get_commercial_establishments_within_radius(
	world_state: Dictionary,
	center_district_id: String,
	radius_m: float = 1500.0
) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if center_district_id.is_empty() or radius_m < 0.0:
		return results

	var districts_map: Dictionary = world_state.get("districts", {})
	var anchor_by_district: Dictionary = {}

	for d_id_raw in districts_map.keys():
		var d_id := str(d_id_raw)
		var d_rec = districts_map[d_id_raw]
		if d_rec is Dictionary and (d_rec.has("spatial_anchor") or d_rec.has("grid_coords")):
			anchor_by_district[d_id] = _resolve_district_anchor_meters(d_rec)

	if not anchor_by_district.has(center_district_id) and DBManager.is_database_open():
		var db_dists: Array = DBManager.query_rows("SELECT district_id, grid_x, grid_z FROM districts;")
		for row in db_dists:
			var did := str(row.get("district_id", ""))
			if not did.is_empty() and not anchor_by_district.has(did):
				anchor_by_district[did] = Vector2(float(row.get("grid_x", 0)) * 200.0, float(row.get("grid_z", 0)) * 200.0)

	if not anchor_by_district.has(center_district_id):
		return results

	var center_pos: Vector2 = anchor_by_district[center_district_id]
	var escaped_districts: Array[String] = []

	for d_id in anchor_by_district.keys():
		var d_pos: Vector2 = anchor_by_district[d_id]
		if center_pos.distance_to(d_pos) <= radius_m:
			escaped_districts.append("'%s'" % str(d_id).replace("'", "''"))

	if escaped_districts.is_empty():
		return results

	var rows: Array = DBManager.query_rows("""
		SELECT e.establishment_id, e.district_id
		FROM establishments e
		JOIN system_labels l ON e.category_id = l.label_id
		WHERE e.district_id IN (%s)
		  AND e.is_vacant = 0
		  AND l.code != 'RESIDENTIAL_UNIT';
	""" % ", ".join(escaped_districts))

	for row in rows:
		var eid := int(row.get("establishment_id", 0))
		var did := str(row.get("district_id", ""))
		if eid > 0 and not did.is_empty():
			results.append({
				"establishment_id": eid,
				"district_id": did
			})
	return results

static func _resolve_district_anchor_meters(district_rec: Dictionary) -> Vector2:
	var raw_anchor = district_rec.get("spatial_anchor", null)
	if raw_anchor is Vector2:
		return raw_anchor
	if raw_anchor is Array and raw_anchor.size() >= 2:
		return Vector2(float(raw_anchor[0]), float(raw_anchor[1]))
	if raw_anchor is Dictionary and raw_anchor.has("x") and raw_anchor.has("y"):
		return Vector2(float(raw_anchor["x"]), float(raw_anchor["y"]))
	var raw_coords = district_rec.get("grid_coords", null)
	if raw_coords is Vector2i:
		return Vector2(float(raw_coords.x) * 200.0, float(raw_coords.y) * 200.0)
	if raw_coords is Vector2:
		return Vector2(raw_coords.x * 200.0, raw_coords.y * 200.0)
	if raw_coords is Array and raw_coords.size() >= 2:
		return Vector2(float(raw_coords[0]) * 200.0, float(raw_coords[1]) * 200.0)
	return Vector2.ZERO

# ==============================================================================
# FAMILY BIBLE & GENEALOGY QUERIES
# ==============================================================================

## Returns presentation-ready crew family trees, marriages, births, and deaths gated by Fog of War
static func get_crew_family_bible(player_context: Dictionary, current_sim_day: int = 0) -> Dictionary:
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	var enterprise_title: String = "CREW_ENTERPRISE"
	var ws_ref = player_context.get("world_state", null)
	if ws_ref is Dictionary:
		enterprise_title = str(ws_ref.get("operations", {}).get("enterprise_name", "CREW_ENTERPRISE"))

	var crew_ids: Array[int] = []
	var id_strings: Array[String] = []
	for raw_id in player_context.get("crew_resident_ids", []):
		var c_id: int = int(raw_id)
		if c_id > 0 and not crew_ids.has(c_id):
			crew_ids.append(c_id)
			id_strings.append(str(c_id))

	if id_strings.is_empty():
		return {
			"document_title": "UI_HDR_FAMILY_BIBLE",
			"enterprise_subtitle": enterprise_title,
			"crew_lineages": [],
			"vital_records": []
		}

	var in_clause: String = ", ".join(id_strings)
	var intel: Dictionary = _resolve_crew_intel_sets(player_context)
	var known_res_lookup: Dictionary = intel["known_residents"]
	var observers_ref = player_context.get("observers", null)

	# 1. Crew anchor rows with formatted birthdates
	var crew_rows: Array = DBManager.query_rows("""
		SELECT
			r.resident_id,
			h.establishment_id,
			r.first_name || ' ' || r.current_surname AS full_name,
			r.birth_surname,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dob || ' days') AS birth_date,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			e.name AS home_address
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		WHERE r.resident_id IN (%s)
		ORDER BY r.dob ASC, r.resident_id ASC;
	""" % [effective_day, in_clause])

	# 2. Recorded kinship edges outbound from crew members
	var kin_rows: Array = DBManager.query_rows("""
		SELECT
			sr.from_resident_id AS crew_id,
			sr.to_resident_id AS relative_id,
			h.establishment_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title,
			sr.valid_from AS union_day,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || sr.valid_from || ' days') AS union_date,
			r.first_name || ' ' || r.current_surname AS full_name,
			r.birth_surname,
			r.dob,
			r.dod,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dob || ' days') AS birth_date,
			CASE WHEN r.dod IS NOT NULL
				THEN date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dod || ' days')
				ELSE ''
			END AS death_date
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		JOIN residents r ON sr.to_resident_id = r.resident_id
		JOIN households h ON r.household_id = h.household_id
		WHERE sr.from_resident_id IN (%s)
		  AND sr.valid_to IS NULL
		  AND l_rel.code NOT IN ('CIVIC_PEER', 'DRINKING_MATE', 'CONGREGATIONAL', 'HOUSEHOLD_PEER')
		ORDER BY r.dob ASC, r.resident_id ASC;
	""" % in_clause)


	var crew_lineages: Array[Dictionary] = []
	var seen_relatives: Dictionary = {}
	var vital_events: Array[Dictionary] = []

	for c_row in crew_rows:
		var c_id: int = int(c_row["resident_id"])
		var c_name: String = str(c_row.get("full_name", ""))
		var c_bdate: String = str(c_row.get("birth_date", ""))
		var c_addr: String = str(c_row.get("home_address", ""))

		crew_lineages.append({
			"resident_id": c_id,
			"establishment_id": int(c_row.get("establishment_id", 0)),
			"name": c_name,
			"summary_line": "b. %s • %s" % [c_bdate, c_addr]
		})

		vital_events.append({
			"sort_day": -999999,
			"date_str": c_bdate,
			"text": "%s — %s (%s)" % [c_bdate, c_name, TranslationServer.translate("UI_VITAL_BIRTH")]
		})

	for k_row in kin_rows:
		var rel_id: int = int(k_row.get("relative_id", 0))
		if rel_id <= 0:
			continue

		var is_known: bool = known_res_lookup.has(rel_id)
		if not is_known and ws_ref is Dictionary and observers_ref is Array:
			var res_score: float = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "RESIDENT", str(rel_id))
			is_known = IntelManagerScript.is_entity_known(res_score, "RESIDENT")

		if not is_known:
			continue

		var rel_code: String = str(k_row.get("rel_code", ""))
		var rel_title: String = str(k_row.get("rel_title", rel_code))
		var r_name: String = str(k_row.get("full_name", ""))
		var b_date: String = str(k_row.get("birth_date", ""))
		var d_date: String = str(k_row.get("death_date", ""))
		var u_date: String = str(k_row.get("union_date", ""))
		var is_deceased: bool = k_row.get("dod", null) != null

		# Find anchor crew member's first name for context
		var anchor_id: int = int(k_row.get("crew_id", 0))
		var anchor_name: String = ""
		for c_row in crew_rows:
			if int(c_row["resident_id"]) == anchor_id:
				anchor_name = str(c_row.get("full_name", "")).split(" ")[0]
				break

		var life_span: String = "b. %s – d. %s" % [b_date, d_date] if is_deceased else "b. %s" % b_date
		if rel_code in ["HUSBAND", "WIFE", "PARTNER"] and not u_date.is_empty():
			life_span += " • m. %s" % u_date

		if not seen_relatives.has(rel_id):
			seen_relatives[rel_id] = true
			crew_lineages.append({
				"resident_id": 0 if is_deceased else rel_id,
				"establishment_id": 0 if is_deceased else int(k_row.get("establishment_id", 0)),
				"name": "%s (%s — %s)" % [r_name, rel_title, anchor_name],
				"summary_line": life_span
			})

			vital_events.append({
				"sort_day": int(k_row.get("dob", 0)),
				"date_str": b_date,
				"text": "%s — %s (%s)" % [b_date, r_name, TranslationServer.translate("UI_VITAL_BIRTH")]
			})

			if rel_code in ["HUSBAND", "WIFE", "PARTNER"] and not u_date.is_empty():
				vital_events.append({
					"sort_day": int(k_row.get("union_day", 0)),
					"date_str": u_date,
					"text": "%s — %s & %s (%s)" % [u_date, anchor_name, r_name, TranslationServer.translate("UI_VITAL_MARRIAGE")]
				})

			if is_deceased and not d_date.is_empty():
				vital_events.append({
					"sort_day": int(k_row.get("dod", 0)),
					"date_str": d_date,
					"text": "%s — %s (%s)" % [d_date, r_name, TranslationServer.translate("UI_VITAL_DEATH")]
				})

	vital_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["sort_day"]) < int(b["sort_day"])
	)

	var vital_records: Array[String] = []
	for ev in vital_events:
		vital_records.append(str(ev["text"]))

	return {
		"document_title": "UI_HDR_FAMILY_BIBLE",
		"enterprise_subtitle": enterprise_title,
		"crew_lineages": crew_lineages,
		"vital_records": vital_records
	}

## Returns a subject-centric family tree (parents, spouse/partner, siblings, children, extended kin, and vital events) gated by Fog of War
static func get_subject_family_tree(subject_resident_id: int, player_context: Dictionary, current_sim_day: int = 0) -> Dictionary:
	var effective_day: int = current_sim_day if current_sim_day > 0 else CalendarHelperScript.get_current_sim_day()
	var enterprise_title: String = "CREW_ENTERPRISE"
	var ws_ref = player_context.get("world_state", null)
	if ws_ref is Dictionary:
		enterprise_title = str(ws_ref.get("operations", {}).get("enterprise_name", "CREW_ENTERPRISE"))

	if subject_resident_id <= 0:
		return {
			"document_title": "UI_HDR_FAMILY_BIBLE",
			"enterprise_subtitle": enterprise_title,
			"subject_resident_id": 0,
			"subject_name": "",
			"subject_summary": "",
			"parents": [],
			"spouses": [],
			"siblings": [],
			"children": [],
			"extended_kin": [],
			"crew_lineages": [],
			"vital_records": []
		}

	var subj_rows: Array = DBManager.query_rows("""
		SELECT
			r.resident_id,
			h.establishment_id,
			r.first_name || ' ' || r.current_surname AS full_name,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dob || ' days') AS birth_date,
			CASE WHEN r.dod IS NOT NULL
				THEN date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dod || ' days')
				ELSE ''
			END AS death_date,
			r.dod,
			CAST((%d - r.dob) / 365.25 AS INTEGER) AS age,
			e.name AS home_address
		FROM residents r
		JOIN households h ON r.household_id = h.household_id
		JOIN establishments e ON h.establishment_id = e.establishment_id
		WHERE r.resident_id = %d;
	""" % [effective_day, subject_resident_id])

	if subj_rows.is_empty():
		return {
			"document_title": "UI_HDR_FAMILY_BIBLE",
			"enterprise_subtitle": enterprise_title,
			"subject_resident_id": subject_resident_id,
			"subject_name": "",
			"subject_summary": "",
			"parents": [],
			"spouses": [],
			"siblings": [],
			"children": [],
			"extended_kin": [],
			"crew_lineages": [],
			"vital_records": []
		}

	var subj: Dictionary = subj_rows[0]
	var subj_name: String = str(subj.get("full_name", ""))
	var subj_bdate: String = str(subj.get("birth_date", ""))
	var subj_ddate: String = str(subj.get("death_date", ""))
	var subj_addr: String = str(subj.get("home_address", ""))
	var subj_deceased: bool = subj.get("dod", null) != null
	var subj_span: String = "b. %s – d. %s" % [subj_bdate, subj_ddate] if subj_deceased else "b. %s" % subj_bdate
	var subj_summary: String = "%s • %s" % [subj_span, subj_addr] if not subj_addr.is_empty() else subj_span

	var rel_rows: Array = DBManager.query_rows("""
		SELECT
			sr.to_resident_id AS relative_id,
			h.establishment_id,
			l_rel.code AS rel_code,
			l_rel.title AS rel_title,
			sr.valid_from AS union_day,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || sr.valid_from || ' days') AS union_date,
			r.first_name || ' ' || r.current_surname AS full_name,
			r.dob,
			r.dod,
			date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dob || ' days') AS birth_date,
			CASE WHEN r.dod IS NOT NULL
				THEN date((SELECT value FROM world_metadata WHERE key = 'epoch_date'), '+' || r.dod || ' days')
				ELSE ''
			END AS death_date
		FROM social_relationships sr
		JOIN system_labels l_rel ON sr.relationship_type_id = l_rel.label_id
		JOIN residents r ON sr.to_resident_id = r.resident_id
		JOIN households h ON r.household_id = h.household_id
		WHERE sr.from_resident_id = %d
		  AND sr.valid_to IS NULL
		  AND l_rel.code NOT IN ('CIVIC_PEER', 'DRINKING_MATE', 'CONGREGATIONAL', 'HOUSEHOLD_PEER')
		ORDER BY r.dob ASC, r.resident_id ASC;
	""" % subject_resident_id)

	var intel: Dictionary = _resolve_crew_intel_sets(player_context)
	var known_res_lookup: Dictionary = intel["known_residents"]
	var observers_ref = player_context.get("observers", null)

	var parents: Array[Dictionary] = []
	var spouses: Array[Dictionary] = []
	var siblings: Array[Dictionary] = []
	var children: Array[Dictionary] = []
	var extended_kin: Array[Dictionary] = []
	var lineages: Array[Dictionary] = [{
		"resident_id": 0 if subj_deceased else subject_resident_id,
		"establishment_id": 0 if subj_deceased else int(subj.get("establishment_id", 0)),
		"name": subj_name,
		"summary_line": subj_summary
	}]

	var vital_events: Array[Dictionary] = [{
		"sort_day": -999999,
		"date_str": subj_bdate,
		"text": "%s — %s (%s)" % [subj_bdate, subj_name, TranslationServer.translate("UI_VITAL_BIRTH")]
	}]
	if subj_deceased and not subj_ddate.is_empty():
		vital_events.append({
			"sort_day": int(subj.get("dod", 0)),
			"date_str": subj_ddate,
			"text": "%s — %s (%s)" % [subj_ddate, subj_name, TranslationServer.translate("UI_VITAL_DEATH")]
		})

	var seen_relatives: Dictionary = {}
	for row in rel_rows:
		var rel_id: int = int(row.get("relative_id", 0))
		if rel_id <= 0 or rel_id == subject_resident_id or seen_relatives.has(rel_id):
			continue

		var is_known: bool = known_res_lookup.has(rel_id)
		if not is_known and ws_ref is Dictionary and observers_ref is Array:
			var score: float = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "RESIDENT", str(rel_id))
			is_known = IntelManagerScript.is_entity_known(score, "RESIDENT")

		if not is_known:
			continue

		seen_relatives[rel_id] = true
		var rel_code: String = str(row.get("rel_code", "")).to_upper()
		var rel_title: String = str(row.get("rel_title", rel_code))
		var r_name: String = str(row.get("full_name", ""))
		var b_date: String = str(row.get("birth_date", ""))
		var d_date: String = str(row.get("death_date", ""))
		var u_date: String = str(row.get("union_date", ""))
		var is_deceased: bool = row.get("dod", null) != null

		var life_span: String = "b. %s – d. %s" % [b_date, d_date] if is_deceased else "b. %s" % b_date
		if rel_code in ["HUSBAND", "WIFE", "PARTNER"] and not u_date.is_empty():
			life_span += " • m. %s" % u_date

		var node_entry: Dictionary = {
			"resident_id": 0 if is_deceased else rel_id,
			"establishment_id": 0 if is_deceased else int(row.get("establishment_id", 0)),
			"relation_code": rel_code,
			"relation_title": rel_title,
			"name": "%s (%s)" % [r_name, rel_title],
			"summary_line": life_span
		}

		if rel_code in ["FATHER", "MOTHER", "PARENT", "GRANDFATHER", "GRANDMOTHER"]:
			parents.append(node_entry)
		elif rel_code in ["HUSBAND", "WIFE", "PARTNER"]:
			spouses.append(node_entry)
		elif rel_code in ["BROTHER", "SISTER", "SIBLING"]:
			siblings.append(node_entry)
		elif rel_code in ["SON", "DAUGHTER", "CHILD", "GRANDSON", "GRANDDAUGHTER"]:
			children.append(node_entry)
		else:
			extended_kin.append(node_entry)

		lineages.append(node_entry)

		vital_events.append({
			"sort_day": int(row.get("dob", 0)),
			"date_str": b_date,
			"text": "%s — %s (%s)" % [b_date, r_name, TranslationServer.translate("UI_VITAL_BIRTH")]
		})
		if rel_code in ["HUSBAND", "WIFE", "PARTNER"] and not u_date.is_empty():
			vital_events.append({
				"sort_day": int(row.get("union_day", 0)),
				"date_str": u_date,
				"text": "%s — %s & %s (%s)" % [u_date, subj_name.split(" ")[0], r_name, TranslationServer.translate("UI_VITAL_MARRIAGE")]
			})
		if is_deceased and not d_date.is_empty():
			vital_events.append({
				"sort_day": int(row.get("dod", 0)),
				"date_str": d_date,
				"text": "%s — %s (%s)" % [d_date, r_name, TranslationServer.translate("UI_VITAL_DEATH")]
			})

	vital_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["sort_day"]) < int(b["sort_day"])
	)

	var vital_records: Array[String] = []
	for ev in vital_events:
		vital_records.append(str(ev["text"]))

	return {
		"document_title": "UI_HDR_FAMILY_BIBLE",
		"enterprise_subtitle": "%s • %s" % [enterprise_title, subj_name],
		"subject_resident_id": subject_resident_id,
		"subject_name": subj_name,
		"subject_summary": subj_summary,
		"parents": parents,
		"spouses": spouses,
		"siblings": siblings,
		"children": children,
		"extended_kin": extended_kin,
		"crew_lineages": lineages,
		"vital_records": vital_records
	}

## Extracts the road name or building block name from a residential establishment's (name, unit_door_number) pair
static func extract_residential_group_name(full_address: String, unit_door_number: String) -> String:
	var clean_addr := full_address.strip_edges()
	var clean_door := unit_door_number.strip_edges()
	var comma_idx := clean_addr.find(", ")
	if comma_idx != -1:
		return clean_addr.substr(comma_idx + 2).strip_edges()
	if not clean_door.is_empty():
		var prefix := clean_door + " "
		if clean_addr.begins_with(prefix):
			return clean_addr.substr(prefix.length()).strip_edges()
		var suffix := " " + clean_door
		if clean_addr.ends_with(suffix):
			return clean_addr.substr(0, clean_addr.length() - suffix.length()).strip_edges()
	return clean_addr

## Returns residential addresses in a district grouped by road name or building name (Fog-of-War filtered)
static func get_district_residential_streets(district_id: String, player_context: Dictionary = {}) -> Array[Dictionary]:
	assert(not district_id.is_empty(), "FATAL: [SocietyQueries] district_id cannot be empty.")
	var escaped_dist := district_id.replace("'", "''")
	var rows: Array = DBManager.query_rows("""
		SELECT
			e.establishment_id,
			e.name,
			e.unit_door_number,
			e.is_vacant,
			(SELECT COUNT(*)
			 FROM households h
			 JOIN residents r ON r.household_id = h.household_id
			 WHERE h.establishment_id = e.establishment_id
			   AND h.valid_to IS NULL
			   AND r.dod IS NULL) AS occupant_count
		FROM establishments e
		JOIN system_labels l_cat ON e.category_id = l_cat.label_id
		WHERE e.district_id = '%s'
		  AND l_cat.code = 'RESIDENTIAL_UNIT'
		ORDER BY e.establishment_id ASC;
	""" % escaped_dist)

	var apply_fow: bool = not player_context.is_empty()
	var own_estabs: Dictionary = {}
	var ws_ref = player_context.get("world_state", null)
	var observers_ref = player_context.get("observers", null)
	if apply_fow:
		own_estabs = _resolve_crew_intel_sets(player_context).get("own_establishments", {})

	var groups: Dictionary = {}
	for row in rows:
		var est_id: int = int(row.get("establishment_id", 0))
		if est_id <= 0:
			continue
		if apply_fow and not own_estabs.has(est_id):
			var score: float = 0.0
			if ws_ref is Dictionary and observers_ref is Array:
				score = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "ESTABLISHMENT", str(est_id))
			if not IntelManagerScript.is_entity_known(score, "ESTABLISHMENT"):
				continue

		var full_addr: String = str(row.get("name", ""))
		var door_str: String = str(row.get("unit_door_number", ""))
		var group_name: String = extract_residential_group_name(full_addr, door_str)
		if group_name.is_empty():
			group_name = full_addr

		if not groups.has(group_name):
			groups[group_name] = {
				"street_name": group_name,
				"district_id": district_id,
				"known_unit_count": 0,
				"occupied_count": 0,
				"vacant_count": 0,
				"sample_estab_id": est_id
			}
		var entry: Dictionary = groups[group_name]
		entry["known_unit_count"] = int(entry["known_unit_count"]) + 1
		if int(row.get("is_vacant", 0)) != 0:
			entry["vacant_count"] = int(entry["vacant_count"]) + 1
		else:
			entry["occupied_count"] = int(entry["occupied_count"]) + 1

	var result: Array[Dictionary] = []
	for g_key in groups.keys():
		result.append(groups[g_key])
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["street_name"]) < str(b["street_name"])
	)
	return result

## Returns individual house/flat residential establishments along a specific road or building in a district (Fog-of-War filtered)
static func get_street_residential_units(district_id: String, street_name: String, player_context: Dictionary = {}) -> Array[Dictionary]:
	assert(not district_id.is_empty(), "FATAL: [SocietyQueries] district_id cannot be empty.")
	var target_group := street_name.strip_edges()
	if target_group.is_empty():
		return []

	var escaped_dist := district_id.replace("'", "''")
	var rows: Array = DBManager.query_rows("""
		SELECT
			e.establishment_id,
			e.name,
			e.unit_door_number,
			e.is_vacant,
			(SELECT COUNT(*)
			 FROM households h
			 JOIN residents r ON r.household_id = h.household_id
			 WHERE h.establishment_id = e.establishment_id
			   AND h.valid_to IS NULL
			   AND r.dod IS NULL) AS occupant_count
		FROM establishments e
		JOIN system_labels l_cat ON e.category_id = l_cat.label_id
		WHERE e.district_id = '%s'
		  AND l_cat.code = 'RESIDENTIAL_UNIT'
		ORDER BY e.establishment_id ASC;
	""" % escaped_dist)

	var apply_fow: bool = not player_context.is_empty()
	var own_estabs: Dictionary = {}
	var ws_ref = player_context.get("world_state", null)
	var observers_ref = player_context.get("observers", null)
	if apply_fow:
		own_estabs = _resolve_crew_intel_sets(player_context).get("own_establishments", {})

	var units: Array[Dictionary] = []
	for row in rows:
		var est_id: int = int(row.get("establishment_id", 0))
		if est_id <= 0:
			continue
		var full_addr: String = str(row.get("name", ""))
		var door_str: String = str(row.get("unit_door_number", ""))
		if extract_residential_group_name(full_addr, door_str) != target_group:
			continue

		if apply_fow and not own_estabs.has(est_id):
			var score: float = 0.0
			if ws_ref is Dictionary and observers_ref is Array:
				score = IntelManagerScript.get_collective_score(ws_ref, observers_ref, "ESTABLISHMENT", str(est_id))
			if not IntelManagerScript.is_entity_known(score, "ESTABLISHMENT"):
				continue

		var digits := ""
		for i in range(door_str.length()):
			var ch := door_str.unicode_at(i)
			if ch >= 48 and ch <= 57:
				digits += door_str[i]
		var door_sort_num: int = int(digits) if not digits.is_empty() else 999999

		units.append({
			"establishment_id": est_id,
			"district_id": district_id,
			"street_name": target_group,
			"unit_door_number": door_str,
			"name": full_addr,
			"is_vacant": int(row.get("is_vacant", 0)),
			"occupant_count": int(row.get("occupant_count", 0)),
			"_door_sort": door_sort_num
		})

	units.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := int(a["_door_sort"])
		var db := int(b["_door_sort"])
		if da != db:
			return da < db
		return str(a["unit_door_number"]) < str(b["unit_door_number"])
	)
	return units