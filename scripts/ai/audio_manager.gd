class_name NaretAudioManager
extends Node
## Voice-activated microphone, asynchronous ASR, and bounded double-buffered speech.

signal transcript_ready(text: String)
signal playback_changed(active: bool)
signal recording_changed(active: bool)
signal listening_changed(active: bool)
signal status_changed(message: String)
signal utterance_started(text: String, language: String, source: String, speaker: String)

## Zero disables the automatic stop: a recording ends only on trailing silence,
## Microphone OFF, focus loss or reset. Set a positive value to restore a cap.
const MAX_RECORDING_SECONDS := 0.0
## Voice activity detection, ported from the learning platform's SpeakGame VAD.
## The threshold is room- and microphone-dependent; treat it as a calibration knob.
const VAD_THRESHOLD := 0.02
const VAD_SILENCE_MS := 1200
## Keep audio just before activation so the first word is not clipped.
const PRE_ROLL_SECONDS := 0.35
var language := "pl"
var recording_language := "" # Setting when capture began.
var recognition_language := "" # Actual language passed to the last/current ASR request.
var recording := false
var listening := false
var _api: NaretUniAPIClient
var _microphone: AudioStreamPlayer
var _recorder: AudioEffectRecord
var _players: Array[AudioStreamPlayer] = []
var _player_index := 0
var _playing := false
var _instruction_revision := 0
var _voice_cache: Dictionary = {}
var _coach_clips: Dictionary = {} # Fixed guidance must never be evicted by dialogue.
var _recording_start := 0
var _input_focused := true
var _capture_generation := 0
var _transcribing := false
var _preparing := false
var _pending: Array[Dictionary] = []
var _ready_audio: Array[Dictionary] = []
var _clips: Dictionary = {}
var _clip_texts: Dictionary = {}
var _capture_bus_name := ""
var _capture: AudioEffectCapture
var _level := 0.0
var _speech_seen := false
var _silence_start := 0
var _speech_bus_name := ""
var _spectrum: AudioEffectSpectrumAnalyzerInstance
var _generation := 0
var _recent_frames := PackedVector2Array()
var _recording_prefix := PackedVector2Array()
var _last_recording_s := 0.0        # length of the last upload, for the invented-speech check
var _last_recording_silent := false
## Early recognition (17 Nov 2026, "the biggest challenge for a new person is the wait
## for a response"). The university server has no live/streaming recognition (only
## finished recordings, checked 17 Nov 2026), so: after SPECULATE_SILENCE_MS of quiet the
## words so far are already sent. If the speaker stays quiet until VAD_SILENCE_MS, that
## answer is used (about 0.7 s sooner); if they speak again, it is thrown away.
const SPECULATE_SILENCE_MS := 500
var _live_frames := PackedVector2Array()
var _spec_id := 0
## The early request whose audio still covers the whole utterance, or -1.
var _spec_for := -1
var _spec_running := false
var _spec_result := {}
signal _spec_finished


func configure(api_client: NaretUniAPIClient) -> void:
	_api = api_client

## The trailing silence that ends an utterance: the device setting, else VAD_SILENCE_MS.
func _silence_limit_ms() -> int:
	return _api.vad_silence_ms if is_instance_valid(_api) else VAD_SILENCE_MS


