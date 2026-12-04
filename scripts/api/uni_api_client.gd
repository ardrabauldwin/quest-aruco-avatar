class_name NaretUniAPIClient
extends Node
## Async Uni-ApphubAI transport. Tokens come only from environment/user storage.

signal status_changed(message: String)
signal request_finished(service: String, success: bool, latency_ms: int)

const DEFAULT_URL := "https://apphubai.wolke.uni-greifswald.de/v1"
## Gemma: 24/24 and about 0.5 s on the interpreter prompt; Qwen 23/24, about 2 s, and 2 in 10
## clear reports refused at random (2026-11-04). Its JSON comes in a code block: see unfence().
const DEFAULT_LLM := "unsloth/gemma-4-31B-it-qat-GGUF:UD-Q4_K_XL"
var base_url := DEFAULT_URL
var api_key := ""
var asr_model := "large-v3"
var tts_model := "omnivoice"
var llm_model := DEFAULT_LLM
var tts_voice := "" # ApphubAI omnivoice rejects the OpenAI example voice 'alloy'.
var timeout_s := 2.0
## Understanding a spoken report gets longer than the voice deadline: on the headset
## (2026-11-03) the cloud answered in 0.4-1.9 s, and 2 of 12 reports were dropped as "not
## understood" at exactly 2 s. Waiting no longer freezes the app (no socket threads), so the
## cloud gets a generous 15 s; only a server that is down ends in "please repeat".
var llm_timeout_s := 15.0
## How long one upload of a spoken sentence may wait for its text. Until 14 Nov 2026
## there was no limit at all (the old 2 s limit had cut slow answers off). Headset log
## of that day: a request whose connection had died was waited for during 1,920 s, and
## the exercise stood at "transcribing" the whole time; the service answered a PC in
## 2.5 to 6.5 s in the same hour, but 14 s through a phone hotspot. After 40 s the
## sentence is sent once more on a new connection (_transcribe_cloud), and if that
## fails too the trainee is told to say it again.
const CLOUD_ASR_DEADLINE_S := 40.0
var asr_timeout_s := CLOUD_ASR_DEADLINE_S
var vad_silence_ms := 1200
var offline := false
# Optional PC recogniser reached through adb reverse. Never send cloud credentials.
var local_asr_url := ""
var local_ai_url := "" # USB-local dialogue/TTS; separate from university credentials.
var models_verified := false
var available_models: Array[String] = []
var _requests: Dictionary = {}
var _busy: Dictionary = {}
var _local_asr_request: HTTPRequest
var _speech_request_generation := 0
const LOCAL_ASR_TIMEOUT_S := 8.0 # GPU service is warmed before accepting recordings.
var _local_tts_requests: Array[HTTPRequest] = []


func _ready() -> void:
	configure()
	for service in ["models", "asr", "asr_hedge", "tts", "llm"]:
		_requests[service] = _new_request(service)
		_busy[service] = false
	probe_models.call_deferred()


