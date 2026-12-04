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
	# Marek fetches both, in every language.
	var lines: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/bystander_lines.json"))
	check(str(lines.marek_go_aed.en) == "I'll get both the defibrillator and the breathing equipment.", "Marek's line, word for word")
	for lang in ["en", "de", "pl"]:
		var line := str(lines.marek_go_aed[lang]).to_lower()
		check(line.contains("defibr") and (line.contains("breathing") or line.contains("beatmung") or line.contains("oddych")), "Marek names both in " + lang)
		check(ResourceLoader.exists("res://assets/audio/tts_%s/marek_go_aed.wav" % lang), "Marek's line is recorded in " + lang)
	return failures