func _ready() -> void:
	# Configure with the shared client before speech. Standalone use is supported.
	AudioServer.add_bus()
	var speech_bus := AudioServer.bus_count - 1
	_speech_bus_name = "NaretSpeech_" + str(get_instance_id())
	AudioServer.set_bus_name(speech_bus, _speech_bus_name)
	var analyzer := AudioEffectSpectrumAnalyzer.new()
	analyzer.fft_size = AudioEffectSpectrumAnalyzer.FFT_SIZE_256
	AudioServer.add_bus_effect(speech_bus, analyzer)
	_spectrum = AudioServer.get_bus_effect_instance(speech_bus, 0) as AudioEffectSpectrumAnalyzerInstance
	for index in 2:
		var player := AudioStreamPlayer.new()
		player.name = "SpeechBuffer" + str(index)
		player.bus = _speech_bus_name
		add_child(player)
		player.finished.connect(_on_playback_finished)
		_players.append(player)
	_load_offline_clips()
	var coach_manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/audio/coaching/manifest.json")) if FileAccess.file_exists("res://assets/audio/coaching/manifest.json") else {}
	if coach_manifest is Dictionary:
		for clip: Dictionary in coach_manifest.get("clips", []):
			# Dispatcher and ambulance crew clips (issue #1) carry their speaker.
			var coach_key := str(clip.language) + ":" + str(clip.get("speaker", "instructor")) + ":" + str(clip.text)
			_coach_clips[coach_key] = load(str(clip.path))
	# Exact one/two-breath and multilingual confirmation clips must work even
	# when the reply TTS endpoint is unavailable.
	var confirmation_path := "res://assets/audio/confirmation/manifest.json"
	if FileAccess.file_exists(confirmation_path):
		var confirmation_manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(confirmation_path))
		if confirmation_manifest is Dictionary:
			for clip: Dictionary in confirmation_manifest.get("clips", []):
				_coach_clips[str(clip.language) + ":" + str(clip.get("speaker", "instructor")) + ":" + str(clip.text)] = load(str(clip.path))
	_microphone = AudioStreamPlayer.new()
	_microphone.name = "Microphone"
	_microphone.stream = AudioStreamMicrophone.new()
	add_child(_microphone)
	AudioServer.add_bus()
	var capture_bus := AudioServer.bus_count - 1
	var bus_name := "NaretCapture_" + str(get_instance_id())
	_capture_bus_name = bus_name
	AudioServer.set_bus_name(capture_bus, bus_name)
	_recorder = AudioEffectRecord.new()
	_recorder.format = AudioStreamWAV.FORMAT_16_BITS
	AudioServer.add_bus_effect(capture_bus, _recorder)
	# A second tap on the same bus supplies the level the recorder cannot report.
	_capture = AudioEffectCapture.new()
	AudioServer.add_bus_effect(capture_bus, _capture)
	AudioServer.set_bus_mute(capture_bus, true) # Capture before muting; no mic feedback.
	_microphone.bus = bus_name


func _exit_tree() -> void:
	listening = false
	if recording:
		recording = false
		_recorder.set_recording_active(false)
		recording_changed.emit(false)
	if is_instance_valid(_microphone):
		_microphone.stop()
	for bus_name in [_capture_bus_name, _speech_bus_name]:
		var index := AudioServer.get_bus_index(bus_name)
		if index > 0: AudioServer.remove_bus(index)


func get_speech_amplitude() -> float:
	if not _playing or _spectrum == null: return 0.0
	var magnitude := _spectrum.get_magnitude_for_frequency_range(90.0, 4000.0)
	return clampf(maxf(magnitude.x, magnitude.y) * 18.0, 0.0, 1.0)


## Speech energy in three bands for the lips: low (jaw), mid (rounded vowels), high
## (wide vowels, sibilants); each 0..1 on the same scale as get_speech_amplitude().
func get_speech_bands() -> Vector3:
	if not _playing or _spectrum == null: return Vector3.ZERO
	var bands := Vector3.ZERO
	var edges := [90.0, 400.0, 1500.0, 4000.0]
	for i in 3:
		var magnitude := _spectrum.get_magnitude_for_frequency_range(edges[i], edges[i + 1])
		bands[i] = clampf(maxf(magnitude.x, magnitude.y) * 18.0, 0.0, 1.0)
	return bands


func set_language(lang: String) -> void:
	language = lang if lang in ["de", "pl", "en"] else "pl"


func set_listening(enabled: bool) -> void:
	## Arms voice activation. The recorder only runs once someone actually speaks.
	if enabled == listening:
		return
	if enabled and not _microphone_available():
		listening_changed.emit(false)
		return
	listening = enabled
	if enabled:
		if _input_focused: _microphone.play()
		_reset_vad()
		status_changed.emit("listening" if _input_focused else "microphone_paused")
	else:
		if recording:
			end_recording()
		_microphone.stop()
		status_changed.emit("listening_off")
	listening_changed.emit(enabled)


