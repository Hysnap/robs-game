# res://systems/economy/org_mandate_manager.gd
class_name OrgMandateManager
extends RefCounted

const DBManagerScript = preload("res://systems/db_manager.gd")
const CalendarHelperScript = preload("res://systems/calendar_helper.gd")
const ObligationLedgerScript = preload("res://systems/economy/obligation_ledger.gd")
const ImpactRouterScript = preload("res://systems/impacts/impact_router.gd")

## Creates a 4-axis mandate (intra-org manager or inter-org ARMS_LENGTH affiliate) and syncs world_state
static func create_mandate(world_state: Dictionary, params: Dictionary) -> Dictionary:
	var org_id: String = str(params.get("org_id", "")).strip_edges()
	assert(not org_id.is_empty(), "FATAL: [OrgMandateManager] 'org_id' is required to create a mandate.")

	var issuer_org_id: String = str(params.get("issuer_org_id", "")).strip_edges()
	var target_org_id: String = str(params.get("target_org_id", "")).strip_edges()
	var manager_res_id: int = int(params.get("manager_resident_id", 0))
	var reports_to_id: int = int(params.get("reports_to_resident_id", 0))
	var title: String = str(params.get("title", "UI_MANDATE_DEFAULT")).strip_edges()
	var mandate_mode: String = str(params.get("mandate_mode", "CASHFLOW")).strip_edges().to_upper()
	var planning_horizon: String = str(params.get("planning_horizon", "WEEK")).strip_edges().to_upper()
	var heat_ceiling: float = float(params.get("heat_ceiling", 0.65))
	var current_day: int = int(params.get("valid_from", CalendarHelperScript.get_current_sim_day(world_state)))
	var lock_days: int = int(params.get("commitment_lock_days", _default_lock_days_for_horizon(planning_horizon)))
	var lock_until_day: int = int(params.get("commitment_lock_until_day", current_day + lock_days))

	var raw_scope: Variant = params.get("scope_filter", {})
	var scope_filter: Dictionary = normalize_scope_filter(raw_scope if raw_scope is Dictionary else {})
	var target_metrics: Dictionary = params.get("target_metrics", {}) if params.get("target_metrics", {}) is Dictionary else {}

	var float_obl_id: int = int(params.get("float_obligation_id", 0))
	var remit_obl_id: int = int(params.get("remittance_obligation_id", 0))

	var mandate_id: int = int(params.get("mandate_id", 0))
	if DBManagerScript.is_database_open() and _has_org_mandates_table():
		var reason_id: int = DBManagerScript.get_label_id("CHANGE_REASON", "WORLD_GENERATION")
		var issuer_sql := "'%s'" % issuer_org_id.replace("'", "''") if not issuer_org_id.is_empty() else "NULL"
		var target_org_sql := "'%s'" % target_org_id.replace("'", "''") if not target_org_id.is_empty() else "NULL"
		var mgr_sql := "%d" % manager_res_id if manager_res_id > 0 else "NULL"
		var rep_sql := "%d" % reports_to_id if reports_to_id > 0 else "NULL"
		var float_sql := "%d" % float_obl_id if float_obl_id > 0 else "NULL"
		var remit_sql := "%d" % remit_obl_id if remit_obl_id > 0 else "NULL"

		DBManagerScript.query_rows("""
			INSERT INTO org_mandates (
				org_id, issuer_org_id, target_org_id, manager_resident_id, reports_to_resident_id,
				title, mandate_mode, scope_filter_json, planning_horizon, commitment_lock_until_day,
				heat_ceiling, target_metric_json, float_obligation_id, remittance_obligation_id,
				assistance_request_expires_day, is_active, valid_from, valid_to, change_reason_id
			) VALUES (
				'%s', %s, %s, %s, %s,
				'%s', '%s', '%s', '%s', %d,
				%.3f, '%s', %s, %s,
				-1, 1, %d, NULL, %d
			);
		""" % [
			org_id.replace("'", "''"),
			issuer_sql, target_org_sql, mgr_sql, rep_sql,
			title.replace("'", "''"),
			mandate_mode.replace("'", "''"),
			JSON.stringify(scope_filter).replace("'", "''"),
			planning_horizon.replace("'", "''"),
			lock_until_day,
			heat_ceiling,
			JSON.stringify(target_metrics).replace("'", "''"),
			float_sql, remit_sql,
			current_day,
			reason_id
		])
		var id_rows: Array = DBManagerScript.query_rows("SELECT last_insert_rowid() AS id;")
		if not id_rows.is_empty():
			mandate_id = int(id_rows[0].get("id", 0))

	if mandate_id <= 0:
		mandate_id = _next_memory_mandate_id(world_state)

	var record: Dictionary = {
		"mandate_id": mandate_id,
		"org_id": org_id,
		"issuer_org_id": issuer_org_id,
		"target_org_id": target_org_id,
		"manager_resident_id": manager_res_id,
		"reports_to_resident_id": reports_to_id,
		"title": title,
		"mandate_mode": mandate_mode,
		"scope_filter": scope_filter,
		"planning_horizon": planning_horizon,
		"commitment_lock_until_day": lock_until_day,
		"heat_ceiling": heat_ceiling,
		"target_metrics": target_metrics,
		"float_obligation_id": float_obl_id,
		"remittance_obligation_id": remit_obl_id,
		"assistance_request_expires_day": - 1,
		"is_active": true,
		"valid_from": current_day
	}

	if not world_state.has("org_mandates") or not (world_state["org_mandates"] is Dictionary):
		world_state["org_mandates"] = {}
	world_state["org_mandates"][mandate_id] = record
	return record