func configure() -> void:
	var settings: Dictionary = {}
	if FileAccess.file_exists("user://config.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://config.json"))
		if parsed is Dictionary:
			var section: Variant = parsed.get("api", parsed)
			if section is Dictionary:
				settings = section
	base_url = str(settings.get("base_url", DEFAULT_URL)).trim_suffix("/")
	local_asr_url = str(settings.get("local_asr_url", ""))
	local_ai_url = str(settings.get("local_ai_url", ""))
	if local_ai_url != "http://127.0.0.1:8768": local_ai_url = ""
	# Only loopback is allowed for this cable-connected development mode.
	if local_asr_url != "http://127.0.0.1:8767/inference":
		local_asr_url = ""
	# The Quest product path must never select laptop/USB services, even if
	# an older development install left those URLs in its private config.
	var routes := recognition_routes(local_asr_url, local_ai_url, OS.has_feature("android"))
	local_asr_url = routes.asr
	local_ai_url = routes.ai
	asr_model = str(settings.get("asr_model", "large-v3"))
	tts_model = str(settings.get("tts_model", "omnivoice"))
	llm_model = str(settings.get("llm_model", DEFAULT_LLM))
	tts_voice = str(settings.get("tts_voice", ""))
	# Dialogue/voice fallback stays short; speech has its own deadline.
	timeout_s = clampf(float(settings.get("timeout_s", 2.0)), 0.1, 2.0)
	llm_timeout_s = clampf(float(settings.get("llm_timeout_s", 15.0)), 1.0, 30.0)
	# Trailing silence that ends an utterance (30 Nov 2026): 1200 ms unless the device
	# config says otherwise, so a shorter wait can be compared on the headset without
	# a new build. Kept above the 500 ms early-recognition point.
	vad_silence_ms = clampi(int(settings.get("vad_silence_ms", 1200)), 600, 2000)
	asr_timeout_s = float(settings.get("asr_timeout_s", CLOUD_ASR_DEADLINE_S))
	# A saved 0 meant "no limit" in older configuration files: that is the hang.
	if not is_finite(asr_timeout_s) or asr_timeout_s <= 0.0: asr_timeout_s = CLOUD_ASR_DEADLINE_S
	api_key = OS.get_environment("UNI_API_KEY")
	if api_key.is_empty():
		api_key = OS.get_environment("API_SECRET")
	if api_key.is_empty():
		api_key = str(settings.get("api_key", ""))
	offline = bool(settings.get("offline", false)) or OS.get_environment("NARET_OFFLINE") == "1"
	if not base_url.begins_with("https://"):
		offline = true
	for service: String in _requests:
		(_requests[service] as HTTPRequest).timeout = service_timeout(service)


static func recognition_routes(asr: String, ai: String, on_quest: bool) -> Dictionary:
	return {"asr": "" if on_quest else asr, "ai": "" if on_quest else ai}

func service_timeout(service: String) -> float:
	if service in ["asr", "asr_hedge"]:
		return asr_timeout_s
	return llm_timeout_s if service == "llm" else timeout_s


func _new_request(service: String) -> HTTPRequest:
	var request := HTTPRequest.new()
	request.name = "HTTP_" + service
	# No socket worker for any service: a threaded HTTPRequest reads in blocking mode, and
	# its timeout or cancel joins that worker, freezing the render loop until the socket
	# gives up. Headset 2026-11-03: a 2 s LLM timeout froze the app for 53 s after every
	# slow reply ("NARET_MAIN_STALLED ... step=safety", then "NARET_INTERPRET ok=false").
	request.use_threads = false
	request.timeout = service_timeout(service)
	request.body_size_limit = 8 * 1024 * 1024
	request.max_redirects = 0 # Never forward authorization to a redirected host.
	add_child(request)
	return request

func _renew_request(service: String) -> void:
	## A fresh connection for this service. Headset 14 Nov 2026: after the headset had
	## been taken off for four minutes, every voice request failed with "HTTP Invalid
	## chunk hex len" for the rest of the session (the same requests had worked nine
	## times before the pause, and the service answered a PC in 0.4 s at that hour). The
	## request object kept a connection whose streamed reply had been cut by the pause.
	## A request that fails in transport now gets a new object, so the next one starts clean.
	if not _requests.has(service): return
	var old: HTTPRequest = _requests[service]
	_requests[service] = _new_request(service)
	if is_instance_valid(old):
		old.cancel_request()
		old.queue_free()
	print("NARET_HTTP renewed service=", service)

func is_available(model: String = "") -> bool:
	if not local_ai_url.is_empty() and model in [llm_model, tts_model]: return true
	return not offline and not api_key.is_empty() and (model.is_empty() or not models_verified or model in available_models)


func probe_models() -> void:
	if not is_available():
		status_changed.emit("local_asr_ready" if not local_asr_url.is_empty() else "offline")
		return
	var result: Dictionary = await request_json("models", "/models", {}, HTTPClient.METHOD_GET)
	if not result.get("ok", false):
		status_changed.emit("models_unverified")
		return
	var data: Variant = result.get("json", {}).get("data", [])
	if not data is Array:
		return
	available_models.clear()
	for item: Variant in data:
		if item is Dictionary and item.get("id") is String:
			available_models.append(item["id"])
	models_verified = true
	status_changed.emit("online" if llm_model in available_models else "llm_model_unavailable")


