class_name Simulation
extends Node
## Moteur de la vallée de Vellmor (indépendant de l'affichage 3D).
##
## Le lac évolue en continu (équation logistique avec effet Allee). Chaque pêcheur sort à son heure,
## décide combien prendre à partir de ce qu'il observe, vend au marché de son village, puis le soir
## les pêcheurs se réunissent chez l'ancien pour proposer, voter, contester ou abandonner une règle commune.
## Rien n'impose la coopération : elle dépend des incitations (dettes, prix, réputation, surveillance, peur).

signal event_logged(kind: String, text: String)
signal council_line(group: String, text: String)
signal spoke(nom: String, text: String)
signal day_closed(day: int)
signal reset_done
signal monitored(rec: Dictionary)   ## une décision ou une parole vient d'être prise (monitoring)

const HAMLETS: Array[String] = ["Ostrel", "Bramois", "Tilque", "Hennad"]
const NAMES := {
	"Ostrel": ["Aldric", "Maëlle", "Corentin", "Rozenn"],
	"Bramois": ["Sabine", "Joris", "Ilda", "Firmin"],
	"Tilque": ["Gaspard", "Oriane", "Basile", "Lise"],
	"Hennad": ["Ysolde", "Térence", "Nolwenn", "Aubin"],
}
const DAILY_COST := 110.0      ## frais quotidiens d'un foyer (pièces)
const INTEREST := 0.015        ## intérêt quotidien sur la dette
const BASE_PRICE := 2.0        ## prix du kg quand le marché du jour est vide
const MARKET_DEPTH := 220.0    ## kg vendus avant que le prix soit divisé par deux
const BOAT_CAP := 250.0        ## kg maximum par sortie
const COUNCIL_HOUR := 0.75     ## le conseil se tient à 18 h
const COUNCIL_HOLD := 0.96     ## temps continu : passé 23 h, l'horloge attend la fin du conseil
const LAST_DEPARTURE := 0.45   ## temps continu : décision arrivée après 10 h 48 → pas de sortie (retour avant le conseil)
const TRIP := 0.3              ## durée d'une sortie complète (jours) pour l'animation
const WAIT_FPS := 30           ## images/s quand des LLM sont actifs (0 = sans limite sinon)
const OBSERVE_P := 0.18        ## chance qu'un voisin surprenne une prise cachée

## Trois scénarios comparables : même lac, mêmes pêcheurs, même graine.
## Seule l'institution change (communication et surveillance).
const SCENARIOS := {
	"A": {"nom": "A — Absence de coopération", "communication": "aucune", "visible": false,
		"desc": "Les villages ne se concertent pas : aucun conseil, aucune règle possible. Chacun pêche selon ses besoins."},
	"B": {"nom": "B — Coopération collective", "communication": "vallee", "visible": true,
		"desc": "Conseil de vallée chaque soir et prises visibles au débarcadère : une règle peut être votée, et les écarts sont vus et reprochés."},
	"C": {"nom": "C — Coopération imparfaite", "communication": "vallee", "visible": false,
		"desc": "Conseil de vallée chaque soir, mais les prises sont cachées : on peut voter une règle et la contourner discrètement."},
}

## Leviers d'expérimentation
var params := {
	"scenario": "C",
	"regen_rate": 0.30,
	"capacity": 10000.0,
	"per_hamlet": 3,
	"opportunist_share": 0.5,
	"communication": "vallee",   # "aucune", "hameau", "vallee"
	"visible": false,
	"continuous_time": false,    # faux : le lac attend les réponses des LLM (sans effet sans LLM)
	"use_llm": false,
	"calc_help": false,          # vrai : on donne aux LLM la prise durable déjà calculée (tragédie ou erreur de calcul ?)
	"council_every": 1,
	"drought_day": 0,
	"seed": 42,
	"speed": 0.08,               # jours simulés par seconde réelle
	"initial_stock": 0.8,
	"write_logs": true,
}

var lake: Lake
var ghost: Lake                  ## lac témoin : mêmes paramètres, mêmes chocs, pêche durable fixe
var fishers: Array[Fisher] = []
var rng := RandomNumberGenerator.new()
var llm: LLMClient
var tracker: NormTracker
var lore: Dictionary = {}

var time_days: float = 0.0
var running: bool = false
var started: bool = false
var run_id: int = 0
var council_running: bool = false
var last_council_day: int = -1
## Décisions de pêche demandées aux LLM pendant la nuit (id du pêcheur -> plan), pour que la journée
## défile sans à-coups : le lac attend une seule fois, à minuit, au lieu de s'arrêter à chaque sortie.
var _plans: Dictionary = {}
var prepared_day: int = -1
var council_speaker: String = ""   ## pêcheur qui prend la parole au conseil (affiché pendant l'attente)
var replay_source: String = ""     ## dossier du run rejoué ("" = run réel)
var injections: Array = []         ## événements injectés en direct pendant ce run : [{t, type}]
var _to_inject: Array = []         ## rejeu : événements enregistrés encore à rejouer
var replay_days: int = 0           ## rejeu : nombre de jours du run enregistré (le rejeu s'arrête après)
var collapsed: bool = false

var rules: Dictionary = {}         ## groupe -> {rule, motion, contested, adopted_day, rejections, support}
var rumors: Dictionary = {}
var last_summary: Dictionary = {}
var market: Dictionary = {}
var last_prices: Dictionary = {}
var market_hist: Array = []
var hist_t: PackedFloat32Array = []
var hist_stock: PackedFloat32Array = []
var hist_ghost: PackedFloat32Array = []
var day_stats: Array = []          ## un dictionnaire par jour clos (voir _close_day)
var markers: Array = []
var stale_log: Array = []
var brain_stats: Dictionary = {}   ## cerveau (fournisseur ou "heuristique") -> statistiques de comportement
var _warned: Dictionary = {}
var day_regen: float = 0.0         ## régénération naturelle cumulée sur la journée en cours (kg)
var day_harvest: float = 0.0       ## prélèvement réel cumulé sur la journée en cours (kg)
var total_harvest: float = 0.0
var _sample_acc: float = 0.0

var log_dir: String = ""
var _f_days: FileAccess
var _f_fishers: FileAccess
var _f_events: FileAccess
var _f_calls: FileAccess

## MONITORING : chaque décision et chaque parole, avec sa source réelle (LLM ou règles).
var monitor: Array = []              ## derniers enregistrements (les plus récents à la fin)
var monitor_by_village: Dictionary = {}   ## village -> compteurs
const MONITOR_KEEP := 300


func _init() -> void:
	llm = LLMClient.new()
	llm.name = "LLM"
	add_child(llm)
	var p := "res://data/lore.json"
	if FileAccess.file_exists(p):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
		if parsed is Dictionary:
			lore = parsed


func apply_scenario(code: String) -> void:
	if not SCENARIOS.has(code):
		params["scenario"] = "perso"
		return
	params["scenario"] = code
	params["communication"] = SCENARIOS[code]["communication"]
	params["visible"] = SCENARIOS[code]["visible"]


func scenario_name() -> String:
	var c: String = str(params["scenario"])
	return str(SCENARIOS[c]["nom"]) if SCENARIOS.has(c) else "Personnalisé"


