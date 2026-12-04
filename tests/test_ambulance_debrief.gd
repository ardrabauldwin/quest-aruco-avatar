extends "res://tests/suite.gd"
## 4 Dec 2026 ("after the second group of compressions and breathing, let the ambulance
## arrive and the debrief occur").

func run() -> Array[String]:
	failures.clear()
	var ui: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/ui_texts.json")).strings
	for lang in ["en", "de", "pl"]:
		for key in ["coach.ems_coming", "coach.ems_takeover", "coach.debrief_intro"]:
			check(str(ui[lang].get(key, "")) != "", "%s in %s" % [key, lang])
			check(ResourceLoader.exists("res://assets/audio/coaching/%s/%s.wav" % [lang, key.replace(".", "_")]), "%s recorded in %s" % [key, lang])
	check(ResourceLoader.exists("res://assets/audio/sfx/siren.wav"), "a siren comes closer")
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(src.contains("const AMBULANCE_AFTER_SETS := 2"), "after the second set")
	check(src.contains("if _sets_of_30 >= AMBULANCE_AFTER_SETS and _ambulance_phase == 0: _ambulance_phase = 1"), "due with the second breath of that set")
	check(src.contains('if _ambulance_phase == 1 and key == "compressions":'), "its line replaces \"resume compressions\"")
	check(src.contains('scenario.submit_action("handover", {"source": "ambulance"})'), "the paramedics take over: the scenario ends")
	check(src.contains("_start_debrief.call_deferred()") and src.contains("_open_briefing()"), "the debrief opens")
	# The scenario: a handover during CPR ends it as a handover.
	var scenario := NaretScenario.new()
	for action in ["start", "begin_check", "check_responsiveness", "call_emergency", "check_breathing"]: scenario.submit_action(action)
	for set in 2:
		for i in 30: scenario.submit_action("compression", {"source": "hand_tracking"})
		scenario.submit_action("ventilation"); scenario.submit_action("ventilation")
	check(scenario.cycles == 2, "two sets of 30:2")
	check(scenario.submit_action("handover", {"source": "ambulance"}) and scenario.state == NaretScenario.State.RECOVERY and scenario.outcome == "simulated_handover", "handover ends the scenario")
	scenario.free()
	return failures
