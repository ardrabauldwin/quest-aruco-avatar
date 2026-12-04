class_name NaretDebriefSpeech
extends RefCounted
## 4 Dec 2026 ("yes, add" a spoken debrief): what the instructor says after the handover.
## Only what the session measured: the counts, the rate of each stroke, the depth the
## hand tracking estimated (said as an estimate), and the longest pause between strokes
## during CPR. The AED phase is not a CPR pause here: the device's analysis needs it.
## One tip, the most important one first: pauses, rate, then depth.

const RATE_MIN := 100.0
const RATE_MAX := 120.0
const DEPTH_MIN_M := 0.05
const PAUSE_MAX_S := 10.0
const MIN_SAMPLES := 10

var compressions := 0
var breaths := 0
var shocks := 0
var rates: Array[float] = []
var depths: Array[float] = []
var longest_pause_s := 0.0
var _prev_ms := -1

func reset() -> void:
	compressions = 0; breaths = 0; shocks = 0
	rates.clear(); depths.clear()
	longest_pause_s = 0.0
	_prev_ms = -1

## A pause that is not a CPR pause (AED, end of the scenario): the next stroke starts afresh.
func break_pause() -> void:
	_prev_ms = -1

func record(event: Dictionary, now_ms: int = -1) -> void:
	if now_ms < 0: now_ms = Time.get_ticks_msec()
	if not event.get("accepted", false): return
	var details: Dictionary = event.get("details", {})
	match str(event.get("action", "")):
		"start": reset()
		"ventilation": breaths += 1
		"shock": shocks += 1
		"compression":
			if str(details.get("source", "")) == "bystander": return
			compressions += 1
			var rate := float(details.get("rate_bpm", 0.0))
			if rate >= 40.0 and rate <= 220.0: rates.append(rate)
			var depth := float(details.get("depth_estimate_m", NAN))
			if is_nan(depth) and details.has("depth_cm"): depth = float(details.depth_cm) / 100.0
			if is_finite(depth) and depth > 0.0: depths.append(depth)
			if _prev_ms >= 0: longest_pause_s = maxf(longest_pause_s, (now_ms - _prev_ms) / 1000.0)
			_prev_ms = now_ms

func median_rate() -> float:
	if rates.is_empty(): return 0.0
	var sorted := rates.duplicate(); sorted.sort()
	return sorted[sorted.size() / 2]

func share(values: Array[float], test: Callable) -> int:
	if values.is_empty(): return 0
	return roundi(100.0 * values.filter(test).size() / values.size())

func text(lang: String) -> String:
	var parts: Array[String] = []
	parts.append(NaretLanguage.text("debrief.counts", lang) % [compressions, breaths])
	if shocks > 0: parts.append(NaretLanguage.text("debrief.shocks" if shocks == 1 else "debrief.shocks_n", lang) % shocks)
	var rate_ok := 100
	if rates.size() >= MIN_SAMPLES:
		rate_ok = share(rates, func(r): return r >= RATE_MIN and r <= RATE_MAX)
		parts.append(NaretLanguage.text("debrief.rate", lang) % [roundi(median_rate()), rate_ok])
	var depth_ok := 100
	if depths.size() >= MIN_SAMPLES:
		depth_ok = share(depths, func(d): return d >= DEPTH_MIN_M)
		parts.append(NaretLanguage.text("debrief.depth", lang) % depth_ok)
	if longest_pause_s >= 1.0:
		parts.append(NaretLanguage.text("debrief.pause", lang) % roundi(longest_pause_s))
	parts.append(NaretLanguage.text(tip_key(rate_ok, depth_ok), lang))
	return " ".join(parts)

func tip_key(rate_ok: int, depth_ok: int) -> String:
	if longest_pause_s > PAUSE_MAX_S: return "debrief.tip_pause"
	if rates.size() >= MIN_SAMPLES and rate_ok < 70:
		return "debrief.tip_slow" if median_rate() < RATE_MIN else "debrief.tip_fast"
	if depths.size() >= MIN_SAMPLES and depth_ok < 70: return "debrief.tip_depth"
	return "debrief.tip_good"