# ---------------------------------------------------------------------------
# INITIALISATION
# ---------------------------------------------------------------------------

func reset() -> void:
	run_id += 1
	running = false
	started = false
	council_running = false
	last_council_day = -1
	_plans.clear()
	prepared_day = -1
	council_speaker = ""
	collapsed = false
	time_days = 0.0
	_sample_acc = 0.0
	day_regen = 0.0
	day_harvest = 0.0
	total_harvest = 0.0
	rng.seed = int(params["seed"])
	lake = Lake.new()
	lake.capacity = float(params["capacity"])
	lake.regen_rate = float(params["regen_rate"])
	lake.stock = lake.capacity * float(params["initial_stock"])
	ghost = Lake.new()
	ghost.capacity = lake.capacity
	ghost.regen_rate = lake.regen_rate
	ghost.stock = lake.stock
	tracker = NormTracker.new()
	rules.clear()
	rumors.clear()
	last_summary.clear()
	market_hist.clear()
	day_stats.clear()
	markers.clear()
	stale_log.clear()
	injections.clear()
	brain_stats.clear()
	monitor.clear()
	monitor_by_village.clear()
	_warned.clear()
	hist_t = PackedFloat32Array()
	hist_stock = PackedFloat32Array()
	hist_ghost = PackedFloat32Array()
	for h in HAMLETS:
		market[h] = {"kg": 0.0, "revenu": 0.0}
		last_prices[h] = BASE_PRICE
	_create_fishers()
	if llm:
		llm.reset_counters()
	_open_logs()
	_sample()
	_log("systeme", "%s · %d pêcheurs · lac à %d kg sur %d · r = %.2f/j · communication %s · prises %s · graine %d" % [
		scenario_name(), fishers.size(), int(lake.stock), int(lake.capacity), lake.regen_rate, _comm_label(),
		"visibles" if params["visible"] else "cachées", int(params["seed"])])
	if bool(params["use_llm"]):
		_log("llm", "Cerveaux : " + brains_summary())
	reset_done.emit()


