extends "res://tests/suite.gd"
## 4 Dec 2026, "make a strict flow": the breathing check comes before nothing and after the
## call. While the phone rings and while the dispatcher asks what happened and where, no
## step counts, from any source; afterwards it does.

func run() -> Array[String]:
	failures.clear()
	var main: Node = load("res://scripts/main.gd").new()
	var scenario := NaretScenario.new()
	main.scenario = scenario
	for action in ["start", "begin_check", "check_responsiveness"]: scenario.submit_action(action)
	check(not scenario.submit_action("check_breathing"), "no breathing check before the call")
	scenario.submit_action("call_emergency")
	main._call_state = 1
	main._on_action("check_breathing", {"source": "hand_menu"})
	check(scenario.state == NaretScenario.State.CALL_HELP, "no breathing check while the phone rings")
	main._on_transcript("He is not breathing normally.")
	check(scenario.state == NaretScenario.State.CALL_HELP, "a spoken report while it rings is not a report")
	main._call_state = 2
	main._call_dialog = 1
	main._on_action("check_breathing", {"source": "hand_menu"})
	check(scenario.state == NaretScenario.State.CALL_HELP, "no breathing check while the dispatcher asks")
	main._call_dialog = 2
	check(not main._call_in_progress(), "after the answer the call no longer holds the steps")
	for action in ["check_breathing", "compression", "ventilation"]:
		check(action in main.CALL_LOCKED_ACTIONS, action + " waits for the call")
	check(not ("start" in main.CALL_LOCKED_ACTIONS) and not ("reset" in main.CALL_LOCKED_ACTIONS), "start and reset always work")
	for lang in ["en", "de", "pl"]:
		check(NaretLanguage.text("coach.answer_dispatcher_first", lang) != "coach.answer_dispatcher_first", "hint text in " + lang)
	scenario.free()
	main.free()
	return failures