func request_json(service: String, endpoint: String, payload: Dictionary, method: HTTPClient.Method = HTTPClient.METHOD_POST) -> Dictionary:
	var body := PackedByteArray() if method == HTTPClient.METHOD_GET else JSON.stringify(payload).to_utf8_buffer()
	return await request_bytes(service, endpoint, body, "application/json", method)


func request_bytes(service: String, endpoint: String, body: PackedByteArray, content_type: String, method: HTTPClient.Method = HTTPClient.METHOD_POST) -> Dictionary:
	if not is_available():
		return {"ok": false, "error": "offline", "latency_ms": 0}
	if not _requests.has(service) or _busy.get(service, false):
		return {"ok": false, "error": "busy", "latency_ms": 0}
	_busy[service] = true
	var request: HTTPRequest = _requests[service]
	var start := Time.get_ticks_msec()
	var headers := PackedStringArray(["Authorization: Bearer " + api_key, "Content-Type: " + content_type])
	var error := request.request_raw(base_url + endpoint, headers, method, body)
	if error != OK:
		_busy[service] = false
		request_finished.emit(service, false, Time.get_ticks_msec() - start)
		return {"ok": false, "error": "connection_failed", "latency_ms": Time.get_ticks_msec() - start}
	var response: Array = await request.request_completed
	_busy[service] = false
	var elapsed := Time.get_ticks_msec() - start
	var status: int = response[1]
	var data: PackedByteArray = response[3]
	var success := int(response[0]) == HTTPRequest.RESULT_SUCCESS and status >= 200 and status < 300
	var result := {"ok": success, "status": status, "http_status": status, "transport": int(response[0]), "body": data, "headers": response[2], "latency_ms": elapsed}
	if success and (service != "tts" or data.size() > 0 and data[0] == 123):
		var decoded: Variant = JSON.parse_string(data.get_string_from_utf8())
		if decoded is Dictionary:
			result["json"] = decoded
	if not success:
		result["error"] = "timeout" if int(response[0]) == HTTPRequest.RESULT_TIMEOUT else "request_failed"
		# Not an answer from the server but a broken exchange: do not reuse the connection.
		if int(response[0]) != HTTPRequest.RESULT_SUCCESS and _requests.get(service) == request:
			_renew_request(service)
	request_finished.emit(service, success, elapsed)
	return result


func complete(messages: Array) -> Dictionary:
	if not local_ai_url.is_empty():
		return await _request_local_ai("/chat/completions", {"messages": messages})
	if not is_available(llm_model):
		return {"ok": false, "error": "llm_model_unavailable"}
	return await request_json("llm", "/chat/completions", {
		"model": llm_model, "messages": messages,
		"temperature": 0.3, "max_tokens": 160, "stream": false,
		"chat_template_kwargs": {"enable_thinking": false},
	})


func synthesize(text: String, language: String = "en", speaker: String = "bystander") -> Dictionary:
	if not local_ai_url.is_empty():
		return await _request_local_ai("/audio/speech", {"input": text.left(1000), "language": language, "speaker": speaker})
	if not is_available(tts_model):
		return {"ok": false, "error": "tts_unavailable"}
	var payload := cloud_speech_payload(text, language, speaker, tts_model, tts_voice)
	var result: Dictionary = await request_json("tts", "/audio/speech", payload)
	# 14 Nov 2026: the service's model list names the English voices' model "kokoro:82m"
	# and no longer lists "tts-1", the name requested here. If that name is refused, the
	# same voice is asked for once more under the listed name, instead of the line
	# falling silent ("audio clip missing").
	# A broken exchange (see _renew_request) is tried once more on the new connection,
	# so the line is spoken after all instead of "audio clip missing".
	if not result.get("ok", false) and int(result.get("transport", 0)) != HTTPRequest.RESULT_SUCCESS and result.get("error", "") != "busy":
		print("NARET_TTS retry after transport=", result.get("transport", -1), " error=", result.get("error", ""))
		result = await request_json("tts", "/audio/speech", payload)
	if not result.get("ok", false) and str(payload.get("model", "")) == CLOUD_ENGLISH_MODEL and payload.has("voice"):
		payload["model"] = CLOUD_ENGLISH_MODEL_LISTED
		print("NARET_TTS retry model=", CLOUD_ENGLISH_MODEL_LISTED, " after error=", result.get("error", ""))
		result = await request_json("tts", "/audio/speech", payload)
	return result

