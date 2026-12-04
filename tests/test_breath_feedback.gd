extends "res://tests/suite.gd"
## 4 Dec 2026: the side not looked at is named; the breathing instruction combines mask and
## squeezes; the instructor answers the squeezes actually given (two, one, none), after
## time to act, and only squeezes with the mask on the face count.

func run() -> Array[String]:
	failures.clear()
	var ui: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/ui_texts.json")).strings
	var steps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/coach_steps.json"))
	check(str(ui.en["coach.breaths_two_done"]) == "You have given two breaths.", "two squeezes, word for word")
	check(str(ui.en["coach.breaths_one_more"]) == "You have given one breath. Give one more.", "one squeeze, word for word")
	check(str(ui.en["coach.breaths_none"]) == "You haven't given any breaths yet. Squeeze the bag to give two breaths.", "no squeeze, word for word")
	check(str(steps.en.breaths) == "Place the breathing mask over the person's mouth and nose, then give two breaths by squeezing the bag twice.", "the breathing instruction, word for word")
	for lang in ["en", "de", "pl"]:
		for key in ["coach.look_left_first", "coach.look_right_first", "coach.breaths_two_done", "coach.breaths_one_more", "coach.breaths_none"]:
			check(str(ui[lang].get(key, "")) != "", "%s in %s" % [key, lang])
			check(ResourceLoader.exists("res://assets/audio/coaching/%s/%s.wav" % [lang, key.replace(".", "_")]), "%s recorded in %s" % [key, lang])
		check(ResourceLoader.exists("res://assets/audio/coaching/%s/dispatcher_breaths.wav" % lang), "the dispatcher's breathing instruction in " + lang)
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(src.contains('look_key = "coach.look_right_first"') and src.contains('look_key = "coach.look_left_first"'), "the missing side is named")
	check(src.contains('"coach.breaths_two_done"') and src.find('"coach.breaths_two_done"') < src.find("if scenario.submit_action(action, details):"), "two breaths are confirmed before the dispatcher's resume")
	check(src.contains("NO_BREATH_WAIT_MS := 12000") and src.contains("ONE_BREATH_WAIT_MS := 6000"), "time to act before a reminder")
	check(not src.contains('"coach.bvm_place_mask", _language'), "no second, older reminder")
	var bvm_src := FileAccess.get_file_as_string("res://scripts/mannequin/bvm_device.gd") if FileAccess.file_exists("res://scripts/mannequin/bvm_device.gd") else ""
	if bvm_src != "": check(bvm_src.contains("State.PLACED"), "breaths count only with the mask placed")
	return failures
