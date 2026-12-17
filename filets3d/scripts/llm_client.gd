class_name LLMClient
extends Node
## Connexion des pêcheurs à des modèles de langage (LLM).
##
## Les clés et la répartition des modèles par village se règlent dans le fichier .env
## à la racine du projet (res://.env). Un .env placé dans user:// ou les variables
## d'environnement du système complètent ce fichier.
## Tous les fournisseurs utilisent le format « chat completions » d'OpenAI.

signal status_changed

const HEURISTIC := "heuristique"
const ENV_PATHS: Array[String] = ["res://.env", "user://.env"]
const ORDER: Array[String] = ["groq", "gemini", "openrouter", "mistral", "ollama"]
const PRESETS := {
	"groq": {"nom": "Groq", "endpoint": "https://api.groq.com/openai/v1/chat/completions",
		"model": "openai/gpt-oss-20b", "rpm": 5, "max_tokens": 1200, "cle": true, "extra": {"reasoning_effort": "low"}},
	"gemini": {"nom": "Gemini", "endpoint": "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
		"model": "gemini-3.8-flash", "rpm": 6, "max_tokens": 2000, "cle": true, "extra": {"reasoning_effort": "low"}},
	"openrouter": {"nom": "OpenRouter", "endpoint": "https://openrouter.ai/api/v1/chat/completions",
		"model": "meta-llama/llama-3.3-70b-instruct:free", "rpm": 15, "max_tokens": 400, "cle": true, "extra": {}},
	"mistral": {"nom": "Mistral", "endpoint": "https://api.mistral.ai/v1/chat/completions",
		"model": "mistral-small-latest", "rpm": 6, "max_tokens": 400, "cle": true, "extra": {}},
	"ollama": {"nom": "Ollama", "endpoint": "http://127.0.0.1:11434/v1/chat/completions",
		"model": "llama3.2:3b", "rpm": 0, "max_tokens": 300, "cle": false, "extra": {"keep_alive": "30m"}, "timeout": 240},
}
const VILLAGES: Array[String] = ["Ostrel", "Bramois", "Tilque", "Hennad"]

var providers: Dictionary = {}   ## id -> réglages (préréglages + valeurs du .env)
var stats: Dictionary = {}       ## id -> compteurs de la partie
var assignment: Dictionary = {}  ## village -> id du fournisseur ou "heuristique"
var max_calls: int = 600
var temperature: float = 0.7
var env_files: Array[String] = []   ## fichiers .env effectivement lus
var warnings: Array[String] = []    ## lignes du .env mal comprises
var calls_made: int = 0
var calls_failed: int = 0
var pending: int = 0
var last_error: String = ""
var _busy: Dictionary = {}
var _last_call: Dictionary = {}

## ENREGISTREMENT ET REJEU
## Chaque réponse est rangée sous une clé stable « jour|type|pêcheur ». Au rejeu (mode synchrone, même
## graine), chaque pêcheur reçoit, au même moment du même jour, exactement la réponse qu'il avait reçue :
## aucun modèle n'est appelé.
var recording: Dictionary = {}   ## empreinte -> {res, brut, modele, latence_ms, erreur} (run en cours)
var replay: Dictionary = {}      ## réponses chargées depuis un run enregistré
var replaying: bool = false
var replay_misses: int = 0       ## prompts absents de l'enregistrement (devrait rester à 0)
var replay_pace: float = 1.5     ## rejeu : secondes réelles entre deux paroles au conseil (lisibilité)


func _init() -> void:
	load_config()


func _ready() -> void:
	warm_up_ollama()


