extends "res://tests/suite.gd"
## 4 Dec 2026: the trainee answers the dispatcher in their own words; what happened and
## where are found separately, so only the missing part is asked for.

func run() -> Array[String]:
	failures.clear()
	var both := [
		"Someone has collapsed and isn't responding. I'm at the university library.",
		"A man fell down, he is not breathing, we are at Main Street 12.",
		"Ein Mann ist zusammengebrochen, ich bin in der Bahnhofstraße 5.",
		"Mężczyzna upadł i nie reaguje, jestem w domu na ulicy Długiej.",
	]
	for text in both:
		check(NaretCallReport.what_happened(text) and NaretCallReport.location(text), "what and where: " + text)
	for text in ["My husband collapsed and is not responding.", "Er ist bewusstlos.", "On nie oddycha."]:
		check(NaretCallReport.what_happened(text) and not NaretCallReport.location(text), "only what: " + text)
	for text in ["I'm at the park near the station.", "Hauptstraße 7, zweiter Stock.", "Jestem na dworcu."]:
		check(NaretCallReport.location(text) and not NaretCallReport.what_happened(text), "only where: " + text)
	for text in ["Hello?", "Yes.", "I am calling 112."]:
		check(not NaretCallReport.what_happened(text) and not NaretCallReport.location(text), "neither: " + text)
	for key in ["dispatcher.ask", "dispatcher.what", "dispatcher.where", "dispatcher.again", "dispatcher.ack"]:
		for lang in ["en", "de", "pl"]:
			check(NaretLanguage.text(key, lang) != key, "text %s in %s" % [key, lang])
	return failures