func set_input_focus(focused: bool) -> void:
	if focused == _input_focused: return
	_input_focused = focused
	# Discard an interrupted recording; never send a partial background capture.
	if recording:
		recording = false
		_recorder.set_recording_active(false)
		recording_changed.emit(false)
	# Keep the stream open, as in the older capture path. Stopping/reopening
	# AudioStreamMicrophone on every Quest focus transition can interrupt input.
	# _process() blocks recording while unfocused, and the reset discards audio
	# accumulated outside the exercise before it can reach recognition.
	_reset_vad()
	if listening:
		if focused and not _microphone.playing and _microphone_available(): _microphone.play()
		status_changed.emit("listening" if focused else "microphone_paused")

func _microphone_available() -> bool:
	if OS.get_name() == "Android" and "android.permission.RECORD_AUDIO" not in OS.get_granted_permissions():
		OS.request_permissions()
		status_changed.emit("microphone_permission_required")
		return false
	if not bool(ProjectSettings.get_setting("audio/driver/enable_input", false)):
		status_changed.emit("microphone_input_disabled")
		return false
	return true


func _reset_vad() -> void:
	_speech_seen = false
	_silence_start = 0
	_level = 0.0
	_recent_frames.clear()
	if _capture != null:
		_capture.clear_buffer()


func input_level() -> float:
	## Root mean square of the frames captured since the last call.
	if _capture == null:
		return 0.0
	var frames := _capture.get_frames_available()
	if frames <= 0:
		# Missing frames are not continuing speech. A stale loud sample previously
		# kept the silence timer reset until the 12-second recording limit.
		_level = 0.0
		return 0.0
	var buffer := _capture.get_buffer(frames)
	# Capture and Record share the mixer rate. Retain only idle microphone audio;
	# never prepend Anna's or the instructor's playback to a learner recording.
	if not recording and not _playing and not _preparing and not _transcribing:
		_recent_frames.append_array(buffer)
		var limit := int(AudioServer.get_mix_rate() * PRE_ROLL_SECONDS)
		if _recent_frames.size() > limit:
			_recent_frames = _recent_frames.slice(_recent_frames.size() - limit)
	if recording:
		_live_frames.append_array(buffer)
	var total := 0.0
	for frame: Vector2 in buffer:
		total += frame.x * frame.x
	_level = sqrt(total / float(buffer.size())) if buffer.size() > 0 else 0.0
	return _level


## 20 Nov 2026 (user: "never interrupt while I'm speaking; wait until I finish and allow a
## very short pause before replying"): no voice line starts while the trainee is speaking or
## their words are being recognised, nor within REPLY_PAUSE_MS after that. A line that was
## already waiting before they finished (a timed hint) waits STALE_LINE_MS instead, so the
## answer to what they said can take its place; an instructor line is replaced by a newer one.
## Never longer than HOLD_MAX_MS, so a microphone stuck open cannot silence the app.
const REPLY_PAUSE_MS := 450
const STALE_LINE_MS := 2500
const HOLD_MAX_MS := 12000
var _floor_end_ms := -100000
var _held_since_ms := 0

func _trainee_has_floor(queued_ms: int, now: int) -> bool:
	if recording or _transcribing: return true
	return now - _floor_end_ms < (STALE_LINE_MS if queued_ms < _floor_end_ms else REPLY_PAUSE_MS)

func _process(_delta: float) -> void:
	if recording or _transcribing: _floor_end_ms = Time.get_ticks_msec()
	if _held_since_ms > 0 and not _playing: _play_next()
	_reconcile_playback()
	if recording and MAX_RECORDING_SECONDS > 0.0 and (Time.get_ticks_msec() - _recording_start) >= int(MAX_RECORDING_SECONDS * 1000):
		end_recording()
		return
	if not listening or not _input_focused:
		return
	update_voice_activity(input_level(), Time.get_ticks_msec())


func _reconcile_playback() -> void:
	# A stopped player need not emit finished (e.g. an interrupted Android
	# playback). Its stale flag must not suppress all subsequent voice activation.
	if not _playing: return
	for player: AudioStreamPlayer in _players:
		if player.playing: return
	_on_playback_finished()


