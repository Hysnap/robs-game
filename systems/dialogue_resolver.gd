# res://systems/dialogue_resolver.gd
class_name DialogueResolver extends RefCounted

static func format_feedback(raw_result: Variant, staff: Dictionary, dialect: Dictionary, feedback_data: Dictionary) -> String:
	# 1. Unpack either an EngineResult or a Dictionary result cleanly
	var code: String = ""
	var verb: String = ""
	var context: Dictionary = {}

	if raw_result is EngineResult:
		code = raw_result.get_code_string()
		verb = raw_result.verb.to_upper()
		context = raw_result.context
	elif raw_result is Dictionary:
		code = raw_result.get("code", "SUCCESS" if raw_result.get("success", true) else "FAILED")
		verb = raw_result.get("verb", "").to_upper()
		context = raw_result.get("context", {})
		# Fallback: if context is empty, harvest top-level keys from the action result
		if context.is_empty():
			context = raw_result.duplicate()
	else:
		return "Invalid result payload passed to DialogueResolver."

	var subvariant: String = str(context.get("intent", context.get("mode", ""))).strip_edges().to_upper()
	var scoped_code: String = "%s:%s" % [code, subvariant] if not subvariant.is_empty() else ""
	var templates: Array = []

	# 2. Action Colocated Override (Tier 1: scoped subvariant first, then base code)
	var verb_bank: Dictionary = feedback_data.get("verbs", {}).get(verb, {})
	if not verb_bank.is_empty():
		if not scoped_code.is_empty():
			templates = verb_bank.get(scoped_code, [])
		if templates.is_empty():
			templates = verb_bank.get(code, [])

	# 3. Universal Shared Template (Tier 2: scoped subvariant first, then base code)
	if templates.is_empty():
		var shared_bank: Dictionary = feedback_data.get("shared", {})
		if not scoped_code.is_empty():
			templates = shared_bank.get(scoped_code, [])
		if templates.is_empty():
			templates = shared_bank.get(code, [])

	# 4. Engine Diagnostic Fallback (Tier 3)
	if templates.is_empty():
		return "%s: Completed %s with status [%s]" % [staff.get("name", "Staff"), verb, code]

	# 5. Token replacement ({amount}, {target_item}, {target_location}, etc.)
	var text: String = str(templates.pick_random())
	for k in context.keys():
		text = text.replace("{%s}" % k, str(context[k]))
	text = text.replace("{verb}", verb)

	# 6. Optional Dialect Affixes (applied before slang replacements so {boss} etc. resolve)
	var affixes: Dictionary = dialect.get("affixes", {})
	if not affixes.is_empty():
		var openers: Array = affixes.get("openers", [])
		var opener_chance: float = float(affixes.get("opener_chance", 0.30))
		if not openers.is_empty() and randf() < opener_chance:
			text = "%s %s" % [str(openers.pick_random()), text]

		var closers: Array = affixes.get("closers", [])
		var closer_chance: float = float(affixes.get("closer_chance", 0.25))
		if not closers.is_empty() and randf() < closer_chance:
			text = "%s %s" % [text, str(closers.pick_random())]

	# 7. Dialect slang replacements ({wedge}, {shut}, {done}, etc.)
	var replacements: Dictionary = dialect.get("replacements", {})
	for placeholder in replacements.keys():
		while text.contains(placeholder):
			var options: Array = replacements[placeholder]
			var chosen: String = str(options.pick_random()) if not options.is_empty() else placeholder
			text = text.replace(placeholder, chosen)

	return "%s: \"%s\"" % [staff.get("name", "Staff").to_upper(), text]