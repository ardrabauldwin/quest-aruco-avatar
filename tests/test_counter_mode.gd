extends "res://tests/suite.gd"
## Since 3 Dec 2026 both builds carry the feature tag "detector_counter", so the app counts
## with Dennis's NaretCprDetector. Without the tag (editor, tests) the palm counter counts.

func run() -> Array[String]:
	failures.clear()
	var interaction := NaretXRInteraction.new()
	check(not OS.has_feature("detector_counter") and interaction.counter_mode == "zone", "without the tag the palm counter counts")
	check(interaction.detector is NaretCprDetector, "the detector runs alongside for the sensor log")
	var presets := ConfigFile.new()
	presets.load("res://export_presets.cfg")
	check("detector_counter" in str(presets.get_value("preset.0", "custom_features", "")) and "detector_counter" in str(presets.get_value("preset.1", "custom_features", "")), "the app and the detector test build both count with the detector")
	check(presets.get_value("preset.1.options", "package/unique_name", "") != presets.get_value("preset.0.options", "package/unique_name", ""), "the detector build installs beside the app")
	interaction.free()
	return failures
