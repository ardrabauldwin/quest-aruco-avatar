extends Node
## Spoken step reports, decided by the scenario rules alone (30 Nov 2026: CCBM removed).
## A report that names a step the scenario allows now is handed to main as an action;
## any other report is answered with "not available yet". Speech never counts a physical
## stroke: compressions come from hand tracking only.
signal decision(action: String, details: Dictionary)
signal status_changed(status: String)
const Speech = preload("res://scripts/scenario/spoken_observation.gd")
## Steps a spoken report may complete. Compressions, AED actions and patient contact
## come from tracking or touch, never from speech.
const SPOKEN := ["begin_check", "check_responsiveness", "call_emergency", "check_breathing", "ventilation", "compression_only", "handover", "request_aed", "clear_patient"]
## Every step name the scenario knows; anything else is not a step report at all.
const ACTIONS := ["begin_check", "check_responsiveness", "call_emergency", "check_breathing", "compression", "compression_only", "ventilation", "handover", "request_aed", "attach_aed", "clear_patient", "analyze_rhythm", "shock_advised", "no_shock_advised", "shock", "resume_cpr", "reassess", "patient_contact", "recovery"]
var _scenario: NaretScenario

func configure(scenario: NaretScenario) -> void:
	_scenario = scenario

func observe_speech(text: String) -> bool:
	var action := Speech.action_for(text)
	if action.is_empty(): return false
	return observe_action(action)

func observe_action(action: String) -> bool:
	if action not in ACTIONS and action != "start": return false
	if action == "start":
		if _scenario.state == NaretScenario.State.IDLE:
			decision.emit("start", {"source": "speech", "measurement_verified": false})
		return true
	if action not in SPOKEN:
		# Saying "I am compressing" must never create a counted physical stroke.
		status_changed.emit("report_compression_requires_tracking")
		return true
	if _scenario.state == NaretScenario.State.IDLE and action == "begin_check":
		# A safety report while idle starts the exercise (2026-10-29) but is not accepted
		# as the first step (2026-11-03): the trainee must first hear the instructor's
		# "check whether the scene is safe" and then report it, as in the real sequence.
		decision.emit("start", {"source": "speech", "measurement_verified": false})
		return true
	if action not in _scenario.get_available_actions():
		status_changed.emit("report_out_of_order")
		return true
	_request(action)
	return true

## A completed pair ("two breaths given"): only the breaths still missing in this cycle
## are credited, each as its own scenario decision. A repeated pair report after the
## cycle moved on is refused.
func observe_breath_pair() -> bool:
	if "ventilation" not in _scenario.get_available_actions():
		status_changed.emit("report_out_of_order")
		return false
	if _scenario.cycle_ventilations == 1:
		_request("ventilation")
		return true
	_request("ventilation")
	if _scenario.cycle_ventilations == 1 and "ventilation" in _scenario.get_available_actions():
		_request("ventilation")
	return true

func _request(action: String) -> void:
	print("NARET_T event=report_decided ms=%d action=%s" % [Time.get_ticks_msec(), action])
	decision.emit(action, {"source": "speech", "measurement_verified": false,
		"evidence_kind": "spoken_report"})
	status_changed.emit("report_accepted")
