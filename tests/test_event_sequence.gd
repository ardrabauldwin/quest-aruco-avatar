extends "res://tests/suite.gd"
## 4 Dec 2026 ("rearrange the dialogue and event sequence"): each announcement is tied to
## its event, nothing overlaps or is cut off, and the same holds in EN, DE and PL.

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var audio := NaretAudioManager.new()
	tree.root.add_child(audio)
	audio._preparing = true # Keep everything in the queue to look at the order.
	audio.instructor_voice = "dispatcher"
	# "The AED is here" is said the moment it arrives; a newer step line does not drop it.
	audio.speak("The AED is here. Switch it on now: touch its green power button.", "en", "", "guide_event")
	audio.speak("Start chest compressions now.", "en", "", "instructor")
	audio.speak("Now two breaths.", "en", "", "instructor")
	check(audio._pending.size() == 2, "the AED line stays queued behind newer step lines")
	check(audio._pending[0].speaker == "guide_event" and audio._pending[0].voice == "dispatcher", "the AED line comes first, in the dispatcher's voice")
	check(audio._pending[1].text.begins_with("Now two") or audio._pending[1].get("instructor_text", "").begins_with("Now two"), "only the newest step line waits behind it")
	audio._pending.clear()
	audio.instructor_voice = ""
	audio.speak("The AED is here.", "en", "", "guide_event")
	check(audio._pending[0].voice == "instructor", "before the call the same line is the instructor's")
	audio.queue_free()
	var main_source := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(main_source.contains("director.device_delivered.connect(_announce_aed_arrival)"), "the AED is announced when it is delivered")
	check(not main_source.contains("_aed_arrival_pending"), "the AED announcement is not held back for the breaths")
	check(main_source.contains('if action == "ventilation" and _breaths_held:'), "breaths count only after the breathing instruction")
	check(not main_source.contains('coach.report_safety", _language)\n\t\t_toast(line)'), "the safety question is not asked again after the look")
	# The device knows of its shock before the scenario announces "resume compressions".
	check(main_source.find("aed.shock()") < main_source.find("if scenario.submit_action(action, details):"), "the AED marks the shock before the next step is announced")
	# With the AED there and its pads not on, no breaths: not spoken, not counted.
	var main: Node = load("res://scripts/main.gd").new()
	var scenario := NaretScenario.new()
	main.scenario = scenario
	for action in ["start", "begin_check", "check_responsiveness", "call_emergency", "check_breathing"]: scenario.submit_action(action)
	for i in 30: scenario.submit_action("compression", {"source": "hand_tracking"})
	scenario.aed_available = false
	check(not main._aed_before_breaths(), "without the AED the breaths follow the 30")
	scenario.aed_available = true
	check(main._aed_before_breaths(), "the AED is there: pads before breaths")
	check(main_source.contains('if action == "ventilation" and _aed_before_breaths():'), "a breath during pad placement is not counted")
	scenario.aed_attached = true
	check(not main._aed_before_breaths(), "once the pads are on, the next breaths are allowed again")
	scenario.aed_attached = false
	scenario.aed_available = false
	var helper: Node = load("res://scripts/scenario/aed_helper_director.gd").new()
	main.director = helper
	helper.fetching = true
	check(not main._aed_before_breaths(), "Marek still on his way at 30: the breaths are given, nobody waits")
	helper.fetching = false
	helper.delivered = true
	scenario.aed_available = true
	check(main._aed_before_breaths(), "he has put it down: the AED is next")
	main.director = null
	helper.free()
	scenario.free()
	main.free()
	check(load("res://scripts/scenario/aed_helper_director.gd").RETURN_BY_COMPRESSION < 30, "Marek turns back before the 30th compression")
	# Marek fetches both, in every language.
	var lines: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/bystander_lines.json"))
	check(str(lines.marek_go_aed.en) == "I'll get both the defibrillator and the breathing equipment.", "Marek's line, word for word")
	for lang in ["en", "de", "pl"]:
		var line := str(lines.marek_go_aed[lang]).to_lower()
		check(line.contains("defibr") and (line.contains("breathing") or line.contains("beatmung") or line.contains("oddych")), "Marek names both in " + lang)
		check(ResourceLoader.exists("res://assets/audio/tts_%s/marek_go_aed.wav" % lang), "Marek's line is recorded in " + lang)
	return failures