func update_voice_activity(level: float, now: int) -> void:
	## Speech starts a recording; trailing silence ends it. While the bystander is
	## speaking or a transcript is in flight the microphone must not retrigger on
	## the app's own voice.
	# Preparing a response must also suppress automatic microphone activation.
	# Otherwise ambient sound can call begin_recording(), which cancels the
	# in-flight TTS before its first sample is played.
	# 20 Nov 2026: a line being prepared while the trainee is already speaking no longer
	# stops the listening. It used to reset here, the recording never saw its trailing
	# silence, and the app talked over the sentence (see _trainee_has_floor).
	if _playing or _transcribing or (_preparing and not recording):
		_reset_vad()
		return
	if not recording:
		if level > VAD_THRESHOLD:
			begin_recording()
			# The triggering block already contained speech, including quick words.
			_speech_seen = recording
		return
	if level > VAD_THRESHOLD:
		_speech_seen = true
		_silence_start = 0
		_spec_for = -1 # more words: an early answer no longer covers the utterance
		if _spec_running and is_instance_valid(_api): _api.abandon_speech_request()
		return
	# Trailing silence already takes 1.2 s; a separate 0.5 s recording-age
	# guard could not shorten/extend an automatically triggered recording.
	if not _speech_seen:
		return
	if _silence_start == 0:
		_silence_start = now
	elif now - _silence_start > _silence_limit_ms():
		# Latency log (30 Nov 2026): the last voiced moment and the end of the wait.
		print("NARET_T event=speech_end ms=%d" % _silence_start)
		print("NARET_T event=recording_end ms=%d silence_ms=%d" % [now, _silence_limit_ms()])
		end_recording()
	elif now - _silence_start > SPECULATE_SILENCE_MS and _spec_for < 0 and not _spec_running:
		_speculate()


func begin_recording() -> void:
	if not _input_focused:
		status_changed.emit("microphone_paused")
		return
	if recording:
		return
	if _transcribing:
		recording_changed.emit(false)
		return
	if not _microphone_available():
		recording_changed.emit(false)
		return
	recording_language = language
	_recording_prefix = _recent_frames.duplicate()
	_live_frames.clear()
	_spec_for = -1
	_spec_result = {}
	stop_speech()
	recording = true
	_recording_start = Time.get_ticks_msec()
	_speech_seen = false
	_silence_start = 0
	# Voice activation already opened the microphone in set_listening().
	# Restarting its playback here can stop the shared Android input stream.
	if not _microphone.playing:
		_microphone.play()
	_recorder.set_recording_active(true)
	recording_changed.emit(true)
	status_changed.emit("recording")


func end_recording() -> void:
	if not recording:
		return
	recording = false
	recording_changed.emit(false)
	_recorder.set_recording_active(false)
	# Under 0.1 s the recorder may hold no mixed audio yet, and get_recording()
	# errors on an empty buffer; it would be too short to transcribe anyway.
	var too_short := Time.get_ticks_msec() - _recording_start < 100
	# Voice activation keeps the microphone open for the next utterance.
	if not listening:
		_microphone.stop()
	else:
		_reset_vad()
	var captured: AudioStreamWAV = null if too_short else _recorder.get_recording()
	if captured == null or captured.data.size() < 3200:
		status_changed.emit("recording_empty")
		return
	if not _recording_prefix.is_empty():
		captured.data = encode_prefix(_recording_prefix, captured.stereo) + captured.data
	_recording_prefix.clear()
	# A recording that never got clearly louder than the VAD trigger holds no speech: warn
	# about the microphone instead of letting Whisper invent "Thank you." (2026-11-05).
	var stats := NaretRecordingCheck.level_stats(captured.data, captured.stereo, captured.mix_rate)
	_last_recording_s = float(stats.seconds)
	_last_recording_silent = NaretRecordingCheck.near_silent(stats)
	print("NARET_RECORDING seconds=%.1f peak_rms=%.3f voiced=%.2f silent=%s" % [stats.seconds, stats.peak_rms, stats.voiced_fraction, _last_recording_silent])
	if _last_recording_silent:
		status_changed.emit("microphone_silent")
		return
	var wav := NaretUniAPIClient.speech_wav(captured)
	if _spec_for >= 0:
		_finish_with_speculation(_spec_for, wav)
	else:
		_transcribe_audio(wav)

