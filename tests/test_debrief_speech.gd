extends "res://tests/suite.gd"
## 4 Dec 2026: the spoken debrief says only what was measured, in EN/DE/PL, with one tip.

func stroke(d: NaretDebriefSpeech, ms: int, rate: float, depth: float) -> void:
	d.record({"action": "compression", "accepted": true, "details": {"source": "hand_tracking", "rate_bpm": rate, "depth_estimate_m": depth}}, ms)

func run() -> Array[String]:
	failures.clear()
	var d := NaretDebriefSpeech.new()
	var ms := 0
	for i in 60:
		ms += 550
		stroke(d, ms, 110.0, 0.055)
	d.record({"action": "compression", "accepted": true, "details": {"source": "bystander"}}, ms)
	for i in 4: d.record({"action": "ventilation", "accepted": true}, ms)
	d.record({"action": "shock", "accepted": true}, ms)
	d.record({"action": "compression", "accepted": false, "details": {"source": "hand_tracking"}}, ms)
	check(d.compressions == 60 and d.breaths == 4 and d.shocks == 1, "only the trainee's accepted strokes count")
	var en := d.text("en")
	check(en.begins_with("You gave 60 chest compressions and 4 breaths."), "counts: " + en.left(60))
	check(en.contains("The AED delivered 1 shock.") and en.contains("110 per minute; 100 percent"), "shock and rate")
	check(en.contains("about 100 percent") and en.ends_with("Well done. Keep it up."), "depth said as an estimate; good: praise")
	# A 14 s pause between strokes during CPR: the pause tip comes first.
	ms += 14000
	stroke(d, ms, 50.0, 0.03)
	check(d.longest_pause_s >= 13.9 and d.tip_key(100, 100) == "debrief.tip_pause", "a long pause is named")
	# The AED phase is not a CPR pause.
	var a := NaretDebriefSpeech.new()
	stroke(a, 1000, 110.0, 0.05)
	a.break_pause()
	stroke(a, 40000, 110.0, 0.05)
	check(a.longest_pause_s == 0.0, "the gap around the AED is not counted as a pause")
	# Slow strokes: the rate tip.
	var slow := NaretDebriefSpeech.new()
	ms = 0
	for i in 20:
		ms += 800
		stroke(slow, ms, 75.0, 0.06)
	check(slow.text("en").ends_with("Next time, push a little faster: 100 to 120 per minute."), "slow: push faster")
	for lang in ["de", "pl"]:
		var said := slow.text(lang)
		check(not said.contains("debrief.") and not said.contains("%"), "every sentence exists in " + lang + ": " + said.left(80))
	# Few samples: no rate or depth sentence.
	var few := NaretDebriefSpeech.new()
	stroke(few, 0, 110.0, 0.05)
	check(not few.text("en").contains("per minute;"), "no rate from one stroke")
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	check(src.contains("debrief_speech.record(event)") and src.contains('audio_manager.speak(summary, _language, "", "instructor_request")'), "the instructor says it after the handover")
	return failures