## Normalizes the 4-axis scope_filter dictionary (spatial, premises, commodities, verbs)
static func normalize_scope_filter(raw: Dictionary) -> Dictionary:
	var spatial: Array[String] = []
	for s in raw.get("spatial", raw.get("district_ids", ["*"])):
		var clean := str(s).strip_edges()
		if not clean.is_empty():
			spatial.append(clean)
	if spatial.is_empty():
		spatial.append("*")

	var premises: Array = []
	for p in raw.get("premises", raw.get("establishment_ids", ["*"])):
		if p is int:
			premises.append(p)
		else:
			var s_p := str(p).strip_edges()
			if s_p.is_valid_int():
				premises.append(int(s_p))
			elif not s_p.is_empty():
				premises.append(s_p.to_upper())
	if premises.is_empty():
		premises.append("*")

	var commodities: Array[String] = []
	for c in raw.get("commodities", raw.get("commodity_categories", ["*"])):
		var clean_c := str(c).strip_edges().to_upper()
		if not clean_c.is_empty():
			commodities.append(clean_c)
	if commodities.is_empty():
		commodities.append("*")

	var verbs: Array[String] = []
	for v in raw.get("verbs", raw.get("allowed_verbs", ["*"])):
		var clean_v := str(v).strip_edges().to_upper()
		if not clean_v.is_empty():
			verbs.append(clean_v)
	if verbs.is_empty():
		verbs.append("*")

	return {
		"spatial": spatial,
		"premises": premises,
		"commodities": commodities,
		"verbs": verbs
	}

