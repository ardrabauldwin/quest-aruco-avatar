extends "res://tests/suite.gd"
## 3 Dec 2026: NaReT CPR Witness Fused is the 17 Nov app without CCBM, counting with
## Dennis's NaretCprDetector. Its preset carries the feature tag "detector_counter";
## without the tag (editor, tests) the palm counter counts.

func run() -> Array[String]:
	failures.clear()
	var interaction := NaretXRInteraction.new()
	check(not OS.has_feature("detector_counter") and interaction.counter_mode == "zone", "without the tag the palm counter counts")
	check(interaction.detector is NaretCprDetector, "the detector runs alongside for the sensor log")
	var presets := ConfigFile.new()
	presets.load("res://export_presets.cfg")
	check("detector_counter" in str(presets.get_value("preset.0", "custom_features", "")), "the app counts with the detector")
	check(presets.get_value("preset.0.options", "package/unique_name", "") == "de.uni_greifswald.naret.cprwitness.fused", "the app installs beside the 17 Nov CPR Witness")
	interaction.free()
	return failures
