extends "res://tests/suite.gd"
## 4 Dec 2026: "only play metronome during CPR ... I hope it is 110". The beat is off
## until the compression step, off again in every other step, and paced at 110/min.

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var stage := Node3D.new()
	tree.root.add_child(stage)
	var origin := XROrigin3D.new()
	stage.add_child(origin)
	var mannequin: NaretMannequin = load("res://scenes/mannequin.tscn").instantiate()
	stage.add_child(mannequin)
	var interaction := NaretXRInteraction.new()
	stage.add_child(interaction)
	interaction.configure(mannequin, origin)
	var zone: Node = interaction._zone
	check(zone != null, "the hand zone with its metronome exists")
	if zone == null:
		stage.free()
		return failures
	var motion: RefCounted = zone.get("motion_session")
	check(not motion.get("metronome_enabled"), "no beat before CPR")
	check(is_equal_approx(float(motion.get("target_bpm")), 110.0), "the beat is 110/min")
	interaction.set_metronome_step(true)
	check(motion.get("metronome_enabled"), "the beat plays during compressions")
	interaction.set_audio_busy(true)
	check(not motion.get("metronome_enabled"), "silent while the instructor speaks")
	interaction.set_audio_busy(false)
	check(motion.get("metronome_enabled"), "and back after")
	interaction.set_metronome_step(false)
	check(not motion.get("metronome_enabled"), "silent again in breaths, AED and every other step")
	interaction.set_audio_busy(true)
	interaction.set_audio_busy(false)
	check(not motion.get("metronome_enabled"), "the end of a voice line does not switch it back on outside CPR")
	stage.free()
	return failures