## Evaluates whether an operation context matches all 4 axes of a mandate's scope_filter
static func matches_scope(scope_filter: Dictionary, context: Dictionary) -> bool:
	var norm := normalize_scope_filter(scope_filter)

	# 1. Spatial axis (district_id)
	var district_id: String = str(context.get("district_id", "")).strip_edges()
	if not norm["spatial"].has("*") and not district_id.is_empty():
		if not norm["spatial"].has(district_id):
			return false

	# 2. Premises axis (establishment_id int or sector_code String)
	var estab_id: int = int(context.get("establishment_id", 0))
	var sector_code: String = str(context.get("sector_code", "")).strip_edges().to_upper()
	if not norm["premises"].has("*"):
		var matched_premise := false
		if estab_id > 0 and norm["premises"].has(estab_id):
			matched_premise = true
		if not sector_code.is_empty() and norm["premises"].has(sector_code):
			matched_premise = true
		if (estab_id > 0 or not sector_code.is_empty()) and not matched_premise:
			return false

	# 3. Commodity axis (exact item_id or hierarchical category prefix)
	var item_id: String = str(context.get("item_id", "")).strip_edges().to_upper()
	var item_cat: String = str(context.get("category", "")).strip_edges().to_upper()
	if not norm["commodities"].has("*") and (not item_id.is_empty() or not item_cat.is_empty()):
		var matched_comm := false
		for entry in norm["commodities"]:
			if entry == item_id or entry == item_cat or item_cat.begins_with(entry + " / "):
				matched_comm = true
				break
		if not matched_comm:
			return false

	# 4. Verb axis
	var verb_code: String = str(context.get("verb", "")).strip_edges().to_upper()
	if not norm["verbs"].has("*") and not verb_code.is_empty():
		if not norm["verbs"].has(verb_code):
			return false

	return true

## Returns which of the 4 axes overlap between two mandates (empty array = disjoint scopes)
static func detect_scope_overlap(scope_a: Dictionary, scope_b: Dictionary) -> Array[String]:
	var a := normalize_scope_filter(scope_a)
	var b := normalize_scope_filter(scope_b)
	var overlapping_axes: Array[String] = []

	for axis in ["spatial", "premises", "commodities", "verbs"]:
		var list_a: Array = a[axis]
		var list_b: Array = b[axis]
		if list_a.has("*") or list_b.has("*"):
			overlapping_axes.append(axis)
			continue
		for item in list_a:
			if list_b.has(item):
				overlapping_axes.append(axis)
				break

	return overlapping_axes

## Opens a solicited assistance window allowing superior/player intervention without loyalty penalty
static func grant_assistance_window(world_state: Dictionary, mandate_id: int, expires_day: int) -> void:
	var mandates: Dictionary = world_state.get("org_mandates", {})
	if mandates.has(mandate_id) and mandates[mandate_id] is Dictionary:
		mandates[mandate_id]["assistance_request_expires_day"] = expires_day
	if DBManagerScript.is_database_open() and _has_org_mandates_table():
		DBManagerScript.query_rows(
			"UPDATE org_mandates SET assistance_request_expires_day = %d WHERE mandate_id = %d;" % [expires_day, mandate_id]
		)

## Revokes an active mandate, persists valid_to / is_active in SQLite, and applies mid-horizon loyalty friction if locked
static func revoke_mandate(world_state: Dictionary, mandate_id: int, current_sim_day: int = -1) -> Dictionary:
	var mandates: Dictionary = world_state.get("org_mandates", {})
	if not mandates.has(mandate_id) or not (mandates[mandate_id] is Dictionary):
		return {"revoked": false, "mandate_id": mandate_id}

	var mandate: Dictionary = mandates[mandate_id]
	var sim_day: int = current_sim_day if current_sim_day >= 0 else CalendarHelperScript.get_current_sim_day(world_state)
	var target_org_id: String = str(mandate.get("target_org_id", "")).strip_edges()
	var orgs: Dictionary = world_state.get("organizations", {})
	var is_arms_length: bool = false
	if not target_org_id.is_empty() and orgs.has(target_org_id) and orgs[target_org_id] is Dictionary:
		is_arms_length = str(orgs[target_org_id].get("autonomy_mode", "")).to_upper() == "ARMS_LENGTH"

	var auth: Dictionary = evaluate_intervention_authorization(mandate, sim_day, is_arms_length)
	var loyalty_delta: float = 0.0
	if not bool(auth.get("authorized", true)):
		loyalty_delta = float(auth.get("loyalty_delta", 0.0))
	mandate["is_active"] = false
	mandate["valid_to"] = sim_day

	if loyalty_delta != 0.0:
		if not target_org_id.is_empty() and orgs.has(target_org_id) and orgs[target_org_id] is Dictionary:
			orgs[target_org_id]["loyalty"] = clampf(float(orgs[target_org_id].get("loyalty", 0.75)) + loyalty_delta, 0.0, 1.0)
		var mgr_id: int = int(mandate.get("manager_resident_id", 0))
		var residents: Dictionary = world_state.get("residents", {})
		if mgr_id > 0:
			var res_key: Variant = mgr_id if residents.has(mgr_id) else str(mgr_id)
			if residents.has(res_key) and residents[res_key] is Dictionary:
				residents[res_key]["loyalty"] = clampf(float(residents[res_key].get("loyalty", 0.75)) + loyalty_delta, 0.0, 1.0)

	if DBManagerScript.is_database_open() and _has_org_mandates_table():
		DBManagerScript.query_rows(
			"UPDATE org_mandates SET is_active = 0, valid_to = %d WHERE mandate_id = %d;" % [sim_day, mandate_id]
		)

	return {
		"revoked": true,
		"mandate_id": mandate_id,
		"reason": str(auth.get("reason", "")),
		"loyalty_delta": loyalty_delta
	}