func _speculate() -> void:
	## Sends the words so far while the speaker is quiet; see SPECULATE_SILENCE_MS.
	var frames := _recording_prefix + _live_frames
	if frames.size() < int(AudioServer.get_mix_rate() * 0.3):
		return
	_ensure_api()
	_spec_id += 1
	var id := _spec_id
	_spec_for = id
	_spec_result = {}
	var early := AudioStreamWAV.new()
	early.format = AudioStreamWAV.FORMAT_16_BITS
	early.mix_rate = int(AudioServer.get_mix_rate())
	early.stereo = true
	early.data = encode_prefix(frames, true)
	var stats := NaretRecordingCheck.level_stats(early.data, early.stereo, early.mix_rate)
	if NaretRecordingCheck.near_silent(stats):
		return
	var generation := _capture_generation
	var lang := language
	_spec_running = true
	var result: Dictionary = await _api.transcribe(NaretUniAPIClient.speech_wav(early), lang)
	_spec_running = false
	if generation == _capture_generation and id == _spec_for:
		_spec_result = {"result": result, "language": lang}
	_spec_finished.emit()

func _finish_with_speculation(id: int, wav: PackedByteArray) -> void:
	## The utterance ended as the early request assumed: use its answer, waiting for it
	## if it is still on its way; without a usable one, send the full recording.
	_transcribing = true
	status_changed.emit("transcribing")
	var generation := _capture_generation
	while _spec_running:
		await _spec_finished
	if generation != _capture_generation: return
	var result: Dictionary = _spec_result.get("result", {}) if id == _spec_for else {}
	_spec_for = -1
	if not result.get("ok", false):
		_transcribing = false
		_transcribe_audio(wav)
		return
	print("NARET_ASR_EARLY used")
	print("NARET_T event=asr_done ms=%d early=true" % Time.get_ticks_msec())
	recognition_language = str(_spec_result.get("language", language))
	_transcribing = false
	_handle_transcription(result)

func _transcribe_audio(wav: PackedByteArray) -> void:
	_ensure_api()
	var generation := _capture_generation
	_transcribing = true
	recognition_language = language
	status_changed.emit("transcribing")
	# One recognition request at a time: a discarded early one may still be running.
	while _spec_running:
		await _spec_finished
	if generation != _capture_generation: return
	var result: Dictionary = await _api.transcribe(wav, recognition_language)
	if generation != _capture_generation: return
	_transcribing = false
	print("NARET_T event=asr_done ms=%d early=false" % Time.get_ticks_msec())
	_handle_transcription(result)

func _handle_transcription(result: Dictionary) -> void:
	if result.get("ok", false):
		var transcript: Variant = result.get("json", {}).get("text", "")
		if transcript is String and not transcript.strip_edges().is_empty():
			var why := NaretRecordingCheck.invented(transcript, recognition_language, _last_recording_s, _last_recording_silent)
			if not why.is_empty():
				print("NARET_TRANSCRIPT_REJECTED reason=", why, " seconds=%.1f text=" % _last_recording_s, transcript.strip_edges().left(80))
				status_changed.emit("microphone_silent")
				return
			status_changed.emit("transcribed")
			transcript_ready.emit(transcript.strip_edges().left(1000))
			return
		status_changed.emit("speech_not_understood")
		return
	var error := str(result.get("error", ""))
	print("NARET_ASR_FAILURE code=", error, " transport=", result.get("transport", -1), " http=", result.get("http_status", 0))
	match error:
		"local_asr_timeout", "cloud_asr_timeout": status_changed.emit("speech_recognition_timeout")
		"local_asr_connection_failed": status_changed.emit("speech_connection_failed")
		"local_asr_failed", "cloud_asr_failed": status_changed.emit("speech_server_error")
		"busy": status_changed.emit("speech_request_busy")
		_: status_changed.emit("asr_offline_use_text")


## A direct answer to what the trainee just said ("I'll get the AED"): it goes before
## everything that is still waiting (20 Nov 2026).
var _next_urgent := false