## The named cloud voices speak English only; German and Polish through them are unintelligible.
const CLOUD_ENGLISH_MODEL := "tts-1"
const CLOUD_ENGLISH_MODEL_LISTED := "kokoro:82m"
## Marek has his own voice (13 Nov 2026): with the instructor's am_adam his "I will get
## the defibrillator" was heard as the instructor saying it. bm_george checked against
## the service the same day. The AED speaks with a woman's voice (af_bella, checked too),
## so it is told apart from the instructor at once.
const CLOUD_ENGLISH_VOICES := {"instructor": "am_adam", "bystander": "af_sky", "marek": "bm_george", "aed": "af_bella",
	"dispatcher": "af_sarah"}

static func cloud_speech_payload(text: String, language: String, speaker: String, model: String, voice: String) -> Dictionary:
	## English keeps one voice per person, matching the saved clips. A configured voice wins.
	var payload := {"model": model, "input": text.left(1000), "response_format": "wav"}
	if not voice.is_empty():
		payload["voice"] = voice
	elif language == "en":
		payload["model"] = CLOUD_ENGLISH_MODEL
		payload["voice"] = CLOUD_ENGLISH_VOICES.get(speaker, CLOUD_ENGLISH_VOICES.bystander)
	return payload

func _request_local_ai(path: String, payload: Dictionary) -> Dictionary:
	var request := HTTPRequest.new()
	# Loopback has no DNS work. Keep socket I/O nonblocking so cancellation
	# cannot join a worker stuck reading from a dropped USB forwarding socket.
	request.use_threads = false
	request.timeout = 8.0 if path == "/audio/speech" else 45.0
	request.max_redirects = 0
	request.body_size_limit = 8 * 1024 * 1024
	add_child(request)
	if path == "/audio/speech": _local_tts_requests.append(request)
	var error := request.request(local_ai_url + path, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(payload))
	if error != OK:
		request.queue_free()
		_local_tts_requests.erase(request)
		return {"ok": false, "error": "local_ai_unavailable"}
	var response: Array = await request.request_completed
	_local_tts_requests.erase(request)
	request.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != 200:
		return {"ok": false, "error": "local_ai_unavailable"}
	var result := {"ok": true, "body": response[3], "source": "local"}
	if path == "/chat/completions":
		var parsed: Variant = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8())
		if not parsed is Dictionary: return {"ok": false, "error": "invalid_local_reply"}
		result["json"] = parsed
	return result


## Vocabulary only, balanced between opposite findings; never suggest the next
## scenario answer. A prompt is a decoding hint, not evidence of an action.
const ASR_VOCABULARY := {
	"en": "CPR, cardiac arrest, collapsed, scene, safe, unsafe, unconscious, responsive, unresponsive, breathing, normal, not normal, gasping, agonal breathing, airway, head tilt, chin lift, ambulance, call 112, one one two, Anna, Jan, chest compressions, sternum, recoil, rescue breath, rescue breaths, ventilation, one, two, handover, medical history, medication, Marek, AED, defibrillator, pads, electrodes, shock, no shock, clear",
	"de": "Reanimation, Herz-Kreislauf-Stillstand, Umgebung, sicher, unsicher, bewusstlos, ansprechbar, reagiert, keine Reaktion, Atmung, atmet, normal, nicht normal, Schnappatmung, Atemwege, Kopf überstrecken, Kinn anheben, Notruf, 112, eins eins zwei, Anna, Jan, Herzdruckmassage, Brustbein, entlasten, Beatmung, Atemspende, Atemzug, eine, zwei, Übergabe, Vorerkrankungen, Marek, AED, Defibrillator, Elektroden, Schock, kein Schock, zurücktreten",
	"pl": "RKO, resuscytacja, zatrzymanie krążenia, otoczenie, bezpieczne, niebezpieczne, nieprzytomny, reaguje, nie reaguje, oddycha, prawidłowo, nieprawidłowo, oddech agonalny, łapie powietrze, drogi oddechowe, odchylenie głowy, uniesienie bródki, karetka, 112, sto dwanaście, Anna, Jan, uciski klatki piersiowej, mostek, oddech ratowniczy, wdech, jeden, dwa, przekazanie, choroby, Marek, AED, defibrylator, elektrody, wyładowanie, bez wyładowania, odsunąć się"
}