## Evaluates whether a direct intervention on a delegated mandate is authorized or triggers friction
static func evaluate_intervention_authorization(mandate: Dictionary, current_sim_day: int, is_arms_length_org: bool = false) -> Dictionary:
	var assist_until: int = int(mandate.get("assistance_request_expires_day", -1))
	if assist_until >= current_sim_day:
		return {
			"authorized": true,
			"reason": "SOLICITED_ASSISTANCE",
			"loyalty_delta": 0.04,
			"excuse_granted": false
		}

	var lock_until: int = int(mandate.get("commitment_lock_until_day", 0))
	if current_sim_day >= lock_until and not is_arms_length_org:
		return {
			"authorized": true,
			"reason": "HORIZON_WINDOW_OPEN",
			"loyalty_delta": 0.0,
			"excuse_granted": false
		}

	return {
		"authorized": false,
		"reason": "UNSOLICITED_ARMS_LENGTH_MEDDLING" if is_arms_length_org else "UNSOLICITED_MID_HORIZON_OVERRIDE",
		"loyalty_delta": - 0.22 if is_arms_length_org else -0.12,
		"excuse_granted": true
	}

## Resolves effective OPERATIONAL_TIME_MODIFIER (default 1.0) across establishment -> district -> borough
static func resolve_day_modifier(world_state: Dictionary, establishment_id: Variant, district_id: String = "") -> float:
	var est_rec: Dictionary = _lookup_establishment(world_state, establishment_id)
	if est_rec.has("operational_time_modifier"):
		return clampf(float(est_rec["operational_time_modifier"]), 0.0, 2.0)

	var resolved_dist: String = district_id.strip_edges()
	if resolved_dist.is_empty():
		resolved_dist = str(est_rec.get("district_id", "")).strip_edges()

	var districts: Dictionary = world_state.get("districts", {})
	if not resolved_dist.is_empty() and districts.has(resolved_dist) and districts[resolved_dist] is Dictionary:
		var d_rec: Dictionary = districts[resolved_dist]
		if d_rec.has("operational_time_modifier"):
			return clampf(float(d_rec["operational_time_modifier"]), 0.0, 2.0)
		var borough_id: String = str(d_rec.get("borough_id", "")).strip_edges()
		var boroughs: Dictionary = world_state.get("boroughs", {})
		if not borough_id.is_empty() and boroughs.has(borough_id) and boroughs[borough_id] is Dictionary:
			if boroughs[borough_id].has("operational_time_modifier"):
				return clampf(float(boroughs[borough_id]["operational_time_modifier"]), 0.0, 2.0)

	return 1.0