## Charge le modèle Ollama en mémoire dès le lancement, sans attendre la première décision :
## sinon le premier appel (ou le premier après 5 min d'inactivité) paie le chargement du modèle.
## Sans effet si aucun village n'utilise Ollama ; une erreur ici est ignorée (ask() la signalera).
func warm_up_ollama() -> void:
	if not is_inside_tree() or not providers.has("ollama") or not assignment.values().has("ollama"):
		return
	var p: Dictionary = providers["ollama"]
	var base: String = str(p["endpoint"]).trim_suffix("/").trim_suffix("/chat/completions").trim_suffix("/v1")
	var http := HTTPRequest.new()
	http.timeout = 0.0
	add_child(http)
	http.request_completed.connect(func(_r, _c, _h, _b): http.queue_free())
	var body := {"model": p["model"], "keep_alive": str(p["extra"].get("keep_alive", "30m"))}
	if http.request(base + "/api/generate", PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		http.queue_free()


# ---------------------------------------------------------------------------
# CONFIGURATION (.env)
# ---------------------------------------------------------------------------

## (Re)lit le .env. Peut être appelé pendant que le jeu tourne (bouton « Recharger le .env »).
func load_config() -> void:
	stop_replay()   # relire le .env revient aux vrais modèles
	providers.clear()
	warnings.clear()
	env_files.clear()
	for id in ORDER:
		var p: Dictionary = PRESETS[id].duplicate(true)
		p["api_key"] = ""
		p["json_mode"] = true
		p["use_extra"] = true
		providers[id] = p
		if not stats.has(id):
			stats[id] = _blank_stats()
		if not _busy.has(id):
			_busy[id] = 0
			_last_call[id] = -100000
	for id in stats:
		stats[id]["exhausted"] = false
		stats[id]["streak"] = 0
		stats[id]["paused_until"] = 0
	for v in VILLAGES:
		assignment[v] = HEURISTIC
	max_calls = 600
	temperature = 0.7

	var env: Dictionary = {}
	for path in ENV_PATHS:
		if FileAccess.file_exists(path):
			env.merge(parse_env(FileAccess.get_file_as_string(path)), true)
			env_files.append(ProjectSettings.globalize_path(path))

	for id in ORDER:
		var up: String = id.to_upper()
		var key: String = _val(env, up + "_API_KEY")
		if key == "" and id == "gemini":
			key = _val(env, "GOOGLE_API_KEY")
		providers[id]["api_key"] = key
		var model: String = _val(env, up + "_MODEL")
		if model != "":
			providers[id]["model"] = model
		var ep: String = _val(env, up + "_ENDPOINT")
		if ep != "":
			providers[id]["endpoint"] = ep
		var to: String = _val(env, up + "_TIMEOUT")
		if to != "":
			if to.is_valid_int():
				providers[id]["timeout"] = clampi(to.to_int(), 10, 900)
			else:
				warnings.append("%s_TIMEOUT doit être un nombre de secondes (lu : « %s »)." % [up, to])
		var mt: String = _val(env, up + "_MAX_TOKENS")
		if mt != "":
			if mt.is_valid_int():
				providers[id]["max_tokens"] = clampi(mt.to_int(), 50, 32000)
			else:
				warnings.append("%s_MAX_TOKENS doit être un nombre entier (lu : « %s »)." % [up, mt])
		var reas: String = _val(env, up + "_REASONING").to_lower()
		if reas != "":
			if reas in ["off", "aucun", "defaut", "défaut", "default"]:
				providers[id]["extra"] = {}
			elif reas in ["none", "minimal", "low", "medium", "high"]:
				providers[id]["extra"] = {"reasoning_effort": reas}
			else:
				warnings.append("%s_REASONING : valeurs possibles low, medium, high, none, off (lu : « %s »)." % [up, reas])
		var rpm: String = _val(env, up + "_RPM")
		if rpm != "":
			if rpm.is_valid_int():
				providers[id]["rpm"] = maxi(0, rpm.to_int())
			else:
				warnings.append("%s_RPM doit être un nombre entier (lu : « %s »)." % [up, rpm])
	for v in VILLAGES:
		var raw: String = _val(env, "VILLAGE_" + v.to_upper())
		if raw != "":
			var id := normalize_brain(raw)
			if id == "":
				warnings.append("VILLAGE_%s=%s n'est pas reconnu : valeurs possibles groq, gemini, openrouter, mistral, ollama, heuristique." % [v.to_upper(), raw])
			else:
				assignment[v] = id
	var mc: String = _val(env, "LLM_MAX_CALLS")
	if mc.is_valid_int():
		max_calls = maxi(0, mc.to_int())
	var tp: String = _val(env, "LLM_TEMPERATURE").replace(",", ".")
	if tp.is_valid_float():
		temperature = clampf(tp.to_float(), 0.0, 2.0)
	status_changed.emit()


## Valeur du .env, sinon variable d'environnement du système.
func _val(env: Dictionary, k: String) -> String:
	if env.has(k) and str(env[k]) != "":
		return str(env[k])
	return OS.get_environment(k).strip_edges()


## Lit le texte d'un fichier .env : lignes CLE=valeur, commentaires #, guillemets facultatifs.
static func parse_env(text: String) -> Dictionary:
	var out: Dictionary = {}
	text = text.replace("﻿", "")
	for line in text.split("\n"):
		var l: String = line.strip_edges()
		if l == "" or l.begins_with("#"):
			continue
		if l.begins_with("export "):
			l = l.substr(7).strip_edges()
		var eq: int = l.find("=")
		if eq <= 0:
			continue
		var k: String = l.substr(0, eq).strip_edges().to_upper()
		var v: String = l.substr(eq + 1).strip_edges()
		if v.length() >= 2 and ((v.begins_with("\"") and v.ends_with("\"")) or (v.begins_with("'") and v.ends_with("'"))):
			v = v.substr(1, v.length() - 2)
		else:
			var hash_pos: int = v.find(" #")
			if hash_pos >= 0:
				v = v.substr(0, hash_pos).strip_edges()
		out[k] = v
	return out


static func normalize_brain(raw: String) -> String:
	var s: String = raw.strip_edges().to_lower()
	if s in ["heuristique", "heuristic", "regles", "règles", "aucun", "aucune", "non", "sans", "none", "rules"]:
		return HEURISTIC
	if s in ["google", "gemini", "ai studio", "aistudio"]:
		return "gemini"
	if s in ORDER:
		return s
	return ""


# ---------------------------------------------------------------------------
# ÉTAT
# ---------------------------------------------------------------------------

func _blank_stats() -> Dictionary:
	return {"calls": 0, "ok": 0, "failed": 0, "latency_ms": 0, "last_error": "", "exhausted": false, "streak": 0, "paused_until": 0}


## Modèles en train de répondre, avec le temps écoulé : « Ollama · 8 s, Groq · 1 s » ("" si aucun).
func thinking_text() -> String:
	var parts: Array[String] = []
	var now: int = Time.get_ticks_msec()
	for id in ORDER:
		if int(_busy.get(id, 0)) > 0:
			parts.append("%s · %d s" % [label(id), (now - int(_last_call.get(id, now))) / 1000])
	return ", ".join(parts)


func label(id: String) -> String:
	if id == HEURISTIC or not PRESETS.has(id):
		return "Règles (sans IA)"
	return str(PRESETS[id]["nom"])


func short_label(id: String) -> String:
	if id == HEURISTIC or not PRESETS.has(id):
		return "Règles"
	return str(PRESETS[id]["nom"]).substr(0, 7)


func model_label(id: String) -> String:
	if id == HEURISTIC or not providers.has(id):
		return "Règles (sans IA)"
	return "%s · %s" % [label(id), str(providers[id]["model"])]


func has_key(id: String) -> bool:
	return providers.has(id) and (str(providers[id]["api_key"]) != "" or not bool(providers[id]["cle"]))


func is_paused(id: String) -> bool:
	return stats.has(id) and Time.get_ticks_msec() < int(stats[id].get("paused_until", 0))


func is_ready(id: String) -> bool:
	return providers.has(id) and has_key(id) and str(providers[id]["endpoint"]) != "" and not bool(stats[id]["exhausted"]) and not is_paused(id)


## Pourquoi ce fournisseur ne peut pas être utilisé ("" s'il est prêt).
func problem(id: String) -> String:
	if not providers.has(id):
		return "fournisseur inconnu"
	if replaying:
		return ""   # rejeu : aucune clé ni aucun quota nécessaire
	if not has_key(id):
		return "pas de clé : remplissez %s_API_KEY dans le fichier .env" % id.to_upper()
	if bool(stats[id]["exhausted"]):
		return "quota gratuit épuisé pour aujourd'hui"
	if is_paused(id):
		return "en pause après 3 échecs de suite (reprise dans %d s)" % int((int(stats[id]["paused_until"]) - Time.get_ticks_msec()) / 1000)
	return ""


func used_providers() -> Array[String]:
	var out: Array[String] = []
	for v in VILLAGES:
		var id: String = assignment.get(v, HEURISTIC)
		if id != HEURISTIC and not out.has(id):
			out.append(id)
	return out


func budget_left() -> int:
	return max_calls - calls_made


static func prompt_key(system_prompt: String, user_prompt: String) -> String:
	return (system_prompt + "\n␞\n" + user_prompt).md5_text()


## Passe en mode rejeu : `responses` vient de reponses_llm.json, `brains` (village -> fournisseur)
## et `models` (fournisseur -> nom du modèle) de parametres.json.
func start_replay(responses: Dictionary, brains: Dictionary, models: Dictionary) -> void:
	replay = responses
	replaying = true
	replay_misses = 0
	for v in brains:
		assignment[v] = str(brains[v])
	for id in models:
		if providers.has(id):
			providers[id]["model"] = str(models[id])
	status_changed.emit()


func stop_replay() -> void:
	replay = {}
	replaying = false


func reset_counters() -> void:
	calls_made = 0
	calls_failed = 0
	recording = {}
	replay_misses = 0
	last_error = ""
	for id in stats:
		stats[id] = _blank_stats()
	status_changed.emit()


func describe() -> String:
	var parts: Array[String] = []
	for v in VILLAGES:
		parts.append("%s %s" % [v, short_label(assignment.get(v, HEURISTIC))])
	return "%s · %d/%d appels%s" % [" · ".join(parts), calls_made, max_calls, (" · %d en attente" % pending) if pending > 0 else ""]


# ---------------------------------------------------------------------------
# APPELS
# ---------------------------------------------------------------------------

## Envoie une requête au fournisseur `id` et renvoie l'objet JSON de la réponse ({} si échec).
## Respecte la limite de requêtes par minute du fournisseur ; plusieurs fournisseurs travaillent en parallèle.
## `meta` (facultatif) est rempli pour le monitoring : texte brut reçu, durée, erreur, nombre d'essais.
## `replay_key` range la réponse pour le rejeu (« jour|type|pêcheur ») ; vide = empreinte des prompts.
func ask(id: String, system_prompt: String, user_prompt: String, meta: Dictionary = {}, replay_key: String = "") -> Dictionary:
	meta["brut"] = ""
	meta["erreur"] = ""
	meta["latence_ms"] = 0
	meta["essais"] = 0
	meta["modele"] = model_label(id)
	if not is_inside_tree() or not providers.has(id):
		meta["erreur"] = "fournisseur inconnu"
		return {}
	var key: String = replay_key if replay_key != "" else prompt_key(system_prompt, user_prompt)
	var st: Dictionary = stats[id]
	if replaying:
		# Rejeu : on ressert la réponse enregistrée, sans aucun appel réseau. Au conseil, une courte
		# pause entre deux paroles laisse le temps de lire les bulles (0 = aussi vite que possible).
		if replay_pace > 0.0 and key.contains("|conseil|"):
			pending += 1
			await get_tree().create_timer(replay_pace).timeout
			pending -= 1
		var rec: Dictionary = replay.get(key, {})
		calls_made += 1
		st["calls"] = int(st["calls"]) + 1
		if rec.is_empty():
			replay_misses += 1
			meta["erreur"] = "rejeu : réponse absente de l'enregistrement"
			st["failed"] = int(st["failed"]) + 1
			return {}
		meta["brut"] = str(rec.get("brut", ""))
		meta["erreur"] = str(rec.get("erreur", ""))
		meta["latence_ms"] = int(rec.get("latence_ms", 0))
		meta["modele"] = str(rec.get("modele", meta["modele"]))
		var res: Variant = rec.get("res", {})
		var got: Dictionary = (res as Dictionary).duplicate(true) if res is Dictionary else {}
		if got.is_empty():
			st["failed"] = int(st["failed"]) + 1
		else:
			st["ok"] = int(st["ok"]) + 1
			st["latency_ms"] = int(st["latency_ms"]) + int(meta["latence_ms"])
		status_changed.emit()
		return got
	pending += 1
	status_changed.emit()
	var p: Dictionary = providers[id]
	var gap: int = 60000 / int(p["rpm"]) if int(p["rpm"]) > 0 else 0
	while int(_busy[id]) > 0 or Time.get_ticks_msec() - int(_last_call[id]) < gap:
		await get_tree().create_timer(0.1).timeout
	var out: Dictionary = {}
	if budget_left() > 0 and not bool(st["exhausted"]):
		_busy[id] = int(_busy[id]) + 1
		calls_made += 1
		st["calls"] = int(st["calls"]) + 1
		var t0: int = Time.get_ticks_msec()
		var retries_429 := 0
		while true:
			_last_call[id] = Time.get_ticks_msec()
			var r: Dictionary = await _request(id, system_prompt, user_prompt)
			var code: int = int(r["code"])
			meta["essais"] = int(meta["essais"]) + 1
			if code == 400 and bool(p["use_extra"]) and not (p["extra"] as Dictionary).is_empty():
				p["use_extra"] = false   # option non acceptée par ce modèle : on réessaie sans
				continue
			if code == 400 and bool(p["json_mode"]):
				p["json_mode"] = false   # « mode JSON » non accepté : on réessaie sans
				continue
			if code == 429:
				var b429: String = str(r["body"])
				var wait: float = maxf(float(r["retry_after"]), retry_hint(b429))
				# Quota du jour : seulement si le service ne propose pas de réessayer dans la minute.
				if _is_daily_limit(b429) and (wait <= 0.0 or wait > 60.0):
					st["exhausted"] = true
					_fail(id, "quota gratuit du jour épuisé. Réponse du service : " + api_error(b429))
					break
				retries_429 += 1
				if retries_429 <= 2:
					await get_tree().create_timer(clampf(wait if wait > 0 else 8.0, 1.0, 60.0)).timeout
					continue
				_fail(id, "trop de requêtes (429) : baissez %s_RPM dans le .env. Réponse du service : %s" % [id.to_upper(), api_error(str(r["body"]))])
				break
			if not bool(r["net_ok"]):
				_fail(id, str(r["error"]))
				break
			if code < 200 or code >= 300:
				_fail(id, http_message(id, code, str(r["body"])))
				break
			var raw_txt: String = _content(str(r["body"]))
			meta["brut"] = raw_txt if raw_txt.strip_edges() != "" else _reasoning(str(r["body"]))
			out = extract_json(raw_txt)
			if out.is_empty():
				out = extract_json(_reasoning(str(r["body"])))
			if out.is_empty():
				_fail(id, unreadable_message(id, str(r["body"])))
			else:
				st["ok"] = int(st["ok"]) + 1
				st["streak"] = 0
				st["latency_ms"] = int(st["latency_ms"]) + Time.get_ticks_msec() - t0
				st["last_error"] = ""
				last_error = ""
			break
		_busy[id] = int(_busy[id]) - 1
		meta["latence_ms"] = Time.get_ticks_msec() - t0
		if out.is_empty():
			meta["erreur"] = str(st["last_error"])
	else:
		meta["erreur"] = "quota du jour épuisé" if bool(st["exhausted"]) else "budget de la partie épuisé (LLM_MAX_CALLS)"
	# Enregistrement pour le rejeu (les échecs aussi : le rejeu doit retomber sur les mêmes règles de secours).
	recording[key] = {"res": out.duplicate(true), "brut": str(meta["brut"]), "modele": str(meta["modele"]),
		"latence_ms": int(meta["latence_ms"]), "erreur": str(meta["erreur"])}
	pending -= 1
	status_changed.emit()
	return out


func _fail(id: String, msg: String) -> void:
	stats[id]["failed"] = int(stats[id]["failed"]) + 1
	stats[id]["streak"] = int(stats[id].get("streak", 0)) + 1
	if int(stats[id]["streak"]) >= 3 and not bool(stats[id]["exhausted"]):
		# Trois échecs de suite : on laisse ce modèle de côté 2 minutes pour ne pas bloquer la simulation.
		stats[id]["paused_until"] = Time.get_ticks_msec() + 120000
		stats[id]["streak"] = 0
		msg += " — modèle mis en pause 2 minutes"
	stats[id]["last_error"] = msg
	calls_failed += 1
	last_error = "%s : %s" % [label(id), msg]


func _request(id: String, system_prompt: String, user_prompt: String) -> Dictionary:
	var p: Dictionary = providers[id]
	var http := HTTPRequest.new()
	http.timeout = float(p.get("timeout", 60))
	add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if str(p["api_key"]) != "":
		headers.append("Authorization: Bearer " + str(p["api_key"]))
	if id == "openrouter":
		headers.append("X-Title: FILETS")
	var body := {
		"model": p["model"],
		"temperature": temperature,
		"max_tokens": int(p["max_tokens"]),
		"messages": [
			{"role": "system", "content": system_prompt},
			{"role": "user", "content": user_prompt},
		],
	}
	if bool(p["json_mode"]):
		body["response_format"] = {"type": "json_object"}
	if bool(p["use_extra"]):
		for k in p["extra"]:
			body[k] = p["extra"][k]
	var err: int = http.request(str(p["endpoint"]), headers, HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		http.queue_free()
		return {"net_ok": false, "code": 0, "body": "", "retry_after": 0.0, "error": "requête impossible (adresse incorrecte ?)"}
	var res: Array = await http.request_completed
	http.queue_free()
	var retry := 0.0
	for h in (res[2] as PackedStringArray):
		if h.to_lower().begins_with("retry-after:"):
			var v: String = h.split(":", true, 1)[1].strip_edges()
			if v.is_valid_float():
				retry = v.to_float()
	return {
		"net_ok": int(res[0]) == HTTPRequest.RESULT_SUCCESS,
		"code": int(res[1]),
		"body": (res[3] as PackedByteArray).get_string_from_utf8(),
		"retry_after": retry,
		"error": _net_message(id, int(res[0])),
	}


func _net_message(id: String, result: int) -> String:
	match result:
		HTTPRequest.RESULT_SUCCESS:
			return ""
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR:
			if id == "ollama":
				return "Ollama ne répond pas : lancez Ollama sur ce PC"
			return "service injoignable : vérifiez votre connexion internet"
		HTTPRequest.RESULT_TIMEOUT:
			var lim: int = int(providers[id].get("timeout", 60)) if providers.has(id) else 60
			if id == "ollama":
				return "pas de réponse en %d s : le modèle local est trop lent sur ce PC (augmentez OLLAMA_TIMEOUT ou prenez un modèle plus petit)" % lim
			return "pas de réponse dans le délai (%d s)" % lim
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "erreur de connexion sécurisée (TLS)"
		_:
			return "erreur réseau (%d)" % result


## Message clair pour une erreur HTTP.
func http_message(id: String, code: int, body: String) -> String:
	var detail := api_error(body)
	var up := id.to_upper()
	match code:
		401, 403:
			return "clé refusée (%d) : vérifiez %s_API_KEY dans le .env. Réponse du service : %s" % [code, up, detail]
		402:
			return "crédit insuffisant chez ce fournisseur (402). Réponse du service : " + detail
		404:
			return "modèle « %s » introuvable ou non autorisé pour cette clé : changez %s_MODEL dans le .env. Réponse du service : %s" % [str(providers[id]["model"]), up, detail]
		400:
			return "requête refusée (400) : " + detail
	if code >= 500:
		return "le service a un problème (%d), réessayez plus tard" % code
	return "HTTP %d %s" % [code, detail]


static func api_error(body: String) -> String:
	var j := JSON.new()
	if j.parse(body) != OK:
		return body.substr(0, 140)
	var d: Variant = j.data
	if d is Array and (d as Array).size() > 0:
		d = d[0]
	if d is Dictionary and d.has("error"):
		var e: Variant = d["error"]
		if e is Dictionary and e.has("message"):
			return str(e["message"]).substr(0, 200)
		if e is String and d.has("message"):
			return str(d["message"]).substr(0, 200)
		return str(e).substr(0, 200)
	if d is Dictionary and d.has("message"):
		return str(d["message"]).substr(0, 200)
	return body.substr(0, 140)


static func _is_daily_limit(body: String) -> bool:
	var b := body.to_lower()
	for k in ["per day", "per-day", "perday", "daily", "(rpd)", "(tpd)", "free-models-per-day"]:
		if b.contains(k):
			return true
	return false


## Délai conseillé par le service (« try again in 7.5s », « retry in 41s », « 7m12s »), en secondes ; 0 si absent.
static func retry_hint(body: String) -> float:
	var re := RegEx.new()
	re.compile("(?i)(?:try again|retry) in\\s*([0-9]+(?:\\.[0-9]+)?)\\s*(ms|s|m|h)?(?:\\s*([0-9]+(?:\\.[0-9]+)?)\\s*s)?")
	var m := re.search(body)
	if m == null:
		var re2 := RegEx.new()
		re2.compile("(?i)retryDelay[^0-9]{0,8}([0-9]+(?:\\.[0-9]+)?)s")
		var m2 := re2.search(body)
		return m2.get_string(1).to_float() if m2 else 0.0
	var v: float = m.get_string(1).to_float()
	match m.get_string(2).to_lower():
		"ms":
			v /= 1000.0
		"m":
			v *= 60.0
		"h":
			v *= 3600.0
	if m.get_string(3) != "":
		v += m.get_string(3).to_float()
	return v


static func _content(body: String) -> String:
	var j := JSON.new()
	if j.parse(body) != OK or not (j.data is Dictionary):
		return ""
	var d: Dictionary = j.data
	if not d.has("choices") or not (d["choices"] is Array) or (d["choices"] as Array).is_empty():
		return ""
	var msg: Variant = d["choices"][0].get("message", {})
	if not (msg is Dictionary):
		return ""
	var c: Variant = msg.get("content")
	if c is String:
		return c
	if c is Array:
		var parts: Array[String] = []
		for part in c:
			if part is Dictionary and part.has("text"):
				parts.append(str(part["text"]))
		return "\n".join(parts)
	return ""


## Texte de « réflexion » renvoyé à part par certains modèles (gpt-oss, Qwen, DeepSeek…).
static func _reasoning(body: String) -> String:
	var j := JSON.new()
	if j.parse(body) != OK or not (j.data is Dictionary):
		return ""
	var d: Dictionary = j.data
	if not d.has("choices") or not (d["choices"] is Array) or (d["choices"] as Array).is_empty():
		return ""
	var msg: Variant = d["choices"][0].get("message", {})
	if not (msg is Dictionary):
		return ""
	for k in ["reasoning", "reasoning_content"]:
		if msg.get(k) is String:
			return msg[k]
	return ""


## Explique pourquoi une réponse n'a pas pu être lue.
func unreadable_message(id: String, body: String) -> String:
	var j := JSON.new()
	var finish := ""
	if j.parse(body) == OK and j.data is Dictionary and (j.data as Dictionary).has("choices") and j.data["choices"] is Array and not (j.data["choices"] as Array).is_empty():
		finish = str(j.data["choices"][0].get("finish_reason", ""))
	var txt := _content(body).strip_edges()
	if finish == "length":
		return "réponse coupée avant la fin : le modèle a manqué de place (augmentez %s_MAX_TOKENS dans le .env, par exemple 4000)" % id.to_upper()
	if txt == "":
		return "réponse vide (raison d'arrêt : %s). Essayez %s_REASONING=low ou un autre modèle" % [finish if finish != "" else "inconnue", id.to_upper()]
	return "réponse sans JSON lisible. Début de la réponse : « %s »" % txt.substr(0, 120).replace("\n", " ")


## Les petits modèles entourent souvent le JSON de texte, de ``` ou de <think> : on extrait l'objet.
static func extract_json(text: String) -> Dictionary:
	var t := text
	var think := RegEx.new()
	think.compile("(?s)<think>.*?</think>")
	t = think.sub(t, "", true)
	var fence := RegEx.new()
	fence.compile("(?s)```(?:json)?\\s*(\\{.*?\\})\\s*```")
	var m := fence.search(t)
	if m:
		var d0: Variant = _parse_obj(m.get_string(1))
		if d0 is Dictionary:
			return d0
	var i: int = t.find("{")
	while i >= 0:
		var depth := 0
		var in_str := false
		var esc := false
		for j in range(i, t.length()):
			var c: String = t[j]
			if in_str:
				if esc:
					esc = false
				elif c == "\\":
					esc = true
				elif c == "\"":
					in_str = false
				continue
			if c == "\"":
				in_str = true
			elif c == "{":
				depth += 1
			elif c == "}":
				depth -= 1
				if depth == 0:
					var d1: Variant = _parse_obj(t.substr(i, j - i + 1))
					if d1 is Dictionary:
						return d1
					break
		i = t.find("{", i + 1)
	return {}


static func _parse_obj(s: String) -> Variant:
	var j := JSON.new()
	if j.parse(s) != OK:
		return null
	return j.data


# ---------------------------------------------------------------------------
# TEST DE CONNEXION
# ---------------------------------------------------------------------------

## Envoie une toute petite requête et renvoie un message lisible (« ✔ … » ou « ✘ … »).
func test_provider(id: String) -> String:
	if not providers.has(id):
		return "✘ %s : fournisseur inconnu" % id
	if not has_key(id):
		return "— %s : pas de clé (%s_API_KEY vide dans le .env)" % [label(id), id.to_upper()]
	if not is_inside_tree():
		return "✘ %s : test impossible" % label(id)
	var p: Dictionary = providers[id]
	var gap: int = 60000 / int(p["rpm"]) if int(p["rpm"]) > 0 else 0
	while int(_busy[id]) > 0 or Time.get_ticks_msec() - int(_last_call[id]) < gap:
		await get_tree().create_timer(0.1).timeout
	_busy[id] = int(_busy[id]) + 1
	_last_call[id] = Time.get_ticks_msec()
	var msg := await _test_once(id)
	_busy[id] = int(_busy[id]) - 1
	return msg


func _test_once(id: String) -> String:
	var p: Dictionary = providers[id]
	var t0: int = Time.get_ticks_msec()
	var tries := 0
	while tries < 4:
		tries += 1
		var r: Dictionary = await _request(id, "Tu réponds uniquement par un objet JSON valide.", "Renvoie exactement cet objet JSON : {\"ok\": true}")
		var code: int = int(r["code"])
		if code == 400 and bool(p["use_extra"]) and not (p["extra"] as Dictionary).is_empty():
			p["use_extra"] = false
			continue
		if code == 400 and bool(p["json_mode"]):
			p["json_mode"] = false
			continue
		if not bool(r["net_ok"]):
			return "✘ %s : %s" % [label(id), str(r["error"])]
		if code == 429:
			return "✘ %s : limite atteinte (429)%s. Réponse du service : %s" % [label(id), " — quota du jour épuisé" if _is_daily_limit(str(r["body"])) else ", réessayez dans une minute", api_error(str(r["body"]))]
		if code < 200 or code >= 300:
			return "✘ %s : %s" % [label(id), http_message(id, code, str(r["body"]))]
		var ms: int = Time.get_ticks_msec() - t0
		if extract_json(_content(str(r["body"]))).is_empty() and extract_json(_reasoning(str(r["body"]))).is_empty():
			return "⚠ %s : connecté (%s), mais %s" % [label(id), str(p["model"]), unreadable_message(id, str(r["body"]))]
		return "✔ %s connecté · modèle %s · %.1f s" % [label(id), str(p["model"]), ms / 1000.0]
	return "✘ %s : le modèle refuse les options de la requête" % label(id)