func transcribe(wav: PackedByteArray, language: String) -> Dictionary:
	print("NARET_ASR_REQUEST language=", language, " model=", asr_model, " route=", "cloud" if local_asr_url.is_empty() else "local", " bytes=", wav.size())
	if local_asr_url.is_empty() and not is_available(asr_model):
		return {"ok": false, "error": "asr_unavailable"}
	var boundary := "NaretAudio" + str(Time.get_ticks_usec())
	var body := PackedByteArray()
	var fields := {"model": asr_model, "response_format": "json"}
	# Each microphone recording is a separate report. Whisper's previous-audio
	# context can otherwise repeat an earlier sentence instead of the new report.
	if not local_asr_url.is_empty():
		fields["no_context"] = "true"
	if language in ["de", "pl", "en"]:
		fields["language"] = language
		fields["prompt"] = ASR_VOCABULARY[language]
	for name: String in fields:
		body.append_array(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n%s\r\n" % [boundary, name, fields[name]]).to_utf8_buffer())
	body.append_array(("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n" % boundary).to_utf8_buffer())
	body.append_array(wav)
	body.append_array(("\r\n--%s--\r\n" % boundary).to_utf8_buffer())
	if not local_asr_url.is_empty():
		return await _transcribe_local(body, "multipart/form-data; boundary=" + boundary)
	return await _transcribe_cloud(body, "multipart/form-data; boundary=" + boundary)


## A second upload of the same sentence on a fresh connection when the first has not
## answered within this time (4 Dec 2026). Headset log of that day: the server answered in
## 1.4 s (median of 46), but two requests hung until the 40 s deadline, and the trainee
## waited 51 s and 82 s after "the scene is safe" and "he is not responding". The first
## request is not cut off (a slow hotspot may still answer it); whichever answers first
## counts and the other is dropped.
const ASR_HEDGE_AFTER_S := 5.0

## One sentence's uploads: woken whenever an upload ends or the hedge time is over.
class AsrRace extends RefCounted:
	signal wake
	var done := false
	var result := {}
	var pending := 0
	var all_started := false
	var winner := ""

func _transcribe_cloud(body: PackedByteArray, content_type: String) -> Dictionary:
	# A Quest connection drop must not discard the only recording of the report.
	# HTTP errors such as 401 or 429 are not repeated. Restart cancels both uploads.
	var generation := _speech_request_generation
	var race := AsrRace.new()
	_asr_attempt("asr", body, content_type, race)
	if not race.done and race.pending > 0 and is_inside_tree():
		get_tree().create_timer(ASR_HEDGE_AFTER_S).timeout.connect(func(): race.wake.emit())
		await race.wake
	if generation != _speech_request_generation:
		return {"ok": false, "error": "cancelled"}
	# No answer yet, or a broken connection: the same sentence once more on a fresh one.
	# A server's own refusal (401, 429) is not repeated.
	if not race.done and (race.pending > 0 or int(race.result.get("http_status", 0)) == 0):
		print("NARET_ASR_RETRY route=cloud hedge")
		_asr_attempt("asr_hedge", body, content_type, race)
	race.all_started = true
	if race.pending == 0 and not race.done:
		race.done = true
	while not race.done:
		await race.wake
		if generation != _speech_request_generation:
			return {"ok": false, "error": "cancelled"}
	if generation != _speech_request_generation:
		return {"ok": false, "error": "cancelled"}
	# The slower upload is not waited for: its answer would come too late to matter.
	for service in ["asr", "asr_hedge"]:
		if service != race.winner and _busy.get(service, false) and _requests.has(service):
			var loser: HTTPRequest = _requests[service]
			loser.cancel_request()
			loser.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())
	var result: Dictionary = race.result
	if not result.get("ok", false):
		result["error"] = "cloud_asr_timeout" if result.get("error") == "timeout" else "cloud_asr_failed"
	return result

