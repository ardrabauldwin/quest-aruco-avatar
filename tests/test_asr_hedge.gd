extends "res://tests/suite.gd"
## 4 Dec 2026: a speech upload that hangs no longer keeps the trainee waiting 40-80 s.
## After ASR_HEDGE_AFTER_S without an answer the same sentence goes out again on a fresh
## connection; the first answer counts. A server's refusal (401) is not repeated.

class FakeClient extends NaretUniAPIClient:
	var delays := {}   # service -> seconds until it answers
	var answers := {}  # service -> result
	var calls := []
	func request_bytes(service: String, _endpoint: String, _body: PackedByteArray, _type: String, _method: HTTPClient.Method = HTTPClient.METHOD_POST) -> Dictionary:
		if service != "models": calls.append(service)
		_busy[service] = true
		await get_tree().create_timer(float(delays.get(service, 0.0))).timeout
		_busy[service] = false
		return answers.get(service, {"ok": false, "http_status": 0, "transport": HTTPRequest.RESULT_TIMEOUT, "error": "timeout"})

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	# The first upload hangs, the second answers: done after about 5.5 s, not 40.
	var client := FakeClient.new()
	tree.root.add_child(client)
	client.delays = {"asr": 30.0, "asr_hedge": 0.5}
	client.answers = {"asr_hedge": {"ok": true, "json": {"text": "He is not responding."}}}
	var start := Time.get_ticks_msec()
	var result: Dictionary = await client._transcribe_cloud(PackedByteArray(), "audio/wav")
	var seconds := (Time.get_ticks_msec() - start) / 1000.0
	check(result.get("ok", false), "the second upload's answer is used")
	check(seconds < 8.0, "answered after %.1f s, not after the first upload's timeout" % seconds)
	check(Array(client.calls) == ["asr", "asr_hedge"], "one extra upload, on its own connection")
	client.queue_free()
	# A fast answer: no second upload.
	client = FakeClient.new()
	tree.root.add_child(client)
	client.delays = {"asr": 0.3}
	client.answers = {"asr": {"ok": true, "json": {"text": "The scene is safe."}}}
	result = await client._transcribe_cloud(PackedByteArray(), "audio/wav")
	check(result.get("ok", false) and Array(client.calls) == ["asr"], "a normal answer is used as it is")
	client.queue_free()
	# A refusal by the server is not repeated.
	client = FakeClient.new()
	tree.root.add_child(client)
	client.answers = {"asr": {"ok": false, "http_status": 401, "transport": HTTPRequest.RESULT_SUCCESS, "error": "request_failed"}}
	result = await client._transcribe_cloud(PackedByteArray(), "audio/wav")
	check(not result.get("ok", true) and Array(client.calls) == ["asr"], "401 is not sent again")
	client.queue_free()
	return failures