## Computes daily 15-minute operational lot capacity and unit throughput for an establishment.
## Fails noisily ("cannot be done due to lack of information") if shift_lots or lots_per_unit is unconfigured.
static func compute_establishment_daily_capacity(
	world_state: Dictionary,
	establishment_id: Variant,
	sim_day: int,
	params: Dictionary = {}
) -> Dictionary:
	var est_rec: Dictionary = _lookup_establishment(world_state, establishment_id)
	if est_rec.is_empty():
		var missing_est_err := "cannot be done due to lack of information: establishment '%s' not found." % str(establishment_id)
		push_error("[OrgMandateManager FATAL] %s" % missing_est_err)
		return {"ok": false, "error": missing_est_err, "effective_lots": 0, "unit_capacity": 0}

	var shift_lots: int = int(params.get("shift_lots", est_rec.get("shift_lots", 0)))
	if shift_lots <= 0:
		var worker_ids: Array = est_rec.get("assigned_worker_ids", [])
		var residents: Dictionary = world_state.get("residents", {})
		var total_worker_lots: int = 0
		var valid_workers: int = 0
		for w_id in worker_ids:
			var w_key: Variant = int(str(w_id)) if str(w_id).is_valid_int() else w_id
			var w_rec: Dictionary = residents.get(w_key, residents.get(str(w_id), {}))
			var week_str: String = str(w_rec.get("available_hours_week", "")).strip_edges()
			if not week_str.is_empty():
				total_worker_lots += CalendarHelperScript.get_day_lots_for_day(week_str, sim_day)
				valid_workers += 1
		if valid_workers > 0:
			shift_lots = int(round(float(total_worker_lots) / float(valid_workers)))

	if shift_lots <= 0:
		var missing_shift_err := "cannot be done due to lack of information: 'shift_lots' unconfigured for establishment '%s'." % str(establishment_id)
		push_error("[OrgMandateManager FATAL] %s" % missing_shift_err)
		return {"ok": false, "error": missing_shift_err, "effective_lots": 0, "unit_capacity": 0}

	var lots_per_unit: int = int(params.get("lots_per_unit", est_rec.get("lots_per_unit", 0)))
	if lots_per_unit <= 0:
		var recipe_id: String = str(params.get("recipe_id", est_rec.get("active_recipe_id", ""))).strip_edges()
		var recipes: Dictionary = world_state.get("recipe_registry", {})
		if not recipe_id.is_empty() and recipes.has(recipe_id) and recipes[recipe_id] is Dictionary:
			var r_def: Dictionary = recipes[recipe_id]
			if r_def.has("lots_per_unit") and int(r_def["lots_per_unit"]) > 0:
				lots_per_unit = int(r_def["lots_per_unit"])
			elif r_def.has("duration_hours") and float(r_def["duration_hours"]) > 0.0:
				lots_per_unit = CalendarHelperScript.hours_to_lots(float(r_def["duration_hours"]))

	if lots_per_unit <= 0:
		var missing_unit_err := "cannot be done due to lack of information: 'lots_per_unit' unconfigured for establishment '%s'." % str(establishment_id)
		push_error("[OrgMandateManager FATAL] %s" % missing_unit_err)
		return {"ok": false, "error": missing_unit_err, "effective_lots": 0, "unit_capacity": 0}

	var manned_workers: int = maxi(0, int(params.get("manned_workers", est_rec.get("manned_workers", 0))))
	var manned_machines: int = maxi(0, int(params.get("manned_machines", est_rec.get("manned_machines", 0))))
	var manager_mod: float = maxf(0.0, float(params.get("manager_mod", est_rec.get("manager_mod", 1.0))))
	var day_modifier: float = float(params.get("day_modifier", resolve_day_modifier(world_state, establishment_id)))

	var raw_lots: float = 0.0
	var drive_mode: String = "LABOR_DRIVEN"
	if manned_machines > 0:
		drive_mode = "MACHINE_DRIVEN"
		var reliability: float = clampf(float(params.get("machine_reliability", est_rec.get("machine_reliability", 1.0))), 0.0, 2.0)
		var skill_mod: float = maxf(0.0, float(params.get("worker_skill_mod", est_rec.get("worker_skill_mod", 1.0))))
		raw_lots = float(manned_machines) * float(shift_lots) * reliability * skill_mod * manager_mod * day_modifier
	else:
		raw_lots = float(manned_workers) * float(shift_lots) * manager_mod * day_modifier

	var effective_lots: int = maxi(0, floori(raw_lots))
	var unit_capacity: int = floori(float(effective_lots) / float(lots_per_unit))

	return {
		"ok": true,
		"establishment_id": establishment_id,
		"drive_mode": drive_mode,
		"shift_lots": shift_lots,
		"lots_per_unit": lots_per_unit,
		"day_modifier": day_modifier,
		"manager_mod": manager_mod,
		"effective_lots": effective_lots,
		"unit_capacity": unit_capacity
	}