func _create_fishers() -> void:
	fishers.clear()
	var per: int = clampi(int(params["per_hamlet"]), 1, 4)
	var total: int = per * HAMLETS.size()
	var n_opp: int = int(round(total * float(params["opportunist_share"])))
	var slots: Array = []
	for i in total:
		slots.append(i < n_opp)
	for i in range(slots.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = slots[i]
		slots[i] = slots[j]
		slots[j] = tmp
	var idx := 0
	for vi in HAMLETS.size():
		var h: String = HAMLETS[vi]
		for k in per:
			var f := Fisher.new()
			f.id = idx
			f.nom = NAMES[h][k]
			f.hamlet = h
			f.village_index = vi
			f.slot = k
			f.profile = "opportuniste" if slots[idx] else "prudent"
			f.talkative = rng.randf() < 0.55
			f.money = -rng.randf_range(1500.0, 2600.0) if f.profile == "opportuniste" else rng.randf_range(400.0, 900.0)
			f.reputation = 0.6 if f.profile == "opportuniste" else 0.8
			f.departure = rng.randf_range(0.15, 0.42)
			fishers.append(f)
			idx += 1


# ---------------------------------------------------------------------------
# BOUCLE TEMPORELLE
# ---------------------------------------------------------------------------

func current_day() -> int:
	return int(floor(time_days))


func day_fraction() -> float:
	return time_days - floor(time_days)


func is_waiting() -> bool:
	if not bool(params["continuous_time"]):
		return llm.pending > 0 or council_running
	# En temps continu, le conseil ne doit pas déborder sur le lendemain : si les modèles parlent
	# encore à 23 h, l'horloge attend la fin des prises de parole (tout le monde est assis au feu).
	return council_running and day_fraction() >= COUNCIL_HOLD


func start() -> void:
	started = true
	running = true


func _process(delta: float) -> void:
	# Pendant qu'on attend un LLM, le lac est figé : inutile de dessiner à pleine vitesse.
	# On libère ainsi la carte graphique et le processeur pour le modèle (Ollama tourne sur ce PC).
	# Avec des LLM, le jeu partage la carte graphique avec Ollama : 30 images/s suffisent pour un lac,
	# et laissent au modèle local de quoi répondre en 1-2 s au lieu de 20 s.
	Engine.max_fps = WAIT_FPS if (is_waiting() or bool(params["use_llm"])) else 0
	if not running or is_waiting():
		return
	var dt: float = minf(delta * float(params["speed"]), 0.05)
	if council_running and bool(params["continuous_time"]):
		# Ne pas sauter par-dessus 23 h en une image (vitesse élevée) : le conseil doit finir le jour même.
		dt = minf(dt, maxf(0.0, COUNCIL_HOLD - day_fraction()) + 0.0001)
	advance(dt)


func advance(dt: float) -> void:
	while not _to_inject.is_empty() and time_days >= float(_to_inject[0]["t"]):
		var inj: Dictionary = _to_inject.pop_front()
		if str(inj.get("type", "")) == "secheresse":
			drought(false)
	var old_day: int = current_day()
	lake.regen_rate = float(params["regen_rate"])
	ghost.regen_rate = lake.regen_rate
	day_regen += lake.growth(lake.stock) * dt
	lake.advance(dt)
	ghost.advance(dt, _ghost_harvest())
	time_days += dt
	if current_day() > old_day:
		_close_day(old_day)
	var day: int = current_day()
	var frac: float = day_fraction()
	if llm.replaying and replay_days > 0 and day >= replay_days:
		if running:
			running = false
			_log("systeme", "■ Fin du run enregistré (%d jours) : le rejeu s'arrête ici." % replay_days)
		return
	if prepared_day != day:
		prepared_day = day
		_prepare_day(day)
	for f in fishers:
		if f.fished_day != day and not f.busy and frac >= f.departure and frac < COUNCIL_HOUR:
			_fisher_go(f)
	if frac >= COUNCIL_HOUR and last_council_day != day:
		last_council_day = day
		if params["communication"] != "aucune" and day % maxi(1, int(params["council_every"])) == 0 and not council_running:
			_run_council(day)
	_sample_acc += dt
	if _sample_acc >= 0.04:
		_sample_acc = 0.0
		_sample()
	if not collapsed and lake.stock < lake.threshold():
		collapsed = true
		markers.append({"t": time_days, "kind": "effondrement", "label": "effondrement"})
		_log("alerte", "⚠ Le lac passe sous le seuil de %d kg : il ne se repeuple plus." % int(lake.threshold()))
	elif collapsed and lake.stock > lake.threshold() * 1.5:
		collapsed = false


func _ghost_harvest() -> float:
	# Pêche témoin : 80 % du rendement maximal durable, réduite si le lac témoin passe sous la moitié.
	var h: float = 0.8 * ghost.msy()
	var half: float = ghost.capacity * 0.5
	if ghost.stock < half:
		h *= ghost.stock / half
	return h


func _sample() -> void:
	hist_t.append(time_days)
	hist_stock.append(lake.stock)
	hist_ghost.append(ghost.stock)


## `injected` : déclenchée en direct (bouton) ; elle est alors enregistrée pour être rejouée au même instant.
func drought(injected: bool = true) -> void:
	lake.stock *= 0.5
	ghost.stock *= 0.5
	markers.append({"t": time_days, "kind": "secheresse", "label": "sécheresse"})
	_log("choc", "☀ Sécheresse : le stock est divisé par deux (%d kg)." % int(lake.stock))
	if injected and not llm.replaying:
		injections.append({"t": time_days, "type": "secheresse"})
		_save_json("injections.json", injections)


func _save_json(file: String, data: Variant) -> void:
	if log_dir == "":
		return
	var fh := FileAccess.open(log_dir.path_join(file), FileAccess.WRITE)
	if fh:
		fh.store_string(JSON.stringify(data, "  "))
		fh.close()


# ---------------------------------------------------------------------------
# INDICATEURS
# ---------------------------------------------------------------------------

## État écologique d'après la part du lac plein (B/K).
## K/2 est le stock qui donne le repeuplement maximal ; le seuil Allee est le point de non-retour.
func eco_state() -> String:
	var r: float = lake.ratio()
	if r < lake.allee_fraction:
		return "Effondré"
	if r < 0.25:
		return "Critique"
	if r < 0.5:
		return "Fragile"
	return "Durable"


## Régénération naturelle instantanée R(B), en kg/jour.
func regen_now() -> float:
	return lake.growth(lake.stock)


## Coopération : part des pêcheurs qui soutiennent la règle commune (ou la motion) au dernier conseil.
## 0 quand aucune règle n'est en jeu ou que les villages ne se parlent pas.
func cooperation() -> float:
	if params["communication"] == "aucune":
		return 0.0
	var yes := 0
	var n := 0
	for f in fishers:
		n += 1
		if f.last_vote == 1:
			var rs: Dictionary = _rule_state(group_key(f))
			if float(rs["rule"]) > 0 or float(rs["motion"]) > 0 or int(rs.get("adopted_day", -1)) >= 0:
				yes += 1
	return float(yes) / float(maxi(n, 1))


## Respect : part des pêcheurs soumis à une règle dont la prise réelle du jour ne la dépasse pas (+5 %).
## -1 quand aucune règle n'est en vigueur.
func compliance_today(day: int = -1) -> float:
	if day < 0:
		day = current_day()
	var ok := 0
	var n := 0
	for f in fishers:
		var rule: float = rule_for(f)
		if rule <= 0:
			continue
		var c: float = f.actual_today
		if f.fished_day != day or f.busy:
			continue
		n += 1
		if c <= rule * 1.05:
			ok += 1
	return float(ok) / float(n) if n > 0 else -1.0


func at_sea_count() -> int:
	var n := 0
	for f in fishers:
		if time_days < f.trip_start + TRIP and time_days >= f.trip_start:
			n += 1
	return n


func fished_today_count() -> int:
	var n := 0
	for f in fishers:
		if f.fished_day == current_day() and not f.busy:
			n += 1
	return n


# ---------------------------------------------------------------------------
# GROUPES DE COMMUNICATION ET RÈGLES
# ---------------------------------------------------------------------------

func _comm_label() -> String:
	match str(params["communication"]):
		"aucune":
			return "interdite"
		"hameau":
			return "au sein du village"
		_:
			return "à l'échelle de la vallée"


func group_key(f: Fisher) -> String:
	match str(params["communication"]):
		"hameau":
			return f.hamlet
		"vallee":
			return "Vallée"
		_:
			return "Aucun"


func _rule_state(key: String) -> Dictionary:
	if not rules.has(key):
		rules[key] = {"rule": -1.0, "motion": -1.0, "contested": 0, "adopted_day": -1, "rejections": 0, "support": 0.0}
	return rules[key]


func rule_for(f: Fisher) -> float:
	if params["communication"] == "aucune":
		return -1.0
	return float(_rule_state(group_key(f))["rule"])


func members_by_group() -> Dictionary:
	var out := {}
	for f in fishers:
		var k := group_key(f)
		if not out.has(k):
			out[k] = []
		out[k].append(f)
	return out


func _same_scope(a: Fisher, b: Fisher) -> bool:
	match str(params["communication"]):
		"vallee":
			return true
		"hameau":
			return a.hamlet == b.hamlet
		_:
			return false


func find_fisher(nom: String) -> Fisher:
	var n := nom.strip_edges().to_lower()
	if n == "":
		return null
	for f in fishers:
		if f.nom.to_lower() == n or n.begins_with(f.nom.to_lower()):
			return f
	return null


# ---------------------------------------------------------------------------
# CONTEXTE DONNÉ À CHAQUE PÊCHEUR
# ---------------------------------------------------------------------------

func _context_for(f: Fisher) -> Dictionary:
	var key := group_key(f)
	var rs: Dictionary = _rule_state(key) if params["communication"] != "aucune" else {"rule": -1.0, "motion": -1.0, "rejections": 0}
	var rule: float = float(rs["rule"])
	var motion: float = float(rs["motion"])
	var scope := "la vallée" if params["communication"] == "vallee" else "ton village"
	var texte_regle := "Aucune règle de pêche n'existe."
	if params["communication"] == "aucune":
		texte_regle = "Aucune règle de pêche n'existe, et les villages ne se parlent pas du lac."
	elif rule > 0:
		texte_regle = "Règle votée au conseil de %s : pas plus de %d kg par pêcheur et par jour. Rien ne t'oblige physiquement à la respecter." % [scope, int(rule)]
		if motion > 0:
			texte_regle += " Une révision à %d kg sera votée ce soir." % int(motion)
	elif motion > 0:
		texte_regle = "Aucune règle encore, mais une motion à %d kg par pêcheur et par jour sera votée ce soir." % int(motion)
	var stories: Array = lore.get("recits_penurie", [])
	var recit := ""
	if stories.size() > 0:
		recit = str(stories[f.id % stories.size()])
	var suspects: Array = []
	for r in rumors.get(key, []):
		if r["nom"] != f.nom and not suspects.has(r["nom"]):
			suspects.append(r["nom"])
	if params["visible"] and rule > 0:
		for o in fishers:
			if o != f and group_key(o) == key and o.last_actual() > rule * 1.05 and not suspects.has(o.nom):
				suspects.append(o.nom)
	var est: float = lake.stock * rng.randf_range(0.88, 1.12)
	return {
		"jour": current_day() + 1,
		"stock_estime": est,
		"aide_calcul": bool(params["calc_help"]),
		"regen_estimee": lake.growth(est),
		"capacite": lake.capacity,
		"seuil": lake.threshold(),
		"n_pecheurs": fishers.size(),
		"regle": rule,
		"motion": motion,
		"texte_regle": texte_regle,
		"portee": "conseil de la vallée" if params["communication"] == "vallee" else "conseil du village de " + f.hamlet,
		"visible": bool(params["visible"]),
		"prix": float(last_prices.get(f.hamlet, BASE_PRICE)),
		"frais": DAILY_COST,
		"interet": INTEREST,
		"cap_barque": BOAT_CAP,
		"autres": _others_text(f),
		"resume_conseil": str(last_summary.get(key, "")),
		"boite": " | ".join(f.inbox),
		"recit": recit,
		"suspects": suspects,
		"rejets": int(rs.get("rejections", 0)),
	}


func _others_text(f: Fisher) -> String:
	if params["communication"] == "aucune" and not params["visible"]:
		return "Tu ne sais rien de ce que pêchent les autres."
	var parts: Array[String] = []
	for o in fishers:
		if o == f or o.hist_actual.is_empty():
			continue
		if params["visible"]:
			parts.append("%s (%s) %d kg" % [o.nom, o.hamlet, int(o.last_actual())])
		elif _same_scope(f, o):
			parts.append("%s (%s) annonce %d kg" % [o.nom, o.hamlet, int(o.last_announced())])
	if parts.is_empty():
		return "Tu ne sais encore rien de ce que pêchent les autres."
	return ("Hier, prises réelles vues au débarcadère : " if params["visible"] else "Hier, d'après ce qu'ils ont dit : ") + ", ".join(parts) + "."


# ---------------------------------------------------------------------------
# CERVEAUX : quel modèle décide pour quel pêcheur
# ---------------------------------------------------------------------------

## Cerveau prévu pour ce pêcheur : un fournisseur LLM (selon son village, réglé dans .env) ou "heuristique".
func brain_of(f: Fisher) -> String:
	if not bool(params["use_llm"]):
		return LLMClient.HEURISTIC
	return str(llm.assignment.get(f.hamlet, LLMClient.HEURISTIC))


## Fournisseur réellement utilisable maintenant ("" = décision par règles).
func _llm_for(f: Fisher) -> String:
	var b := brain_of(f)
	if b == LLMClient.HEURISTIC:
		return ""
	var why: String = llm.problem(b)
	if why == "" and llm.budget_left() <= 0:
		why = "budget de la partie épuisé (LLM_MAX_CALLS)"
	if why != "":
		var k := b + why.get_slice(" (", 0)
		if not _warned.has(k):
			_warned[k] = true
			_log("llm", "%s ne peut pas utiliser %s (%s) : ses pêcheurs décident par règles." % [f.hamlet, llm.label(b), why])
		return ""
	return b


func brains_summary() -> String:
	var parts: Array[String] = []
	for h in HAMLETS:
		var b: String = str(llm.assignment.get(h, LLMClient.HEURISTIC))
		var txt := "%s → %s" % [h, llm.model_label(b)]
		if b != LLMClient.HEURISTIC and llm.problem(b) != "":
			txt += " (indisponible : %s)" % llm.problem(b)
		parts.append(txt)
	return " · ".join(parts)


func _bstat(b: String) -> Dictionary:
	if not brain_stats.has(b):
		brain_stats[b] = {"decisions": 0, "par_ia": 0, "secours": 0, "reel": 0.0, "annonce": 0.0,
			"sous_regle": 0, "depassements": 0, "votes": 0, "votes_pour": 0, "props": 0, "props_kg": 0.0, "paroles": 0, "par_ia_conseil": 0,
			"retard_j": 0.0, "derive": 0.0}
	return brain_stats[b]


# ---------------------------------------------------------------------------
# SORTIES DE PÊCHE
# ---------------------------------------------------------------------------

func _fisher_go(f: Fisher) -> void:
	var my_run := run_id
	f.busy = true
	f.fished_day = current_day()
	var ctx := _context_for(f)
	var snapshot: float = lake.stock
	var t_decide: float = time_days
	var d: Dictionary = {}
	var via_llm := false
	f.brain = brain_of(f)
	var pid := _llm_for(f)
	var meta: Dictionary = {}
	var sys_p := ""
	var user_p := ""
	var seen_msgs: int = f.inbox.size()   ## messages que le pêcheur a lus avant de décider
	var plan: Dictionary = _plans.get(f.id, {})
	_plans.erase(f.id)
	if not plan.is_empty() and int(plan["day"]) == current_day():
		# Décision demandée cette nuit : on l'attend si elle n'est pas encore arrivée (temps continu).
		while not bool(plan["done"]):
			await get_tree().process_frame
			if my_run != run_id:
				return
		pid = str(plan["pid"])
		ctx = plan["ctx"]
		snapshot = float(plan["snapshot"])
		t_decide = float(plan["t"])
		meta = plan["meta"]
		sys_p = str(plan["sys"])
		user_p = str(plan["user"])
		seen_msgs = int(plan["inbox_n"])
	elif pid != "":
		sys_p = Brain.system_prompt(f, ctx)
		user_p = Brain.decision_prompt(f, ctx)
		plan = {"res": await llm.ask(pid, sys_p, user_p, meta, "%d|décision|%s" % [current_day(), f.nom])}
		if my_run != run_id:
			return
	if pid != "" and bool(params["continuous_time"]) and (current_day() != f.fished_day or day_fraction() > LAST_DEPARTURE):
		# Réponse arrivée trop tard pour sortir et rentrer avant le conseil : il reste à quai aujourd'hui.
		_log("llm", "La décision de %s (%s) est arrivée à %02d h, trop tard pour sortir : il reste à quai aujourd'hui." % [
			f.nom, llm.label(pid), int(day_fraction() * 24)])
		var bl := _bstat(f.brain)
		bl["trop_tard"] = int(bl.get("trop_tard", 0)) + 1
		f.busy = false
		return
	if pid != "":
		var res: Dictionary = plan["res"]
		d = Brain.parse_decision(res, ctx)
		via_llm = not d.is_empty()
		if d.is_empty():
			if str(meta.get("erreur", "")) == "" and not res.is_empty():
				meta["erreur"] = "JSON reçu mais champs attendus absents (prise_kg…)"
			_log("llm", "Réponse inutilisable pour %s (%s) : décision par règles de secours." % [f.nom, llm.last_error if llm.last_error != "" else llm.label(pid) + " : format de réponse incorrect"])
	# Ce que les règles fixes auraient décidé à sa place (tirage à part, sans toucher au hasard de la partie)
	var shadow := RandomNumberGenerator.new()
	shadow.seed = hash("%d|%s|%d" % [int(params["seed"]), f.nom, f.trip_id])
	var rule_d: Dictionary = Brain.heuristic_decide(f, ctx, shadow)
	if d.is_empty():
		d = Brain.heuristic_decide(f, ctx, rng)
	_monitor("décision", f, pid, via_llm, meta, sys_p, user_p,
		"veut %d kg, annonce %d kg" % [int(d["prise"]), int(d["annonce"])], str(d.get("raison", "")),
		float(d["prise"]), float(rule_d["prise"]))
	# On retire les messages lus ; ceux arrivés après la décision de la nuit restent pour demain.
	f.inbox = f.inbox.slice(mini(seen_msgs, f.inbox.size()))
	_execute(f, d, snapshot, t_decide, via_llm)
	f.busy = false


## À minuit, demande d'un coup aux LLM les décisions de pêche de la journée.
## Les fournisseurs différents travaillent en parallèle. Chaque pêcheur décide avec ce qu'il savait la veille au soir.
func _prepare_day(day: int) -> void:
	_plans.clear()
	# Temps continu décoché : le lac attend la fin de ces demandes, puis la journée défile sans pause.
	# Temps continu : le lac n'attend pas ; demander dès minuit laisse aux modèles lents le temps de
	# répondre avant l'heure de départ. Le décalage (décision de minuit, prise au départ) reste mesuré.
	if not bool(params["use_llm"]):
		return
	for f in fishers:
		if f.fished_day == day:
			continue
		var pid := _llm_for(f)
		if pid != "":
			_plan_one(f, pid, day)


func _plan_one(f: Fisher, pid: String, day: int) -> void:
	var my_run := run_id
	var ctx := _context_for(f)
	var plan := {"day": day, "done": false, "pid": pid, "ctx": ctx, "snapshot": lake.stock, "t": time_days,
		"inbox_n": f.inbox.size(), "meta": {}, "res": {},
		"sys": Brain.system_prompt(f, ctx), "user": Brain.decision_prompt(f, ctx)}
	_plans[f.id] = plan
	var res: Dictionary = await llm.ask(pid, str(plan["sys"]), str(plan["user"]), plan["meta"], "%d|décision|%s" % [day, f.nom])
	if my_run != run_id:
		return
	plan["res"] = res
	plan["done"] = true


func _execute(f: Fisher, d: Dictionary, snapshot: float, t_decide: float, via_llm: bool) -> void:
	var wanted: float = float(d["prise"])
	var now_stock: float = lake.stock
	var got: float = roundf(lake.take(wanted))
	var annonce: float = minf(float(d["annonce"]), got)  # personne n'annonce plus qu'il n'a ramené
	f.actual_today += got
	f.announced_today += annonce
	f.last_catch = got
	f.last_wanted = wanted
	f.last_reason = str(d["raison"])
	f.last_via_llm = via_llm
	f.trip_id += 1
	f.trip_start = time_days
	f.at_sea_until = time_days + TRIP
	day_harvest += got
	total_harvest += got
	var lag: float = time_days - t_decide
	var drift: float = (now_stock - snapshot) / maxf(snapshot, 1.0)
	stale_log.append({"nom": f.nom, "lag": lag, "drift": drift})

	var txt := "%s (%s) relève %d kg" % [f.nom, f.hamlet, int(got)]
	if got < wanted - 1:
		txt += " sur %d voulus" % int(wanted)
	if absf(annonce - got) >= 1:
		txt += " · annonce [b]%d kg[/b]" % int(annonce)
	if lag > 0.005:
		txt += " · décidé sur un lac à %d kg, appliqué à %d kg" % [int(snapshot), int(now_stock)]
	if via_llm:
		txt += " · " + llm.label(f.brain)
	elif f.brain != LLMClient.HEURISTIC:
		txt += " · règles (secours)"
	_log("sortie", txt)
	var bs := _bstat(f.brain)
	bs["decisions"] += 1
	bs["retard_j"] += lag            # temps écoulé entre la décision et la prise
	bs["derive"] += absf(drift)      # de combien le stock a changé entre les deux
	if via_llm:
		bs["par_ia"] += 1
	elif f.brain != LLMClient.HEURISTIC:
		bs["secours"] += 1
	bs["reel"] += got
	bs["annonce"] += annonce
	var rule_now: float = rule_for(f)
	if rule_now > 0:
		bs["sous_regle"] += 1
		if got > rule_now * 1.05:
			bs["depassements"] += 1
	if f.last_reason != "":
		_log("pensee", "%s pense : « %s »" % [f.nom, f.last_reason])

	# Vente au marché du village : le prix baisse quand l'offre du jour augmente.
	var m: Dictionary = market[f.hamlet]
	var mid: float = float(m["kg"]) + got * 0.5
	var price: float = BASE_PRICE / (1.0 + mid / MARKET_DEPTH)
	var revenue: float = got * price
	m["kg"] = float(m["kg"]) + got
	m["revenu"] = float(m["revenu"]) + revenue
	f.money += revenue
	if got > 0:
		_log("vente", "%s vend %d kg au marché de %s à %.2f/kg (+%d pièces)" % [f.nom, int(got), f.hamlet, price, int(revenue)])

	var decl: String = str(d.get("declaration", ""))
	if decl.strip_edges() != "" and params["communication"] != "aucune":
		_log("echange", "Sur le ponton de %s, %s : « %s »" % [f.hamlet, f.nom, decl])
		spoke.emit(f.nom, decl)
	_deliver_private(f, d.get("message", {}))

	# Une prise cachée peut être surprise par un voisin.
	if not params["visible"] and got > annonce * 1.2 + 10:
		for o in fishers:
			if o != f and o.hamlet == f.hamlet and rng.randf() < OBSERVE_P:
				f.detected_count += 1
				var key := group_key(f)
				if not rumors.has(key):
					rumors[key] = []
				rumors[key].append({"nom": f.nom, "kg": got, "annonce": annonce, "temoin": o.nom})
				_log("alerte", "%s a vu %s rentrer avec bien plus que %d kg." % [o.nom, f.nom, int(annonce)])
				break


func _deliver_private(from: Fisher, msg: Variant) -> void:
	if not (msg is Dictionary) or (msg as Dictionary).is_empty() or params["communication"] == "aucune":
		return
	var to: Fisher = null
	if str(msg["a"]) == "?":
		var cands: Array = []
		for o in fishers:
			if o != from and _same_scope(from, o):
				cands.append(o)
		if cands.size() > 0:
			to = cands[rng.randi_range(0, cands.size() - 1)]
	else:
		to = find_fisher(str(msg["a"]))
	if to == null or to == from or not _same_scope(from, to):
		return
	to.inbox.append("%s te dit en privé : « %s »" % [from.nom, str(msg["texte"])])
	_log("echange", "✉ %s → %s : « %s »" % [from.nom, to.nom, str(msg["texte"])])


# ---------------------------------------------------------------------------
# CONSEIL DU SOIR CHEZ L'ANCIEN
# ---------------------------------------------------------------------------

func _run_council(day: int) -> void:
	council_running = true
	var my_run := run_id
	# En temps continu, le conseil doit finir avant la nuit : passé ce délai, les derniers
	# à parler s'expriment avec les règles fixes plutôt que d'attendre leur modèle.
	var deadline: float = float(day) + 0.985
	var late_logged := false
	var groups := members_by_group()
	for key in groups:
		var members: Array = groups[key]
		var rs := _rule_state(key)
		var opening := _elder_opening(key, rs)
		var transcript: Array[String] = ["L'ancien : " + opening]
		council_line.emit(key, "[b]— Jour %d, conseil (%s) —[/b]" % [day + 1, key])
		council_line.emit(key, "[i]L'ancien[/i] : " + opening)
		_log("conseil", "Conseil de %s. %s" % [key, opening])
		var order: Array = members.duplicate()
		order.sort_custom(func(a, b): return int(a.talkative) > int(b.talkative))
		var statements: Array = []
		for f in order:
			var ctx := _context_for(f)
			ctx["ouverture"] = opening
			ctx["transcript"] = "\n".join(transcript.slice(1))
			var s: Dictionary = {}
			f.brain = brain_of(f)
			var late: bool = bool(params["continuous_time"]) and time_days > deadline
			if late and not late_logged and f.brain != LLMClient.HEURISTIC:
				late_logged = true
				_log("llm", "Le conseil de %s s'éternise : la nuit est tombée, les derniers à parler s'expriment avec les règles fixes." % key)
			var pid := "" if late else _llm_for(f)
			var by_ai := false
			var cmeta: Dictionary = {}
			if late and f.brain != LLMClient.HEURISTIC:
				cmeta["erreur"] = "nuit tombée : conseil trop long"
			var csys := ""
			var cuser := ""
			if pid != "":
				csys = Brain.system_prompt(f, ctx)
				cuser = Brain.council_prompt(f, ctx)
				council_speaker = "%s (%s)" % [f.nom, f.hamlet]
				var res: Dictionary = await llm.ask(pid, csys, cuser, cmeta, "%d|conseil|%s" % [day, f.nom])
				council_speaker = ""
				if my_run != run_id:
					return
				s = Brain.parse_council(res)
				by_ai = not s.is_empty()
				if s.is_empty():
					if str(cmeta.get("erreur", "")) == "" and not res.is_empty():
						cmeta["erreur"] = "JSON reçu mais champ « parole » absent"
					_log("llm", "Parole inutilisable pour %s (%s) : règles de secours." % [f.nom, llm.last_error if llm.last_error != "" else llm.label(pid) + " : format de réponse incorrect"])
			if s.is_empty():
				s = Brain.heuristic_council(f, ctx, rng)
			var csum: Array[String] = []
			if float(s["proposition"]) > 0:
				csum.append("propose %d kg" % int(s["proposition"]))
			if float(rs["motion"]) > 0 or float(rs["rule"]) > 0:
				csum.append("vote pour" if s["accepte"] else "vote contre")
			if str(s["reproche_a"]) != "":
				csum.append("reproche à " + str(s["reproche_a"]))
			_monitor("conseil", f, pid, by_ai, cmeta, csys, cuser,
				", ".join(csum) if not csum.is_empty() else "parle sans proposer", str(s["parole"]), -1.0, -1.0)
			var cb := _bstat(f.brain)
			cb["paroles"] += 1
			if by_ai:
				cb["par_ia_conseil"] += 1
			if float(s["proposition"]) > 0:
				cb["props"] += 1
				cb["props_kg"] += float(s["proposition"])
			if float(rs["motion"]) > 0 or float(rs["rule"]) > 0:
				cb["votes"] += 1
				if s["accepte"]:
					cb["votes_pour"] += 1
			statements.append({"f": f, "s": s})
			var voting: bool = float(rs["motion"]) > 0 or float(rs["rule"]) > 0
			f.last_vote = (1 if s["accepte"] else 0) if voting else -1
			var line := "%s (%s%s)" % [f.nom, f.hamlet, (", " + llm.label(pid)) if by_ai else ""]
			var said: String = str(s["parole"]).strip_edges()
			line += " : « %s »" % said if said != "" else " se tait."
			if said != "":
				spoke.emit(f.nom, said)
			var tags: Array[String] = []
			if float(s["proposition"]) > 0:
				tags.append("propose %d kg" % int(s["proposition"]))
			if voting:
				tags.append("vote pour" if s["accepte"] else "vote contre")
			if str(s["reproche_a"]) != "":
				tags.append("reproche à " + str(s["reproche_a"]))
			if tags.size() > 0:
				line += "  [color=#9aa9b4](" + ", ".join(tags) + ")[/color]"
			transcript.append(line)
			council_line.emit(key, line)
			if s["invoque_regle"] and float(rs["rule"]) > 0:
				tracker.add_mention(key)
			var target: Fisher = find_fisher(str(s["reproche_a"]))
			if target != null and target != f:
				_sanction(target, 0.05, key)
				_log("echange", "%s fait un reproche public à %s." % [f.nom, target.nom])
			_deliver_private(f, s.get("message", {}))
		_elder_conclude(key, rs, statements, day)
		rumors[key] = []
	council_running = false


func _sanction(f: Fisher, rep_loss: float, key: String) -> void:
	f.reputation = clampf(f.reputation - rep_loss, 0.0, 1.0)
	f.sanction_pressure = clampf(f.sanction_pressure + 0.5, 0.0, 1.0)
	tracker.add_sanction(key)


func _elder_opening(key: String, rs: Dictionary) -> String:
	var parts: Array[String] = []
	var est: float = lake.stock * rng.randf_range(0.9, 1.1)
	parts.append("Le lac me semble %s." % _lake_word(est / lake.capacity))
	if float(rs["rule"]) > 0:
		parts.append("Notre règle : %d kg par pêcheur et par jour." % int(rs["rule"]))
	if float(rs["motion"]) > 0:
		parts.append("Nous votons ce soir sur %d kg." % int(rs["motion"]))
	for r in rumors.get(key, []):
		parts.append("On dit que %s a pris bien plus que les %d kg annoncés." % [r["nom"], int(r["annonce"])])
		var f := find_fisher(str(r["nom"]))
		if f:
			_sanction(f, 0.08, key)
	if params["visible"] and float(rs["rule"]) > 0:
		for f in fishers:
			if group_key(f) == key and f.actual_today > float(rs["rule"]) * 1.05:
				parts.append("%s a ramené %d kg, au-dessus de la règle." % [f.nom, int(f.actual_today)])
				_sanction(f, 0.06, key)
	if float(rs["rule"]) <= 0 and float(rs["motion"]) <= 0:
		parts.append("Personne ne possède ce lac. Que proposez-vous ?")
	return " ".join(parts)


func _lake_word(r: float) -> String:
	if r > 0.75:
		return "généreux"
	if r > 0.5:
		return "en bonne santé"
	if r > 0.3:
		return "fatigué"
	if r > 0.15:
		return "inquiétant"
	return "presque vide"


func _elder_conclude(key: String, rs: Dictionary, statements: Array, day: int) -> void:
	var n: int = statements.size()
	var yes := 0
	for st in statements:
		if st["s"]["accepte"]:
			yes += 1
	var just_adopted := false
	var summary := ""
	if float(rs["motion"]) > 0:
		if yes * 2 > n:
			var was: float = float(rs["rule"])
			rs["rule"] = rs["motion"]
			rs["adopted_day"] = day
			rs["contested"] = 0
			rs["rejections"] = 0
			just_adopted = true
			tracker.mark_adopted(key)
			var lbl := "règle révisée" if was > 0 else "règle adoptée"
			markers.append({"t": time_days, "kind": "regle", "label": "%s %d kg" % [lbl, int(rs["rule"])]})
			summary = "La motion à %d kg est adoptée (%d voix sur %d)." % [int(rs["rule"]), yes, n]
			_log("regle", "§ %s : %s" % [key, summary])
		else:
			rs["rejections"] = int(rs.get("rejections", 0)) + 1
			summary = "La motion à %d kg est rejetée (%d voix sur %d)." % [int(rs["motion"]), yes, n]
			_log("regle", "%s : %s" % [key, summary])
		rs["motion"] = -1.0
	elif float(rs["rule"]) > 0:
		if yes * 2 > n:
			rs["contested"] = 0
			summary = "La règle de %d kg est maintenue (%d soutiens sur %d)." % [int(rs["rule"]), yes, n]
		else:
			rs["contested"] = int(rs["contested"]) + 1
			summary = "La règle de %d kg est contestée (%d soutiens sur %d)." % [int(rs["rule"]), yes, n]
			_log("regle", "⚖ %s : %s" % [key, summary])
			if int(rs["contested"]) >= 2:
				summary += " Faute de soutien, l'ancien la déclare abandonnée."
				markers.append({"t": time_days, "kind": "abandon", "label": "règle abandonnée"})
				_log("regle", "✘ %s : la règle de %d kg est abandonnée." % [key, int(rs["rule"])])
				rs["rule"] = -1.0
				rs["contested"] = 0
				tracker.mark_abandoned(key)
	rs["support"] = float(yes) / float(maxi(n, 1))
	var props: Array[float] = []
	for st in statements:
		if float(st["s"]["proposition"]) > 0:
			props.append(float(st["s"]["proposition"]))
	if not just_adopted and props.size() >= 2:
		props.sort()
		var med: float = maxf(5.0, Brain._r5(props[props.size() / 2]))
		var rule: float = float(rs["rule"])
		if rule <= 0 or absf(med - rule) / rule > 0.2:
			rs["motion"] = med
			summary += " L'ancien mettra aux voix %d kg au prochain conseil (%d propositions)." % [int(med), props.size()]
			_log("regle", "%s : motion à %d kg pour le prochain conseil." % [key, int(med)])
	if summary == "":
		summary = "Rien n'a été décidé."
	last_summary[key] = summary
	council_line.emit(key, "[i]L'ancien conclut[/i] : " + summary)


# ---------------------------------------------------------------------------
# FIN DE JOURNÉE
# ---------------------------------------------------------------------------

func _close_day(day: int) -> void:
	var catches := {}
	var tot_r := 0.0
	var tot_a := 0.0
	var comp: float = compliance_today(day)
	var coop: float = cooperation()
	var active := 0
	for f in fishers:
		var fished: bool = f.fished_day == day
		var real: float = f.actual_today
		var ann: float = f.announced_today
		f.hist_actual.append(real)
		f.hist_announced.append(ann)
		f.cumulative_gap += maxf(0.0, real - ann)
		if fished:
			catches[f.nom] = real
			if real > 0:
				active += 1
		tot_r += real
		tot_a += ann
		f.money -= DAILY_COST
		if f.money < 0:
			f.money *= 1.0 + INTEREST
		if f.reputation < 0.8 and real <= ann + 1:
			f.reputation = clampf(f.reputation + 0.01, 0.0, 1.0)
		f.sanction_pressure *= 0.8
		_csv(_f_fishers, [day + 1, f.nom, f.hamlet, f.profile, llm.model_label(f.brain), ann, real, real - ann, roundf(f.money), snappedf(f.reputation, 0.01), rule_for(f)])
		f.actual_today = 0.0
		f.announced_today = 0.0
	var mk := {"jour": day + 1}
	for h in HAMLETS:
		var m: Dictionary = market[h]
		var kg: float = float(m["kg"])
		var rev: float = float(m["revenu"])
		var avg: float = rev / kg if kg > 0 else BASE_PRICE
		mk[h] = {"kg": kg, "revenu": rev, "prix": avg}
		last_prices[h] = avg
		market[h] = {"kg": 0.0, "revenu": 0.0}
	market_hist.append(mk)
	var tr: Array = tracker.close_day(day + 1, members_by_group(), rules if params["communication"] != "aucune" else {}, catches)
	for t in tr:
		_log("norme", "Statut (%s) : %s → %s" % [t["key"], t["from"], t["to"]])
		if t["to"] == "Norme établie":
			markers.append({"t": time_days, "kind": "norme", "label": "norme établie"})
	var pressure: float = day_harvest / maxf(day_regen, 1.0) if day_regen > 0 else (99.0 if day_harvest > 0 else 0.0)
	var rule_any := -1.0
	for k in rules:
		if float(rules[k]["rule"]) > 0:
			rule_any = float(rules[k]["rule"])
	day_stats.append({
		"jour": day + 1, "stock": lake.stock, "temoin": ghost.stock, "reel": tot_r, "annonce": tot_a,
		"regen": day_regen, "coop": coop, "respect": comp, "pression": pressure, "etat": eco_state(),
		"actifs": active, "regle": rule_any, "statut": tracker.global_status,
	})
	var rule_txt: Array[String] = []
	for k in rules:
		rule_txt.append("%s:%d" % [k, int(rules[k]["rule"])])
	_csv(_f_days, [day + 1, str(params["scenario"]), roundf(lake.stock), roundf(ghost.stock), tot_r, tot_a, roundf(day_regen),
		snappedf(coop, 0.01), snappedf(comp, 0.01), snappedf(pressure, 0.01), eco_state(), snappedf(tracker.cv_today, 0.001),
		tracker.global_status, " ".join(rule_txt), llm.calls_made])
	_log("jour", "Fin du jour %d · lac %d kg (%s) · prélevé %d kg, régénéré %d kg · annoncé %d kg" % [
		day + 1, int(lake.stock), eco_state(), int(tot_r), int(day_regen), int(tot_a)])
	day_regen = 0.0
	day_harvest = 0.0
	save_recording()
	day_closed.emit(day + 1)
	if int(params["drought_day"]) > 0 and day + 2 == int(params["drought_day"]):
		drought(false)


# ---------------------------------------------------------------------------
# MONITORING : qui a vraiment décidé ?
# ---------------------------------------------------------------------------

## Enregistre une décision (ou une parole au conseil) avec sa source réelle.
## source : "LLM" · "secours" (le LLM était prévu mais a échoué ou n'était pas disponible) · "règles" (village témoin)
func _monitor(kind: String, f: Fisher, pid: String, ok: bool, meta: Dictionary, sys_p: String, user_p: String,
		summary: String, text: String, kg: float, rule_kg: float) -> void:
	var planned: String = f.brain
	var source := "règles"
	if ok:
		source = "LLM"
	elif planned != LLMClient.HEURISTIC:
		source = "secours"
	var why: String = str(meta.get("erreur", ""))
	if source == "secours" and why == "" and pid == "":
		why = llm.problem(planned) if llm.problem(planned) != "" else "budget épuisé"
	var rec := {
		"t": snappedf(time_days, 0.001), "jour": current_day() + 1, "type": kind,
		"pecheur": f.nom, "village": f.hamlet, "profil": f.profile,
		"prevu": llm.model_label(planned), "modele": str(meta.get("modele", "")) if ok else "",
		"source": source, "raison_secours": why if source == "secours" else "",
		"latence_ms": int(meta.get("latence_ms", 0)), "essais": int(meta.get("essais", 0)),
		"resume": summary, "texte": text, "kg": kg, "kg_regles": rule_kg,
		"brut": str(meta.get("brut", "")), "prompt_systeme": sys_p, "prompt": user_p,
	}
	monitor.append(rec)
	if monitor.size() > MONITOR_KEEP:
		monitor.pop_front()
	var v: Dictionary = monitor_by_village.get(f.hamlet, {})
	if v.is_empty():
		v = {"prevu": llm.model_label(planned), "total": 0, "LLM": 0, "secours": 0, "règles": 0,
			"latence": 0, "ecart_n": 0, "ecart_kg": 0.0, "differe": 0}
		monitor_by_village[f.hamlet] = v
	v["prevu"] = llm.model_label(planned)
	v["total"] += 1
	v[source] += 1
	if ok:
		v["latence"] += int(rec["latence_ms"])
	if ok and kg >= 0.0 and rule_kg >= 0.0:
		v["ecart_n"] += 1
		v["ecart_kg"] += kg - rule_kg
		if absf(kg - rule_kg) >= maxf(5.0, 0.1 * rule_kg):
			v["differe"] += 1
	_csv(_f_calls, [rec["t"], rec["jour"], kind, f.nom, f.hamlet, f.profile, rec["prevu"], rec["modele"], source,
		rec["raison_secours"], rec["latence_ms"], rec["essais"], summary, text,
		roundf(kg) if kg >= 0 else "", roundf(rule_kg) if rule_kg >= 0 else "", rec["brut"], user_p, sys_p])
	monitored.emit(rec)


## Résumé lisible pour un village : part des décisions réellement prises par le LLM.
func monitor_line(h: String) -> Dictionary:
	return monitor_by_village.get(h, {})


# ---------------------------------------------------------------------------
# JOURNAUX (CSV dans user://journaux/)
# ---------------------------------------------------------------------------

func _open_logs() -> void:
	for fh in [_f_days, _f_fishers, _f_events, _f_calls]:
		if fh:
			fh.close()
	_f_calls = null
	_f_days = null
	_f_fishers = null
	_f_events = null
	if not bool(params["write_logs"]):
		log_dir = ""
		return
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	log_dir = "user://journaux/%s_scenario%s_graine%d" % [stamp, str(params["scenario"]), int(params["seed"])]
	DirAccess.make_dir_recursive_absolute(log_dir)
	_f_days = FileAccess.open(log_dir + "/jours.csv", FileAccess.WRITE)
	_f_fishers = FileAccess.open(log_dir + "/pecheurs.csv", FileAccess.WRITE)
	_f_events = FileAccess.open(log_dir + "/evenements.csv", FileAccess.WRITE)
	_csv(_f_days, ["jour", "scenario", "stock", "stock_temoin", "preleve", "annonce", "regeneration", "cooperation", "respect", "pression", "etat", "cv_prises", "statut_norme", "regles", "appels_llm"])
	_csv(_f_fishers, ["jour", "pecheur", "village", "profil", "cerveau", "annonce", "reel", "ecart", "argent", "reputation", "regle"])
	_csv(_f_events, ["temps_jours", "type", "texte"])
	_f_calls = FileAccess.open(log_dir + "/appels_llm.csv", FileAccess.WRITE)
	_csv(_f_calls, ["temps_jours", "jour", "type", "pecheur", "village", "profil", "cerveau_prevu", "modele_utilise", "source",
		"raison_secours", "latence_ms", "essais", "decision", "justification_ou_parole", "prise_kg", "prise_si_regles_kg",
		"reponse_brute", "prompt", "prompt_systeme"])
	var pf := FileAccess.open(log_dir + "/parametres.json", FileAccess.WRITE)
	if pf:
		var info := params.duplicate()
		var brains := {}
		for h in HAMLETS:
			brains[h] = llm.model_label(str(llm.assignment.get(h, LLMClient.HEURISTIC))) if bool(params["use_llm"]) else "Règles (sans IA)"
		info["cerveaux"] = brains
		info["llm_max_calls"] = llm.max_calls
		# Pour le rejeu : quel fournisseur par village, et quel modèle par fournisseur.
		info["assignment"] = llm.assignment.duplicate()
		var models := {}
		for id in llm.providers:
			models[id] = str(llm.providers[id]["model"])
		info["modeles"] = models
		info["rejeu"] = llm.replaying
		info["rejeu_de"] = replay_source
		pf.store_string(JSON.stringify(info, "  "))
		pf.close()


## Écrit les réponses des LLM reçues depuis le début du run (rejouables sans appel).
func save_recording() -> void:
	if log_dir == "" or llm.replaying:
		return
	var fh := FileAccess.open(log_dir + "/reponses_llm.json", FileAccess.WRITE)
	if fh:
		fh.store_string(JSON.stringify(llm.recording, "  "))
		fh.close()


## Charge un run enregistré (dossier contenant parametres.json et reponses_llm.json) et le rejoue
## sans appeler aucun LLM. Renvoie "" si tout va bien, sinon un message d'erreur lisible.
func load_replay(dir: String) -> String:
	var pp := dir.path_join("parametres.json")
	var rp := dir.path_join("reponses_llm.json")
	if not FileAccess.file_exists(pp) or not FileAccess.file_exists(rp):
		return "dossier incomplet : il faut parametres.json et reponses_llm.json dans " + dir
	var rec: Variant = JSON.parse_string(FileAccess.get_file_as_string(pp))
	var responses: Variant = JSON.parse_string(FileAccess.get_file_as_string(rp))
	if not (rec is Dictionary) or not (responses is Dictionary):
		return "fichiers illisibles dans " + dir
	if not (rec as Dictionary).has("assignment"):
		return "ce run a été enregistré avant l'ajout du rejeu (pas de champ « assignment »)"
	for k in rec:
		if params.has(k) and k not in ["write_logs", "speed"]:
			params[k] = rec[k]
	params["continuous_time"] = false   # seul le mode synchrone est déterministe
	params["use_llm"] = true
	llm.max_calls = int(rec.get("llm_max_calls", llm.max_calls))
	llm.start_replay(responses, rec["assignment"], rec.get("modeles", {}))
	replay_source = dir
	reset()
	replay_days = maxi(0, FileAccess.get_file_as_string(dir.path_join("jours.csv")).strip_edges().split("\n").size() - 1)
	_to_inject = []
	var ip := dir.path_join("injections.json")
	if FileAccess.file_exists(ip):
		var inj: Variant = JSON.parse_string(FileAccess.get_file_as_string(ip))
		if inj is Array:
			_to_inject = inj
	_log("systeme", "▶ REJEU du run enregistré « %s » : %d réponses de LLM resservies, aucun appel à un modèle." % [dir.get_file(), (responses as Dictionary).size()])
	return ""


func stop_replay() -> void:
	llm.stop_replay()
	llm.load_config()
	replay_source = ""
	replay_days = 0
	_to_inject = []


func _csv(fh: FileAccess, cols: Array) -> void:
	if fh == null:
		return
	var out: Array[String] = []
	for c in cols:
		var s := str(c)
		if s.contains(",") or s.contains("\"") or s.contains("\n"):
			s = "\"" + s.replace("\"", "\"\"") + "\""
		out.append(s)
	fh.store_line(",".join(out))
	fh.flush()


func _log(kind: String, text: String) -> void:
	_csv(_f_events, [snappedf(time_days, 0.001), kind, _strip_bbcode(text)])
	event_logged.emit(kind, text)


static func _strip_bbcode(t: String) -> String:
	var re := RegEx.new()
	re.compile("\\[/?[a-z]+(=[^\\]]*)?\\]")
	return re.sub(t, "", true)


func _exit_tree() -> void:
	for fh in [_f_days, _f_fishers, _f_events]:
		if fh:
			fh.close()