func _asr_attempt(service: String, body: PackedByteArray, content_type: String, race: AsrRace) -> void:
	race.pending += 1
	var result: Dictionary = await request_bytes(service, "/audio/transcriptions", body, content_type)
	race.pending -= 1
	if not race.done:
		if not result.get("ok", false):
			print("NARET_CLOUD_ASR_FAILURE service=", service, " transport=", result.get("transport", -1), " http=", result.get("http_status", 0), " latency_ms=", result.get("latency_ms", 0))
		race.result = result
		if result.get("ok", false) or (race.all_started and race.pending == 0):
			race.done = true
			race.winner = service
			if result.get("ok", false): print("NARET_ASR_ANSWER service=", service, " latency_ms=", result.get("latency_ms", 0))
	race.wake.emit()


func _transcribe_local(body: PackedByteArray, content_type: String) -> Dictionary:
	if _busy.get("asr", false):
		return {"ok": false, "error": "busy"}
	_busy["asr"] = true
	var generation := _speech_request_generation
	var response: Array = []
	for attempt in range(2):
		response = await _post_local_asr(body, content_type)
		if generation != _speech_request_generation:
			_busy["asr"] = false
			return {"ok": false, "error": "cancelled"}
		var transport := int(response[0])
		# Retry only transport failures, with the exact same audio and a fresh
		# connection. Recognition is read-only; observations are emitted once.
		if attempt == 0 and transport in [HTTPRequest.RESULT_CANT_CONNECT,
			HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR,
			HTTPRequest.RESULT_NO_RESPONSE, HTTPRequest.RESULT_TIMEOUT]:
			print("NARET_ASR_RETRY attempt=2 transport=", transport)
			continue
		break
	_busy["asr"] = false
	if response[0] == HTTPRequest.RESULT_TIMEOUT:
		return {"ok": false, "error": "local_asr_timeout"}
	var success := int(response[0]) == HTTPRequest.RESULT_SUCCESS and int(response[1]) == 200
	var parsed: Variant = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8()) if success else null
	if parsed is Dictionary and parsed.get("text") is String:
		return {"ok": true, "json": parsed}
	return {"ok": false, "error": "local_asr_connection_failed" if int(response[1]) == 0 else "local_asr_failed",
		"transport": int(response[0]), "http_status": int(response[1])}


func _post_local_asr(body: PackedByteArray, content_type: String) -> Array:
	var request := HTTPRequest.new()
	request.use_threads = false # A lost USB socket must not block the render loop on cancel.
	request.timeout = LOCAL_ASR_TIMEOUT_S
	request.body_size_limit = 1024 * 1024
	request.max_redirects = 0
	add_child(request)
	_local_asr_request = request
	var err := request.request_raw(local_asr_url, ["Content-Type: " + content_type], HTTPClient.METHOD_POST, body)
	var response: Array
	if err != OK:
		response = [HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray()]
	else:
		response = await request.request_completed
	if _local_asr_request == request: _local_asr_request = null
	request.queue_free()
	return response


## What speech recognition gets: 16 kHz, one channel (14 Nov 2026). The microphone
## records 44.1 kHz stereo, 175 KB per second, and that went up as it was. Through a
## phone hotspot a 3 s sentence (500 KB) never arrived: the headset waited for ever,
## and the same upload from a PC on that hotspot was cut off after 46 s, while 16 kHz
## mono (90 KB) came back in 14 s. Whisper turns every upload into 16 kHz mono
## before it listens, so nothing it would hear is lost; the upload is 5.5 times smaller.
const SPEECH_RATE := 16000

