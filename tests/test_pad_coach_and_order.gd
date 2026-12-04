extends "res://tests/suite.gd"
## 4 Dec 2026: pads that are on are not asked for again; a missing pad is named on its own;
## the device's stale "attach the pads" is dropped; Marek is sent only during CPR.

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var patient: NaretMannequin = load("res://scenes/mannequin.tscn").instantiate()
	var model: Node3D = load("res://assets/models/aed.glb").instantiate()
	var device := NaretAED.new()
	for node in [patient, model, device]: tree.root.add_child(node)
	device.configure(model, patient)
	model.visible = true
	device._power_on()
	check(device.missing_pads().size() == 2, "switched on: both pads missing")
	check(device._voice_still_due("aed_pads"), "'attach the pads' is due while pads are missing")
	device._placed["PadRight"] = device._pads["PadRight"]
	check(device.missing_pads().size() == 1 and device.missing_pads()[0] == "PadLeft", "one on: only the left one is missing")
	device._placed["PadLeft"] = device._pads["PadLeft"]
	check(device.missing_pads().is_empty() and device.pads_ready(), "both on")
	check(not device._voice_still_due("aed_pads"), "a queued 'attach the pads' is dropped once both are on")
	for lang in ["en", "de", "pl"]:
		for key in ["aed.pad_padleft", "aed.pad_padright", "aed.pad_missed", "coach.report_safety", "coach.look_both_sides_first", "coach.scene_safe_ack"]:
			check(NaretLanguage.text(key, lang) != key, "%s in %s" % [key, lang])
	for node in [device, model, patient]: node.free()
	# Marek is not sent before the compressions.
	var main: Node = load("res://scripts/main.gd").new()
	var scenario := NaretScenario.new()
	main.scenario = scenario
	for action in ["start", "begin_check", "check_responsiveness"]: scenario.submit_action(action)
	main._on_action("request_aed", {"source": "hand_menu"})
	check(not scenario.aed_requested, "a hand-menu touch before CPR does not send Marek")
	scenario.free()
	main.free()
	return failures