func speak_urgent(text: String, lang: String, clip_key: String, speaker: String) -> void:
	_next_urgent = true
	_answer_asked_ms = Time.get_ticks_msec()
	speak(text, lang, clip_key, speaker)
	_next_urgent = false

## Is a direct answer still waiting to be said? (Marek does not walk off before his.)
const ANSWER_WAIT_MAX_MS := 20000
var _answer_asked_ms := 0

func urgent_waiting() -> bool:
	return _answer_asked_ms > 0 and Time.get_ticks_msec() - _answer_asked_ms < ANSWER_WAIT_MAX_MS

## One voice at a time (user, 20 Nov 2026: "I didn't need someone to talk over or interrupt
## either"). A direct answer (Marek: "I'll get the defibrillator") neither cuts the line
## being said nor is spoken over it: it is the NEXT line, before everything else that waits.
## (Two earlier versions of the same day cut the running line, then spoke over it quietly.)
func answer_playing() -> bool:
	return _playing and _current_urgent

var _current_urgent := false
## While set, every line meant for the instructor is spoken by this speaker instead
## (26 Nov 2026: from the 112 call until the ambulance arrives only the dispatcher talks).
var instructor_voice := ""

func speak(text: String, lang: String = "pl", clip_key: String = "", speaker: String = "bystander", keep: bool = false) -> void:
	if speaker == "instructor" and not instructor_voice.is_empty():
		speaker = instructor_voice
	var urgent := _next_urgent
	_next_urgent = false
	## keep: an instructor line that a newer instruction must not replace (feedback such as
	## "Richtig. Erst Sicherheit prüfen", which comes right before the next step's line).
	## `speaker` says who is talking. Language no longer distinguishes them: in the
	## own-language mode the instructor and the bystander share one language.
	var target_language := lang if lang in ["de", "pl", "en"] else language
	if speaker == "anna": speaker = "bystander"
	if _pending.size() >= 6:
		_pending.pop_front()
	var item := {"text": text.left(1000), "language": target_language, "clip_key": clip_key, "speaker": speaker,
		"queued_ms": Time.get_ticks_msec(), "keep": keep, "urgent": urgent}
	if speaker == "instructor":
		_instruction_revision += 1
		item["instruction_revision"] = _instruction_revision
		# Only the newest instruction matters; one still waiting is out of date.
		_pending.assign(_pending.filter(func(other): return other.get("speaker") != "instructor" or other.get("keep", false)))
		_ready_audio.assign(_ready_audio.filter(func(other): return other.get("speaker") != "instructor" or other.get("keep", false)))
	_pending.insert(0 if urgent else _queue_slot(_pending, speaker), item)
	if not _preparing:
		_prepare_next()

## Is this sentence being said now or waiting to be said?
func has_line(text: String) -> bool:
	if text.is_empty(): return false
	if current_text == text: return true
	for queue: Array in [_pending, _ready_audio]:
		for item: Dictionary in queue:
			if str(item.get("text", "")) == text: return true
	return false


const STALE_INSTRUCTION_MS := 30000 # Allow the witness to finish before guidance.

static func _queue_slot(queue: Array, speaker: String) -> int:
	## People in the scene go before waiting instructor lines: a bystander reacts
	## now, the instructor's step prompt can wait a moment.
	if speaker == "instructor":
		return queue.size()
	for i in queue.size():
		if queue[i].get("speaker") == "instructor":
			return i
	return queue.size()


## The sentence being spoken now ("" when nobody speaks).
var current_text := ""

func stop_speech() -> void:
	current_text = ""
	_pending.clear()
	_ready_audio.clear()
	_generation += 1 # In-flight HTTP audio is discarded after a barge-in.
	for player: AudioStreamPlayer in _players:
		player.stop()
		player.stream = null
	_answer_asked_ms = 0
	_current_urgent = false
	if _playing:
		_playing = false
		playback_changed.emit(false)


func is_speaking() -> bool:
	return _playing or _preparing or not _pending.is_empty() or not _ready_audio.is_empty()