static func speech_wav(recording: AudioStreamWAV) -> PackedByteArray:
	var data := recording.data
	var channels := 2 if recording.stereo else 1
	var frames := data.size() / (2 * channels)
	if recording.format != AudioStreamWAV.FORMAT_16_BITS or recording.mix_rate <= SPEECH_RATE or frames == 0:
		return encode_wav(recording)
	var ratio := float(recording.mix_rate) / SPEECH_RATE
	var count := int(frames / ratio)
	var out := PackedByteArray()
	out.resize(count * 2)
	for i in count:
		# Each new sample is the mean of the input samples it stands for (both
		# channels): a box low-pass, so nothing above 8 kHz folds back as noise.
		var first := int(i * ratio)
		var last := mini(int((i + 1) * ratio), frames)
		var total := 0
		for frame in range(first, last):
			for channel in channels:
				total += data.decode_s16((frame * channels + channel) * 2)
		out.encode_s16(i * 2, clampi(total / maxi((last - first) * channels, 1), -32768, 32767))
	var small := AudioStreamWAV.new()
	small.format = AudioStreamWAV.FORMAT_16_BITS
	small.mix_rate = SPEECH_RATE
	small.stereo = false
	small.data = out
	return encode_wav(small)

static func encode_wav(recording: AudioStreamWAV) -> PackedByteArray:
	# PCM16 from AudioEffectRecord, built in memory: no speech file is ever stored.
	var data := recording.data
	var channels := 2 if recording.stereo else 1
	var wav := StreamPeerBuffer.new()
	wav.put_data("RIFF".to_ascii_buffer())
	wav.put_u32(36 + data.size())
	wav.put_data("WAVEfmt ".to_ascii_buffer())
	wav.put_u32(16)
	wav.put_u16(1)
	wav.put_u16(channels)
	wav.put_u32(recording.mix_rate)
	wav.put_u32(recording.mix_rate * channels * 2)
	wav.put_u16(channels * 2)
	wav.put_u16(16)
	wav.put_data("data".to_ascii_buffer())
	wav.put_u32(data.size())
	wav.put_data(data)
	return wav.data_array


static func decode_audio(bytes: PackedByteArray) -> AudioStream:
	# Never pass untrusted HTTP audio to the native WAV chunk walker. A streaming
	# WAV with an unfinalised length made it repeatedly seek beyond EOF on Quest,
	# blocking the render thread and preventing the recorded fallback from playing.
	if bytes.size() < 12 or bytes.slice(0, 4).get_string_from_ascii() != "RIFF" or bytes.slice(8, 12).get_string_from_ascii() != "WAVE":
		return null
	var cursor := 12
	var channels := 0
	var rate := 0
	var bits := 0
	var alignment := 0
	var pcm := PackedByteArray()
	while cursor + 8 <= bytes.size():
		var chunk := bytes.slice(cursor, cursor + 4).get_string_from_ascii()
		var length := int(bytes.decode_u32(cursor + 4))
		cursor += 8
		var remaining := bytes.size() - cursor
		# Some streaming writers use UINT32_MAX for a final data chunk. Its actual
		# payload is the remaining HTTP body. Other truncated chunks are invalid.
		if chunk == "data" and length == 0xffffffff:
			length = remaining
		if length > remaining: return null
		if chunk == "fmt ":
			if length < 16 or bytes.decode_u16(cursor) != 1: return null
			channels = bytes.decode_u16(cursor + 2)
			rate = bytes.decode_u32(cursor + 4)
			alignment = bytes.decode_u16(cursor + 12)
			bits = bytes.decode_u16(cursor + 14)
			if channels not in [1, 2] or bits not in [8, 16] or rate <= 0: return null
			if alignment != channels * (bits / 8): return null
		elif chunk == "data":
			pcm = bytes.slice(cursor, cursor + length)
		cursor += length + (length % 2)
	if channels == 0 or pcm.is_empty() or pcm.size() % alignment != 0: return null
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS if bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	stream.mix_rate = rate
	stream.stereo = channels == 2
	stream.data = pcm
	return stream

func cancel_speech_requests() -> void:
	_speech_request_generation += 1
	# cancel_request() alone does not complete await request_completed. Resolve the
	# cancelled awaiters so old work cannot keep the next exercise waiting.
	var requests: Array[HTTPRequest] = _local_tts_requests.duplicate()
	if is_instance_valid(_local_asr_request): requests.append(_local_asr_request)
	for service in ["asr", "asr_hedge", "tts"]:
		if _busy.get(service, false) and _requests.has(service): requests.append(_requests[service])
	for request in requests:
		if not is_instance_valid(request): continue
		request.cancel_request()
		request.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())
