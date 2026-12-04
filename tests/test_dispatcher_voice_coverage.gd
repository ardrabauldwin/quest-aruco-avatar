extends "res://tests/suite.gd"
## 4 Dec 2026 ("it should be the dispatcher, not the instructor, who gives the CPR
## instructions"): every guidance line that can be spoken after the call connects has a
## recording in the dispatcher's own voice, so none falls back to the instructor's clip.
## The instructor keeps the equipment request, "30 compressions completed" and the pad
## hints and the refusals of what he did not see (airway, breaths, shoulders): he is in the
## room and sees the hands; the dispatcher on the phone cannot.
const NaretTrainingCoach = preload("res://scripts/ai/training_coach.gd")

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var audio := NaretAudioManager.new()
	tree.root.add_child(audio)
	var steps := ["breathing", "compressions", "breath_one", "breath_two", "compression_only", "handover",
		"breaths", "resume_compressions", "aed_arrived", "aed_resume", "aed_resume_only"]
	var ui := ["coach.check_time", "coach.hands_on_box", "coach.bvm_hold_mask", "coach.bvm_place_mask", "coach.bvm_squeeze",
		"coach.open_airway_hint"]
	for lang in ["en", "de", "pl"]:
		var lines: Array[String] = []
		for key in steps: lines.append(NaretTrainingCoach.instruction(key, lang))
		for key in ui: lines.append(NaretLanguage.text(key, lang))
		for line in lines:
			var said: String = audio.dispatcher_text(line, lang)
			check(audio._coach_clips.has(lang + ":dispatcher:" + said), "dispatcher voice (%s): %s" % [lang, line.left(50)])
		var own: Array[String] = [NaretTrainingCoach.instruction("aed_pads_how", lang)]
		for key in ["coach.thirty_done", "coach.send_marek_aed", "aed.pad_padleft", "aed.pad_padright", "aed.pad_missed",
				"error.breathing_not_seen", "error.breaths_not_seen", "error.shoulders_not_seen"]:
			own.append(NaretLanguage.text(key, lang))
		for line in own:
			check(audio._coach_clips.has(lang + ":instructor:" + line), "the instructor's own line (%s): %s" % [lang, line.left(50)])
	check(audio.dispatcher_text(NaretTrainingCoach.instruction("aed_resume", "en"), "en") == "Resume chest compressions.", "after the shock: 'Resume chest compressions.'")
	check(NaretLanguage.text("error.breathing_not_seen", "en") == "You haven't opened the airway yet. Please tilt the head back, lift the chin, then check breathing and report what you find.", "the airway refusal, word for word")
	var main_source := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(main_source.contains('audio_manager.speak(NaretLanguage.text(scenario.last_error, _language), _language, "", "instructor_request")'), "the airway and shoulder refusals are the instructor's own voice")
	check(main_source.contains("RESPONSE_HOLD_S := 3.0"), "a responsiveness report waits briefly for the hands at the shoulders")
	audio.queue_free()
	return failures