## Aggregates daily 15-minute operational lot capacity across all active establishments of an organization
## matching scope_filter. Fails noisily if any matched establishment lacks required parameters.
static func compute_organization_daily_capacity(
	world_state: Dictionary,
	org_id: String,
	sim_day: int,
	scope_filter: Dictionary = {},
	params: Dictionary = {}
) -> Dictionary:
	var clean_org: String = org_id.strip_edges()
	if clean_org.is_empty():
		var err_org := "cannot be done due to lack of information: 'org_id' is empty."
		push_error("[OrgMandateManager FATAL] %s" % err_org)
		return {"ok": false, "error": err_org, "effective_lots": 0, "unit_capacity": 0, "establishments": []}

	var estabs: Dictionary = world_state.get("establishments", {})
	var est_keys: Array = estabs.keys()
	est_keys.sort()

	var total_lots: int = 0
	var total_units: int = 0
	var breakdown: Array[Dictionary] = []

	for e_key in est_keys:
		var est = estabs[e_key]
		if not (est is Dictionary) or bool(est.get("is_closed", false)):
			continue
		if str(est.get("owner_org_id", "")).strip_edges() != clean_org:
			continue
		var est_id: Variant = est.get("establishment_id", e_key)
		if not scope_filter.is_empty():
			var ctx: Dictionary = {
				"district_id": str(est.get("district_id", "")),
				"establishment_id": int(str(est_id)) if str(est_id).is_valid_int() else 0,
				"sector_code": str(est.get("sector_code", est.get("category_code", "")))
			}
			if not matches_scope(scope_filter, ctx):
				continue

		var cap_res: Dictionary = compute_establishment_daily_capacity(world_state, est_id, sim_day, params)
		if not bool(cap_res.get("ok", false)):
			return {
				"ok": false,
				"error": str(cap_res.get("error", "cannot be done due to lack of information")),
				"effective_lots": 0,
				"unit_capacity": 0,
				"establishments": breakdown
			}
		total_lots += int(cap_res["effective_lots"])
		total_units += int(cap_res["unit_capacity"])
		breakdown.append(cap_res)

	return {
		"ok": true,
		"org_id": clean_org,
		"effective_lots": total_lots,
		"unit_capacity": total_units,
		"establishments": breakdown
	}

static func _lookup_establishment(world_state: Dictionary, establishment_id: Variant) -> Dictionary:
	var estabs: Dictionary = world_state.get("establishments", {})
	var id_str: String = str(establishment_id).strip_edges()
	if estabs.has(establishment_id) and estabs[establishment_id] is Dictionary:
		return estabs[establishment_id]
	if estabs.has(id_str) and estabs[id_str] is Dictionary:
		return estabs[id_str]
	if id_str.is_valid_int() and estabs.has(int(id_str)) and estabs[int(id_str)] is Dictionary:
		return estabs[int(id_str)]
	return {}

