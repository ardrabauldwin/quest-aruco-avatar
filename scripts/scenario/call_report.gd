class_name NaretCallReport
extends RefCounted
## The trainee's answer to the dispatcher (4 Dec 2026): "What has happened, and where are
## you?" Two separate findings, in the trainee's own words: whether the answer says what
## happened to the person, and whether it names a place. Each is found by meaning words of
## English, German and Polish together (trainees mix them). A missing part is asked for
## on its own; nothing else is judged.

const WHAT := [
	# English
	"collaps", "fell", "fallen", "fall down", "faint", "passed out", "pass out", "unconscious",
	"respon", "not breathing", "isn't breathing", "stopped breathing", "no breathing", "breath",
	"cardiac", "heart", "arrest", "seizure", "lying", "is down", "went down", "injur", "hurt",
	"not moving", "doesn't move", "won't wake", "not waking",
	# German
	"zusammengebrochen", "zusammengeklappt", "umgefallen", "umgekippt", "gestürzt", "hingefallen",
	"bewusstlos", "ohnmächtig", "reagiert", "atmet", "atmung", "herz", "kollabiert", "kollaps",
	"liegt", "bewegt sich nicht", "wacht nicht",
	# Polish
	"upadł", "przewrócił", "zasłabł", "zemdlał", "nieprzytomn", "reaguje", "oddycha", "oddech",
	"serc", "zawał", "leży", "przytomnoś", "nie rusza",
]

const WHERE_PHRASES := [
	# English
	"i'm at", "i am at", "we're at", "we are at", "i'm in", "i am in", "we're in", "we are in",
	"i'm on", "i am on", "we're on", "we are on", "address", "located", "next to", "near the",
	"corner", "living room", "at home",
	# German
	"ich bin in", "ich bin im", "ich bin am", "ich bin auf", "ich bin bei", "wir sind in",
	"wir sind im", "wir sind am", "wir sind auf", "wir sind bei", "adresse", "neben", "in der nähe",
	"ecke", "zu hause", "zuhause",
	# Polish
	"jestem w", "jestem na", "jestem przy", "jesteśmy w", "jesteśmy na", "jesteśmy przy", "adres",
	"obok", "niedaleko", "w domu", "róg",
]

## Whole words that name a place (or, for Polish, its usual case forms).
const WHERE_WORDS := [
	# English
	"street", "st", "road", "rd", "avenue", "lane", "drive", "square", "number", "house", "home",
	"flat", "apartment", "floor", "building", "room", "office", "park", "station", "school",
	"university", "campus", "hospital", "shop", "store", "mall", "restaurant", "hotel", "library",
	"church", "garden", "kitchen", "bedroom", "hall", "lab", "gym", "car", "parking",
	# German
	"straße", "strasse", "str", "allee", "gasse", "platz", "hausnummer", "nummer", "haus",
	"wohnung", "etage", "stock", "stockwerk", "gebäude", "zimmer", "raum", "büro", "bahnhof",
	"schule", "universität", "uni", "krankenhaus", "geschäft", "laden", "supermarkt", "hotel",
	"bibliothek", "kirche", "garten", "küche", "wohnzimmer", "flur", "labor", "parkplatz",
	# Polish
	"ulica", "ulicy", "ul", "aleja", "alei", "plac", "placu", "numer", "dom", "domu", "mieszkanie",
	"mieszkaniu", "piętro", "piętrze", "budynek", "budynku", "pokój", "pokoju", "biuro", "biurze",
	"park", "parku", "dworzec", "dworcu", "szkoła", "szkole", "uniwersytet", "uniwersytecie",
	"uczelnia", "uczelni", "kampus", "szpital", "szpitalu", "sklep", "sklepie", "restauracja",
	"restauracji", "biblioteka", "bibliotece", "kościół", "ogród", "ogrodzie", "kuchnia", "kuchni",
	"salon", "salonie", "korytarz", "korytarzu", "laboratorium", "parking", "parkingu",
]

## German place names are often one word ending in these ("Hauptstraße", "Marktplatz").
const WHERE_ENDINGS := ["straße", "strasse", "platz", "allee", "gasse", "weg"]

static func _words(text: String) -> PackedStringArray:
	var clean := text.to_lower()
	for mark in [",", ".", "!", "?", ";", ":", "\"", "(", ")", "-"]:
		clean = clean.replace(mark, " ")
	return clean.split(" ", false)

static func what_happened(text: String) -> bool:
	var lower := " " + text.to_lower() + " "
	for word in WHAT:
		if lower.contains(word): return true
	return false

static func location(text: String) -> bool:
	var lower := " " + text.to_lower().replace("’", "'") + " "
	for phrase in WHERE_PHRASES:
		if lower.contains(" " + phrase + " ") or lower.contains(" " + phrase + ","): return true
	for word in _words(text):
		if word in WHERE_WORDS: return true
		for ending in WHERE_ENDINGS:
			if word.length() > ending.length() + 2 and word.ends_with(ending): return true
		# A house number or postcode; 112 is the number just dialled, not a place.
		if word.is_valid_int() and word != "112": return true
	return false
