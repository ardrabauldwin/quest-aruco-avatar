extends "res://tests/suite.gd"
## 4 Dec 2026: once the 112 call connects the dispatcher guides; the instructor only asks
## for the equipment. Instructor lines keep their queue but take the dispatcher's voice,
## wording (where recorded) and the phone sound; the equipment request keeps his voice.

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var audio := NaretAudioManager.new()
	tree.root.add_child(audio)
	var breathing := NaretTrainingCoach_text("breathing")
	check(audio.dispatcher_text(breathing, "en").begins_with("Check the breathing"), "the dispatcher has his own words for the breathing step")
	check(audio.dispatcher_text("Something unrecorded.", "en") == "Something unrecorded.", "a line without a dispatcher version keeps its words")
	for lang in ["en", "de", "pl"]:
		for key in ["dispatcher.on_line", "dispatcher.ask", "dispatcher.what", "dispatcher.where", "dispatcher.again", "dispatcher.ack"]:
			check(audio._coach_clips.has(lang + ":dispatcher:" + NaretLanguage.text(key, lang)), "%s is recorded in the dispatcher's voice in %s" % [key, lang])
		check(audio._coach_clips.has(lang + ":instructor:" + NaretLanguage.text("coach.look_left_right", lang)), "look left and right is recorded in " + lang)
		for key in ["coach.look_both_sides_first", "coach.scene_safe_ack", "coach.report_safety"]:
			check(audio._coach_clips.has(lang + ":instructor:" + NaretLanguage.text(key, lang)), key + " is recorded in " + lang)
		var request := NaretLanguage.text("coach.send_marek_aed", lang)
		check(request != "coach.send_marek_aed" and request.to_lower().contains("mask"), "Marek is asked for the defibrillator and the mask in " + lang)
		check(audio._coach_clips.has(lang + ":instructor:" + request), "the request is recorded in the instructor's voice in " + lang)
	audio.set_process(false)
	audio.instructor_voice = "dispatcher"
	audio._preparing = true # keep the queue still for the check
	audio.speak(breathing, "en", "", "instructor")
	audio.speak("Marek, please bring the defibrillator and the breathing mask.", "en", "", "instructor_request")
	var queued: Array = audio._pending
	check(queued.size() == 2, "both lines are queued")
	var by_speaker := {}
	for item in queued: by_speaker[item.speaker] = item
	check(by_speaker.has("instructor") and by_speaker.instructor.voice == "dispatcher" and str(by_speaker.instructor.text).begins_with("Check the breathing"), "an instruction is the dispatcher's, in his words")
	check(by_speaker.has("instructor_request") and by_speaker.instructor_request.voice == "instructor", "the equipment request is the instructor's own voice")
	audio.speak("Now two breaths.", "en", "", "instructor")
	check(audio._pending.any(func(i): return i.speaker == "instructor_request"), "a newer instruction does not drop the waiting equipment request")
	audio.instructor_voice = ""
	audio.speak(breathing, "en", "", "instructor")
	check(audio._pending.any(func(i): return i.speaker == "instructor" and i.voice == "instructor" and i.text == breathing), "without the call, the instructor speaks")
	audio.queue_free()
	return failures

func NaretTrainingCoach_text(step: String) -> String:
	var steps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/coach_steps.json"))
	var entry: Variant = steps.en.get(step)
	return str(entry.get("instruction", entry)) if entry is Dictionary else str(entry)
