extends "res://tests/suite.gd"
## 4 Dec 2026: Marek's return follows the compression count and the trainee's own pace, so
## the AED and the mask are down at about compression 25; the dispatcher's AED line follows
## "30 compressions completed"; a short tracking gap does not lose a stroke.
const DT := 1.0 / 72.0
const Helper = preload("res://scripts/scenario/aed_helper_director.gd")

func sample(height: float) -> Dictionary:
	return {"height": height, "in_zone": is_finite(height), "usable": true, "source": "wrist_oriented"}

func run() -> Array[String]:
	failures.clear()
	# Pace from the last strokes.
	var director: Node = Helper.new()
	check(is_equal_approx(director.stroke_interval(), Helper.DEFAULT_STROKE_S), "0.6 s a stroke until there are three")
	director._stroke_times.assign([0.0, 0.6, 1.2, 1.8, 2.4, 3.0])
	check(is_equal_approx(director.stroke_interval(), 0.6), "pace measured: 0.6 s")
	director._stroke_times.assign([0.0, 0.1, 0.2])
	check(is_equal_approx(director.stroke_interval(), Helper.STROKE_S_MIN), "an impossible pace is capped")
	director.free()
	check(Helper.SET_DOWN_AT >= 24 and Helper.SET_DOWN_AT <= 26, "down at about compression 25")
	# 3 s of walk and bend at 0.6 s a stroke: he sets off 5 strokes earlier.
	check(Helper.SET_DOWN_AT - ceili(3.0 / 0.6) == Helper.SET_DOWN_AT - 5, "3 s return = 5 strokes earlier")
	var src := FileAccess.get_file_as_string("res://scripts/scenario/aed_helper_director.gd")
	check(src.contains("return_after_compressions := -1") and src.contains("return_start_compression()"), "the count, not a timer, brings him back")
	# Marek names both; recorded in all languages.
	var lines: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/bystander_lines.json"))
	for lang in ["en", "de", "pl"]:
		var line := str(lines.marek_take_aed[lang]).to_lower()
		check(line.contains("defibr") and (line.contains("bag") or line.contains("beutel") or line.contains("worek")), "Marek names both in " + lang)
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(main_src.contains("if _aed_line_waiting: _say_aed_line()"), "the AED line follows \"30 compressions completed\"")
	check(main_src.find('coach.thirty_done", _language), _language, "", "instructor_request")\n\t\tif _aed_line_waiting') > 0, "in that order")
	# The only tracked palm drops out for 0.3 s at the bottom of a stroke: still counted.
	var counter := NaretTwoHandPressCounter.new()
	var counts := [0, 0]
	counter.pressed.connect(func(_d: float): counts[0] += 1)
	counter.lifted.connect(func(): counts[1] += 1)
	for i in 60: counter.update(DT, sample(0.05), sample(NAN))
	for i in 20: counter.update(DT, sample(0.05 - 0.045 * sin(PI * i / 40.0)), sample(NAN))
	for i in 22: counter.update(DT, sample(NAN), sample(NAN))
	for i in 10: counter.update(DT, sample(0.05), sample(NAN))
	check(counts[0] == 1 and counts[1] == 0, "a 0.3 s gap keeps the hands placed and counts the stroke (pressed=%d lifted=%d)" % counts)
	for i in 100: counter.update(DT, sample(NAN), sample(NAN))
	check(counts[1] == 1, "hands really gone: lifted after the grace")
	return failures
