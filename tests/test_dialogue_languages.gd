extends "res://tests/suite.gd"
## 4 Dec 2026 ("make all dialogues equivalent across German, English and Polish"): every
## recorded line exists in all three languages, each role keeps one form of address in
## German (the instructor "Sie", the dispatcher on the phone "du"), and the AED says the
## same thing in each language ("Shock delivered" alone; the dispatcher says to resume).

func _json(path: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func run() -> Array[String]:
	failures.clear()
	var coach: Dictionary = _json("res://assets/audio/coaching/manifest.json")
	var groups := {}
	for clip: Dictionary in coach.clips:
		var speaker := str(clip.get("speaker", "instructor"))
		var name := str(clip.path).get_file()
		var group: Dictionary = groups.get(speaker + ":" + name, {})
		group[str(clip.language)] = str(clip.text)
		groups[speaker + ":" + name] = group
		check(ResourceLoader.exists(str(clip.path)), "clip file exists: " + str(clip.path))
	for id: String in groups:
		for lang in ["en", "de", "pl"]:
			check(groups[id].has(lang), "%s is recorded in %s" % [id, lang])
	var informal := RegEx.create_from_string("(?i)\\b(du|dich|dir|dein|deine|deinen)\\b")
	var formal := RegEx.create_from_string("\\b(Sie|Ihre|Ihren|Ihr)\\b")
	for id: String in groups:
		var german := str(groups[id].get("de", ""))
		if id.begins_with("instructor:"):
			check(informal.search(german) == null, "the instructor says 'Sie' in German: " + german.left(60))
		elif id.begins_with("dispatcher:"):
			check(formal.search(german) == null, "the dispatcher says 'du' in German: " + german.left(60))
	# The device's own voice and the people's lines that play in this scenario.
	var lines: Dictionary = _json("res://data/bystander_lines.json")
	for key in ["aed_pads", "aed_analyse", "aed_shock_advised", "aed_press_shock", "aed_shocked", "aed_no_shock",
			"aed_stop_cpr", "anna_arrive", "marek_go_aed", "marek_take_aed"]:
		for lang in ["en", "de", "pl"]:
			check(str(lines[key].get(lang, "")) != "", "%s has a %s text" % [key, lang])
			check(ResourceLoader.exists("res://assets/audio/tts_%s/%s.wav" % [lang, key]), "%s is recorded in %s" % [key, lang])
	for key: String in lines:
		if key.begins_with("_"): continue
		for lang in ["en", "de", "pl"]:
			check(lines[key].has(lang), "%s has a %s text" % [key, lang])
	for lang in ["en", "de", "pl"]:
		var shocked := str(lines.aed_shocked[lang]).to_lower()
		check(not shocked.contains("compress") and not shocked.contains("herzdruck") and not shocked.contains("uciska"),
			"the AED only says the shock was delivered (%s)" % lang)
		check(str(lines.aed_shock_advised[lang]).split(".", false).size() == 3, "shock advised, stand back, press: one line (%s)" % lang)
	return failures
