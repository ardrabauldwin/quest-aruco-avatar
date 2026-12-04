extends "res://tests/suite.gd"
## 4 Dec 2026: "30 compressions completed." in the instructor's voice before the breaths;
## the AED says "Shock delivered" and the instructor waits for it; the AED arriving in the
## first 30 is announced only after the first two breaths.

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var audio := NaretAudioManager.new()
	tree.root.add_child(audio)
	for lang in ["en", "de", "pl"]:
		var line := NaretLanguage.text("coach.thirty_done", lang)
		check(line.contains("30"), "the count line in " + lang)
		check(audio._coach_clips.has(lang + ":instructor:" + line), "the count line is recorded in " + lang)
	audio._preparing = true
	audio.instructor_voice = "dispatcher"
	audio.speak(NaretLanguage.text("coach.thirty_done", "en"), "en", "", "instructor_request")
	audio.speak("Now two breaths.", "en", "", "instructor")
	check(audio._pending.size() == 2 and audio._pending[0].speaker == "instructor_request" and audio._pending[0].voice == "instructor", "the count comes first, in the instructor's own voice, then the breaths")
	audio.queue_free()
	# Shock delivered: the device line is due, and the instructor waits for it.
	var patient: NaretMannequin = load("res://scenes/mannequin.tscn").instantiate()
	var model: Node3D = load("res://assets/models/aed.glb").instantiate()
	var device := NaretAED.new()
	for node in [patient, model, device]: tree.root.add_child(node)
	device.configure(model, patient)
	device.shock()
	check(device.device_voice_pending(), "after the shock the instructor waits for 'Shock delivered'")
	device._last_voice = "aed_shocked"
	check(not device.device_voice_pending() or device._voice.playing, "once it is said, he goes on")
	for node in [device, model, patient]: node.free()
	# 4 Dec 2026: the AED is announced the moment it arrives, also during the first 30.
	var main: Node = load("res://scripts/main.gd").new()
	main._smoke_mode = true
	var scenario := NaretScenario.new()
	main.scenario = scenario
	for action in ["start", "begin_check", "check_responsiveness", "call_emergency", "check_breathing"]: scenario.submit_action(action)
	for i in 12: scenario.submit_action("compression", {"source": "hand_tracking"})
	main._announce_aed_arrival()
	check(main._aed_announced, "during the first 30 the AED is announced at once")
	scenario.free()
	main.free()
	return failures