## Resolves macro aggregate performance for an ARMS_LENGTH subsidiary organization on its reporting cadence
static func resolve_arms_length_macro_cycle(world_state: Dictionary, mandate: Dictionary, current_sim_day: int) -> Dictionary:
	var target_org_id: String = str(mandate.get("target_org_id", "")).strip_edges()
	var target_metrics: Dictionary = mandate.get("target_metrics", {})
	var expected_remittance: float = float(target_metrics.get("remittance_target", 0.0))
	var heat_ceiling: float = float(mandate.get("heat_ceiling", 0.65))

	var org_state: Dictionary = world_state.get("organizations", {}).get(target_org_id, {})
	var current_heat: float = float(org_state.get("police_heat", 0.15))
	var org_loyalty: float = float(org_state.get("loyalty", 0.75))

	var capacity_report: Dictionary = {}
	var committed_lots: int = int(target_metrics.get("committed_lots", 0))
	if committed_lots > 0 and not target_org_id.is_empty():
		capacity_report = compute_organization_daily_capacity(
			world_state,
			target_org_id,
			current_sim_day,
			mandate.get("scope_filter", {}),
			target_metrics
		)
		if ImpactRouterScript.has_sink("OPERATIONAL_TIME"):
			ImpactRouterScript.dispatch_delta(world_state, target_org_id, "OPERATIONAL_TIME", float(committed_lots))

	# Skimming & variance driven by subsidiary loyalty and heat
	var skim_ratio: float = clampf((0.85 - org_loyalty) * 0.35, 0.0, 0.30)
	var actual_remittance: float = roundf(expected_remittance * (1.0 - skim_ratio) * 100.0) / 100.0
	var heat_breached: bool = current_heat > heat_ceiling
	var target_missed: bool = expected_remittance > 0.0 and actual_remittance < (expected_remittance * 0.85)
	var capacity_shortfall: bool = not capacity_report.is_empty() and (
		not bool(capacity_report.get("ok", true)) or committed_lots > int(capacity_report.get("effective_lots", 0))
	)

	var remit_obl_id: int = int(mandate.get("remittance_obligation_id", 0))
	if remit_obl_id > 0 and actual_remittance > 0.0 and DBManagerScript.is_database_open():
		var obl_row: Dictionary = ObligationLedgerScript.get_obligation(remit_obl_id)
		if not obl_row.is_empty():
			var payer_ref: String = ObligationLedgerScript.format_scoped_entity(str(obl_row["debtor_scope"]), str(obl_row["debtor_id"]))
			var payee_ref: String = ObligationLedgerScript.format_scoped_entity(str(obl_row["creditor_scope"]), str(obl_row["creditor_id"]))
			ObligationLedgerScript.initiate_settlement(
				remit_obl_id,
				payer_ref,
				payee_ref,
				actual_remittance,
				"PHYSICAL_CASH",
				current_sim_day
			)

	return {
		"target_org_id": target_org_id,
		"mandate_id": int(mandate.get("mandate_id", 0)),
		"expected_remittance": expected_remittance,
		"actual_remittance": actual_remittance,
		"skim_ratio": skim_ratio,
		"current_heat": current_heat,
		"heat_breached": heat_breached,
		"target_missed": target_missed,
		"capacity_shortfall": capacity_shortfall,
		"capacity_report": capacity_report,
		"requires_exception_alert": heat_breached or target_missed or capacity_shortfall
	}

static func _default_lock_days_for_horizon(horizon: String) -> int:
	match horizon.to_upper():
		"DAY": return 0
		"WEEK": return 7
		"MONTH": return 28
		"QUARTER": return 84
		_: return 7

static func _next_memory_mandate_id(world_state: Dictionary) -> int:
	var max_id: int = 0
	var mandates: Dictionary = world_state.get("org_mandates", {})
	for k in mandates.keys():
		if int(k) > max_id:
			max_id = int(k)
	return max_id + 1

static func _has_org_mandates_table() -> bool:
	var rows: Array = DBManagerScript.query_rows(
		"SELECT COUNT(*) AS cnt FROM sqlite_master WHERE type='table' AND name='org_mandates';"
	)
	return not rows.is_empty() and int(rows[0].get("cnt", 0)) > 0