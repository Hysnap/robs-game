# res://systems/ui_commands/cmd_open_roster.gd
extends RefCounted

const SocietyQueriesScript = preload("res://systems/society_queries.gd")
const IntelManagerScript = preload("res://systems/multilayer_info_loop/intel_manager.gd")
const HierarchyTreeProjectorScript = preload("res://systems/multilayer_info_loop/hierarchy_tree_projector.gd")
const CalendarHelperScript = preload("res://systems/calendar_helper.gd")
const _PersonalityImpressionPresenter = preload("res://systems/multilayer_info_loop/personality_impression_presenter.gd")

## Switches to the Roster view and binds personnel hierarchy roll-up, active crew, and 1st-degree known contacts
static func execute(_payload: Dictionary, view_host: ViewHost, _context_refs: Dictionary = {}) -> void:
	if view_host == null:
		return

	var gs = ScenarioManifestManager.get_game_state()
	if gs == null or not "world_state" in gs:
		return

	var ws: Dictionary = gs.world_state
	var current_sim_day: int = CalendarHelperScript.get_current_sim_day(ws)
	var home_id: String = str(ws.get("operations", {}).get("home_district_id", ""))
	var home_dist_name: String = str(ws.get("districts", {}).get(home_id, {}).get("display_name", home_id))
	var enterprise_title: String = str(ws.get("operations", {}).get("enterprise_name", "CREW_ENTERPRISE"))
	var crew_org_id: String = str(ws.get("operations", {}).get("crew_org_id", "ORG:CREW_ENTERPRISE")).strip_edges()

	var intel_ctx: Dictionary = IntelManagerScript.build_player_intel_context(ws)
	var observers_ref = intel_ctx.get("observers", null)
	var ocean_rules: Dictionary = ScenarioManifestManager.load_module("ocean_personality") if ScenarioManifestManager.has_module("ocean_personality") else {}
	var unknown_token: String = str(TranslationServer.translate("UI_INTEL_UNKNOWN"))

	var crew_source: Dictionary = ws.get("residents", {})
	var crew_members: Array[Dictionary] = []
	var seen_res_ids: Dictionary = {}
	var all_lookup_ids: Array[int] = []

	for slot_id in crew_source.keys():
		var member = crew_source[slot_id]
		if member is Dictionary and bool(member.get("is_crew", true)):
			var r_id: int = int(member.get("resident_id", 0))
			if r_id > 0 and seen_res_ids.has(r_id):
				continue
			if r_id > 0:
				seen_res_ids[r_id] = true
				all_lookup_ids.append(r_id)

			var name_str: String = str(member.get("name", slot_id))
			var inv: Dictionary = member.get("inventory", {})
			var cash_val: float = float(inv.get("CASH", 0.0))
			var daily_hrs: float = float(member.get("daily_operational_limit_hours", 8.0))
			var slot_key: String = str(member.get("slot_id", slot_id)).strip_edges()
			var crew_role: String = str(member.get("role", "")).strip_edges().to_upper()
			var is_leader: bool = bool(member.get("is_leader", false)) or crew_role == "LEADER" or slot_key.to_lower() == "crew_0"

			var age_val: int = int(member.get("age", 25))
			var demo: Dictionary = {}
			if r_id > 0:
				demo = SocietyQueriesScript.get_resident_profile(r_id, current_sim_day)
				if demo.has("age") and demo["age"] != null:
					age_val = int(demo["age"])

			var job_title: String = str(demo.get("occupation", demo.get("role_title", ""))).strip_edges()
			var employer_name: String = str(demo.get("employer_name", "")).strip_edges()
			var shift_window: String = str(demo.get("schedule_window", "")).strip_edges()
			var weekly_hrs: float = float(demo.get("weekly_hours", 0.0)) if demo.get("weekly_hours", null) != null else 0.0
			var home_addr: String = str(demo.get("home_address", "")).strip_edges()
			var home_estab_id: int = int(demo.get("home_establishment_id", member.get("home_establishment_id", 0)))
			var has_loyalty: bool = member.has("loyalty") and member["loyalty"] != null
			var loyalty_val: float = float(member.get("loyalty", 0.5))
			var has_affinity: bool = demo.has("avg_affinity") and demo["avg_affinity"] != null
			var affinity_val: float = float(demo.get("avg_affinity", 0.5))
			var standing_str: String = _PersonalityImpressionPresenter.build_standing_display(
				is_leader, has_loyalty, loyalty_val, has_affinity, affinity_val
			)

			var entry: Dictionary = {
				"resident_id": r_id if r_id > 0 else slot_id,
				"_raw_resident_id": r_id,
				"_age_val": age_val,
				"_daily_hrs": daily_hrs,
				"_cash_val": cash_val,
				"name": name_str,
				"summary_line": "",
				"character_impression": "",
				"standing_display": standing_str,
				"slot_id": slot_key,
				"is_leader": is_leader,
				"occupation": job_title,
				"employer_name": employer_name,
				"schedule_window": shift_window,
				"weekly_hours": weekly_hrs,
				"home_address": home_addr,
				"home_establishment_id": home_estab_id,
				"assigned_district": str(member.get("current_district_id", home_id))
			}
			if is_leader:
				entry["cash"] = cash_val
			crew_members.append(entry)

	var org_tree: Dictionary = HierarchyTreeProjectorScript.project_player_org_tree(
		ws,
		intel_ctx,
		crew_org_id
	)
	var network_tree: Dictionary = SocietyQueriesScript.get_crew_social_and_kinship_hierarchy(
		intel_ctx,
		current_sim_day
	)
	if not network_tree.is_empty():
		network_tree["parent_id"] = str(org_tree.get("node_id", crew_org_id))
		network_tree["depth"] = 1
		if not org_tree.has("children") or not (org_tree["children"] is Array):
			org_tree["children"] = []
		org_tree["children"].append(network_tree)

	var raw_contacts: Array[Dictionary] = SocietyQueriesScript.get_known_contacts_for_crew(
		intel_ctx,
		current_sim_day
	)
	for c in raw_contacts:
		var c_id: int = int(c.get("resident_id", 0))
		if c_id > 0 and not all_lookup_ids.has(c_id):
			all_lookup_ids.append(c_id)

	var traits_by_resident: Dictionary = SocietyQueriesScript.get_residents_personality_traits_batch(all_lookup_ids)

	for entry in crew_members:
		var r_id: int = int(entry.get("_raw_resident_id", 0))
		var p_traits: Array = traits_by_resident.get(r_id, []) if r_id > 0 else []
		var impression: String = _PersonalityImpressionPresenter.build_character_impression(
			r_id, p_traits, 100.0, crew_org_id, ocean_rules
		)
		entry["character_impression"] = impression

		var summary_parts: PackedStringArray = []
		var job_title: String = str(entry.get("occupation", ""))
		var employer_name: String = str(entry.get("employer_name", ""))
		var shift_window: String = str(entry.get("schedule_window", ""))
		var weekly_hrs: float = float(entry.get("weekly_hours", 0.0))
		var home_addr: String = str(entry.get("home_address", ""))
		var age_val: int = int(entry.get("_age_val", 25))
		var daily_hrs: float = float(entry.get("_daily_hrs", 8.0))
		var is_leader: bool = bool(entry.get("is_leader", false))
		var cash_val: float = float(entry.get("_cash_val", 0.0))
		var standing_str: String = str(entry.get("standing_display", ""))

		if not job_title.is_empty():
			if not employer_name.is_empty():
				summary_parts.append("%s @ %s" % [job_title, employer_name])
			else:
				summary_parts.append(job_title)
		if not shift_window.is_empty():
			if weekly_hrs > 0.0:
				summary_parts.append("%s (%.0fh)" % [shift_window, weekly_hrs])
			else:
				summary_parts.append(shift_window)
		if not home_addr.is_empty():
			summary_parts.append(home_addr)

		summary_parts.append("Age %d" % age_val)
		if is_leader:
			summary_parts.append("£%.2f" % cash_val)
		elif not standing_str.is_empty() and standing_str != "-" and standing_str != unknown_token:
			summary_parts.append(standing_str)
		if not impression.is_empty() and impression != unknown_token:
			summary_parts.append(impression)
		summary_parts.append("%.0fh" % daily_hrs)

		entry["summary_line"] = " • ".join(summary_parts)
		entry.erase("_raw_resident_id")
		entry.erase("_age_val")
		entry.erase("_daily_hrs")
		entry.erase("_cash_val")

	crew_members.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_lead: bool = bool(a.get("is_leader", false))
		var b_lead: bool = bool(b.get("is_leader", false))
		if a_lead != b_lead:
			return a_lead
		return str(a.get("name", "")) < str(b.get("name", ""))
	)

	var known_contacts: Array[Dictionary] = []
	for c in raw_contacts:
		var c_id: int = int(c.get("resident_id", 0))
		var c_occ: String = str(c.get("occupation", ""))
		var c_addr: String = str(c.get("home_address", ""))
		var c_links: String = str(c.get("crew_links_summary", ""))
		var c_score: float = 0.0
		if observers_ref is Array and c_id > 0:
			c_score = IntelManagerScript.get_collective_score(ws, observers_ref, "RESIDENT", str(c_id))
		var c_traits: Array = traits_by_resident.get(c_id, [])
		var c_impression: String = _PersonalityImpressionPresenter.build_character_impression(
			c_id, c_traits, c_score, crew_org_id, ocean_rules
		)
		var has_c_aff: bool = c.has("avg_affinity") and c["avg_affinity"] != null
		var c_aff_val: float = float(c.get("avg_affinity", 0.5))
		var c_standing: String = _PersonalityImpressionPresenter.build_standing_display(
			false, false, 0.0, has_c_aff, c_aff_val
		)

		var parts: PackedStringArray = []
		if not c_links.is_empty():
			parts.append(c_links)
		if not c_occ.is_empty():
			parts.append(c_occ)
		if not c_addr.is_empty():
			parts.append(c_addr)
		if not c_standing.is_empty() and c_standing != unknown_token:
			parts.append(c_standing)
		if not c_impression.is_empty() and c_impression != unknown_token:
			parts.append(c_impression)
		var c_summary: String = " • ".join(parts)
		known_contacts.append({
			"resident_id": c_id,
			"name": str(c.get("full_name", "")),
			"summary_line": c_summary,
			"character_impression": c_impression,
			"standing_display": c_standing,
			"establishment_id": int(c.get("establishment_id", 0))
		})
		
	view_host.switch_to_domain("ROSTER")
	view_host.update_active_view_data({
		"enterprise_title": enterprise_title,
		"home_district_name": home_dist_name,
		"org_hierarchy_tree": org_tree,
		"crew_members": crew_members,
		"known_contacts": known_contacts
	})