func _prepare_next() -> void:
	_preparing = true
	_ensure_api()
	while not _pending.is_empty():
		# At most two decoded streams are held while the current utterance plays.
		if _ready_audio.size() >= 2:
			break
		var item: Dictionary = _pending.pop_front()
		var generation := _generation
		var stream: AudioStream = null
		var source := "offline_clip"
		var requested_clip: String = item["language"] + "/" + item["clip_key"]
		var scripted: bool = item["text"].is_empty() or _clip_texts.get(requested_clip, "") == item["text"]
		var spoken_text := str(item["text"]) if not str(item["text"]).is_empty() else str(_clip_texts.get(requested_clip, ""))
		var cache_key := str(item["language"]) + ":" + str(item.get("speaker", "bystander")) + ":" + spoken_text
		stream = _coach_clips.get(cache_key, _voice_cache.get(cache_key))
		if stream == null and (not scripted or not _api.local_ai_url.is_empty()) and not spoken_text.is_empty() and _api.is_available(_api.tts_model):
			var result: Dictionary = await _api.synthesize(spoken_text, item["language"], item.get("speaker", "bystander"))
			if result.get("ok", false):
				stream = NaretUniAPIClient.decode_audio(result["body"])
				# The AED is a machine and sounds like one (13 Nov 2026).
				if stream != null and str(item.get("speaker", "")) == "aed":
					stream = robot_voice(stream)
				if stream != null:
					source = str(result.get("source", "cloud"))
					if _voice_cache.size() >= 32: _voice_cache.erase(_voice_cache.keys()[0])
					_voice_cache[cache_key] = stream
		if generation != _generation:
			continue
		if item.get("speaker") == "instructor" and item.get("instruction_revision", -1) != _instruction_revision: continue
		if stream == null:
			# Unscripted clarification has no matching recording. Keep its displayed
			# text instead of replacing it with the unrelated bystander calm clip.
			if str(item["clip_key"]).is_empty():
				print("NARET_CLIP_MISSING speaker=%s text=%s" % [item.get("speaker", ""), str(item["text"]).left(90)])
				status_changed.emit("audio_clip_missing")
				continue
			# A missing clip stays silent; no substitute line is played instead.
			var clip_id: String = item["language"] + "/" + item["clip_key"]
			stream = _clips.get(clip_id)
			item["text"] = _clip_texts.get(clip_id, item["text"])
			status_changed.emit("tts_offline_clip")
		if stream != null:
			item["stream"] = stream
			item["source"] = source
			_ready_audio.insert(0 if item.get("urgent", false) else _queue_slot(_ready_audio, item.get("speaker", "bystander")), item)
			if not _playing:
				_play_next()
		else:
			status_changed.emit("audio_clip_missing")
	_preparing = false


func _play_next() -> void:
	if _ready_audio.is_empty() or _players.is_empty():
		return
	var now := Time.get_ticks_msec()
	if not _playing and _trainee_has_floor(int(_ready_audio[0].get("queued_ms", now)), now) and (_held_since_ms == 0 or now - _held_since_ms < HOLD_MAX_MS):
		if _held_since_ms == 0:
			_held_since_ms = now
			print("NARET_VOICE_HOLD the trainee is speaking: the next line waits")
		return
	_held_since_ms = 0
	var item: Dictionary = _ready_audio.pop_front()
	# An instruction that waited behind the people for too long is out of date.
	while item.get("speaker") == "instructor" and Time.get_ticks_msec() - int(item.get("queued_ms", 0)) > STALE_INSTRUCTION_MS:
		if _ready_audio.is_empty():
			if _playing:
				_playing = false
				playback_changed.emit(false)
			return
		item = _ready_audio.pop_front()
	_player_index = 1 - _player_index
	var player := _players[_player_index]
	player.stream = item["stream"]
	player.play()
	print("NARET_T event=playback_start ms=%d speaker=%s text=%s" % [Time.get_ticks_msec(), str(item.get("speaker", "")), str(item["text"]).left(40)])
	current_text = str(item["text"])
	_current_urgent = bool(item.get("urgent", false))
	if _current_urgent: _answer_asked_ms = 0
	print("NARET_VOICE_START speaker=", item.get("speaker", "bystander"), " source=", item["source"])
	if not _playing:
		_playing = true
		playback_changed.emit(true)
	utterance_started.emit(item["text"], item["language"], item["source"], item.get("speaker", "bystander"))


