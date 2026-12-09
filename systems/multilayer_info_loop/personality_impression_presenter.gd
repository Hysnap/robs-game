# res://systems/multilayer_info_loop/personality_impression_presenter.gd
class_name PersonalityImpressionPresenter
extends RefCounted

const _IntelManager = preload("res://systems/multilayer_info_loop/intel_manager.gd")

const _FLAG_TOKEN_POOLS: Dictionary = {
	"OCEAN_AGREE_HIGH": {
		"mild": ["UI_PERS_OCEAN_AGREE_HIGH_MILD_1", "UI_PERS_OCEAN_AGREE_HIGH_MILD_2"],
		"strong": ["UI_PERS_OCEAN_AGREE_HIGH_STRONG_1", "UI_PERS_OCEAN_AGREE_HIGH_STRONG_2"]
	},
	"OCEAN_AGREE_LOW": {
		"mild": ["UI_PERS_OCEAN_AGREE_LOW_MILD_1", "UI_PERS_OCEAN_AGREE_LOW_MILD_2"],
		"strong": ["UI_PERS_OCEAN_AGREE_LOW_STRONG_1", "UI_PERS_OCEAN_AGREE_LOW_STRONG_2"]
	},
	"OCEAN_CONSC_HIGH": {
		"mild": ["UI_PERS_OCEAN_CONSC_HIGH_MILD_1", "UI_PERS_OCEAN_CONSC_HIGH_MILD_2"],
		"strong": ["UI_PERS_OCEAN_CONSC_HIGH_STRONG_1", "UI_PERS_OCEAN_CONSC_HIGH_STRONG_2"]
	},
	"OCEAN_CONSC_LOW": {
		"mild": ["UI_PERS_OCEAN_CONSC_LOW_MILD_1", "UI_PERS_OCEAN_CONSC_LOW_MILD_2"],
		"strong": ["UI_PERS_OCEAN_CONSC_LOW_STRONG_1", "UI_PERS_OCEAN_CONSC_LOW_STRONG_2"]
	},
	"OCEAN_EXTRA_HIGH": {
		"mild": ["UI_PERS_OCEAN_EXTRA_HIGH_MILD_1", "UI_PERS_OCEAN_EXTRA_HIGH_MILD_2"],
		"strong": ["UI_PERS_OCEAN_EXTRA_HIGH_STRONG_1", "UI_PERS_OCEAN_EXTRA_HIGH_STRONG_2"]
	},
	"OCEAN_EXTRA_LOW": {
		"mild": ["UI_PERS_OCEAN_EXTRA_LOW_MILD_1", "UI_PERS_OCEAN_EXTRA_LOW_MILD_2"],
		"strong": ["UI_PERS_OCEAN_EXTRA_LOW_STRONG_1", "UI_PERS_OCEAN_EXTRA_LOW_STRONG_2"]
	},
	"OCEAN_NEURO_HIGH": {
		"mild": ["UI_PERS_OCEAN_NEURO_HIGH_MILD_1", "UI_PERS_OCEAN_NEURO_HIGH_MILD_2"],
		"strong": ["UI_PERS_OCEAN_NEURO_HIGH_STRONG_1", "UI_PERS_OCEAN_NEURO_HIGH_STRONG_2"]
	},
	"OCEAN_NEURO_LOW": {
		"mild": ["UI_PERS_OCEAN_NEURO_LOW_MILD_1", "UI_PERS_OCEAN_NEURO_LOW_MILD_2"],
		"strong": ["UI_PERS_OCEAN_NEURO_LOW_STRONG_1", "UI_PERS_OCEAN_NEURO_LOW_STRONG_2"]
	},
	"OCEAN_OPEN_HIGH": {
		"mild": ["UI_PERS_OCEAN_OPEN_HIGH_MILD_1", "UI_PERS_OCEAN_OPEN_HIGH_MILD_2"],
		"strong": ["UI_PERS_OCEAN_OPEN_HIGH_STRONG_1", "UI_PERS_OCEAN_OPEN_HIGH_STRONG_2"]
	},
	"OCEAN_OPEN_LOW": {
		"mild": ["UI_PERS_OCEAN_OPEN_LOW_MILD_1", "UI_PERS_OCEAN_OPEN_LOW_MILD_2"],
		"strong": ["UI_PERS_OCEAN_OPEN_LOW_STRONG_1", "UI_PERS_OCEAN_OPEN_LOW_STRONG_2"]
	}
}

const _BALANCED_TOKENS: Array[String] = [
	"UI_PERS_BALANCED_1",
	"UI_PERS_BALANCED_2",
	"UI_PERS_BALANCED_3"
]

## Resolves an intel-gated, translation-safe character impression string from persisted PERSONALITY_TRAIT rows
static func build_character_impression(
	resident_id: int,
	persisted_traits: Array,
	intel_score: float,
	observer_org_id: String = "",
	ocean_rules: Dictionary = {}
) -> String:
	if resident_id <= 0:
		return str(TranslationServer.translate("UI_INTEL_UNKNOWN"))

	if not _IntelManager.is_entity_known(intel_score, "RESIDENT") or intel_score < 20.0:
		return str(TranslationServer.translate("UI_INTEL_UNKNOWN"))

	var strong_threshold: float = 0.65
	var rules: Dictionary = ocean_rules.get("personality_flag_rules", {})
	if rules is Dictionary and rules.has("strong_excess_threshold"):
		strong_threshold = clampf(float(rules["strong_excess_threshold"]), 0.05, 0.95)

	var sorted_traits: Array[Dictionary] = []
	for entry in persisted_traits:
		if entry is Dictionary:
			var code: String = str(entry.get("trait_code", entry.get("code", ""))).strip_edges().to_upper()
			if _FLAG_TOKEN_POOLS.has(code):
				sorted_traits.append({
					"code": code,
					"severity": float(entry.get("severity", 0.5))
				})

	sorted_traits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["severity"]) > float(b["severity"])
	)

	if sorted_traits.is_empty():
		var bal_idx: int = posmod(hash("%d:%s:BALANCED" % [resident_id, observer_org_id]), _BALANCED_TOKENS.size())
		return str(TranslationServer.translate(_BALANCED_TOKENS[bal_idx]))

	# Moderate familiarity (20.0 - 59.9) surfaces only the strongest observable trait impression
	var max_traits: int = 1 if intel_score < 60.0 else sorted_traits.size()
	var lines: PackedStringArray = PackedStringArray()
	for i in range(mini(max_traits, sorted_traits.size())):
		var t_item: Dictionary = sorted_traits[i]
		var code: String = str(t_item["code"])
		var sev: float = float(t_item["severity"])
		var pool_set: Dictionary = _FLAG_TOKEN_POOLS[code]
		var band_key: String = "strong" if sev >= strong_threshold else "mild"
		var token_list: Array = pool_set[band_key]
		var pick_idx: int = posmod(hash("%d:%s:%s" % [resident_id, observer_org_id, code]), token_list.size())
		var token_key: String = str(token_list[pick_idx])
		var translated: String = str(TranslationServer.translate(token_key)).strip_edges()
		if not translated.is_empty() and not lines.has(translated):
			lines.append(translated)

	if lines.is_empty():
		return str(TranslationServer.translate("UI_INTEL_UNKNOWN"))
	return " ".join(lines)

## Formats a localized standing descriptor for a non-leader crew operative or known contact
static func build_standing_display(
	is_leader: bool,
	has_loyalty: bool,
	loyalty: float,
	has_affinity: bool,
	avg_affinity: float
) -> String:
	if is_leader:
		return "-"

	var token_key: String = ""
	if has_loyalty:
		if loyalty >= 0.70:
			token_key = "UI_STANDING_LOYAL"
		elif loyalty >= 0.45:
			token_key = "UI_STANDING_STEADY"
		elif loyalty >= 0.25:
			token_key = "UI_STANDING_WARY"
		else:
			token_key = "UI_STANDING_STRAINED"
	elif has_affinity:
		if avg_affinity >= 0.70:
			token_key = "UI_STANDING_LOYAL"
		elif avg_affinity >= 0.45:
			token_key = "UI_STANDING_STEADY"
		elif avg_affinity >= 0.25:
			token_key = "UI_STANDING_WARY"
		else:
			token_key = "UI_STANDING_STRAINED"
	else:
		token_key = "UI_INTEL_UNKNOWN"

	return str(TranslationServer.translate(token_key))