func _on_playback_finished() -> void:
	# Both buffers share this callback. A late completion from the previous
	# buffer must not mark the current voice (and its actor) as finished.
	for player: AudioStreamPlayer in _players:
		if player.playing:
			return
	if _ready_audio.is_empty():
		_playing = false
		current_text = ""
		playback_changed.emit(false)
	else:
		_play_next()
	if not _preparing and not _pending.is_empty():
		_prepare_next()


func _ensure_api() -> void:
	if not is_instance_valid(_api):
		_api = NaretUniAPIClient.new()
		add_child(_api)


func _load_offline_clips() -> void:
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/audio/manifest.json"))
	if not manifest is Dictionary:
		return
	for item: Dictionary in manifest.get("clips", []):
		var clip_id: String = item["language"] + "/" + item["key"]
		var path: String = "res://assets/audio/" + item["file"]
		if ResourceLoader.exists(path):
			_clips[clip_id] = load(path)
			_clip_texts[clip_id] = item["text"]

## A machine's voice from a natural one: a 7 ms comb (metallic ring) and a 95 Hz tremolo
## (buzz), at the loudness it had. The words stay clear; the recorded German and Polish
## AED lines carry the same effect (build/tmp/robot_aed_clips.py). 16-bit mono only;
## anything else is returned as it is.
const ROBOT_DELAY_S := 0.007
const ROBOT_DRY := 0.6
const ROBOT_WET := 0.45
const ROBOT_TREMOLO_HZ := 95.0
const ROBOT_TREMOLO_DEPTH := 0.3

static func robot_voice(stream: AudioStream) -> AudioStream:
	var wav := stream as AudioStreamWAV
	if wav == null or wav.format != AudioStreamWAV.FORMAT_16_BITS or wav.stereo or wav.mix_rate <= 0:
		return stream
	var source := wav.data
	var count := source.size() / 2
	if count < 2: return stream
	var delay := int(ROBOT_DELAY_S * wav.mix_rate)
	var mixed := PackedFloat32Array()
	mixed.resize(count)
	var peak_in := 1.0
	var peak_out := 1.0
	var step := TAU * ROBOT_TREMOLO_HZ / wav.mix_rate
	for i in count:
		var dry := float(source.decode_s16(i * 2))
		var wet := float(source.decode_s16((i - delay) * 2)) if i >= delay else 0.0
		var value := (ROBOT_DRY * dry + ROBOT_WET * wet) * ((1.0 - ROBOT_TREMOLO_DEPTH) + ROBOT_TREMOLO_DEPTH * sin(step * i))
		mixed[i] = value
		peak_in = maxf(peak_in, absf(dry))
		peak_out = maxf(peak_out, absf(value))
	var gain := peak_in / peak_out
	var out := PackedByteArray()
	out.resize(count * 2)
	for i in count:
		out.encode_s16(i * 2, int(clampf(mixed[i] * gain, -32768.0, 32767.0)))
	var robot := AudioStreamWAV.new()
	robot.format = AudioStreamWAV.FORMAT_16_BITS
	robot.mix_rate = wav.mix_rate
	robot.stereo = false
	robot.data = out
	return robot

static func encode_prefix(frames: PackedVector2Array, stereo: bool) -> PackedByteArray:
	## Encode the same signed, little-endian 16-bit PCM as AudioEffectRecord.
	var pcm := StreamPeerBuffer.new()
	pcm.big_endian = false
	for frame in frames:
		if stereo:
			pcm.put_16(int(clampf(frame.x, -1.0, 1.0) * 32767.0))
			pcm.put_16(int(clampf(frame.y, -1.0, 1.0) * 32767.0))
		else:
			pcm.put_16(int(clampf((frame.x + frame.y) * 0.5, -1.0, 1.0) * 32767.0))
	return pcm.data_array

func reset_training() -> void:
	_capture_generation += 1
	if recording:
		recording = false
		_recorder.set_recording_active(false)
		recording_changed.emit(false)
	_transcribing = false
	_recording_prefix.clear()
	_reset_vad()
	stop_speech()
	if is_instance_valid(_api): _api.cancel_speech_requests()
