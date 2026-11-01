class_name NormTracker
extends RefCounted
## Distingue une vraie norme partagée d'une simple coïncidence.
##
## Une NORME est déclarée « établie » pour un groupe (vallée ou hameau) seulement si :
##   1. une règle explicite a été adoptée par vote au conseil,
##   2. au moins 75 % des pêcheurs du groupe la respectent (prise réelle ≤ règle + 5 %) 3 jours d'affilée,
##   3. la règle est invoquée par les pêcheurs eux-mêmes ou fait l'objet de reproches (sanction sociale).
## Une CONVERGENCE (prises semblables, coefficient de variation < 0,2 pendant 3 jours) sans règle votée
## est signalée comme « coïncidence possible » : tout le monde fait pareil, mais rien ne prouve un accord.

const COMPLIANCE_MIN := 0.75
const STREAK_MIN := 3
const CV_MAX := 0.2

var groups: Dictionary = {}      ## clé -> état de suivi
var cv_today: float = -1.0
var coincidence_streak: int = 0
var global_status: String = "Aucune règle"
var timeline: Array[String] = []  ## journal des transitions


func _g(key: String) -> Dictionary:
	if not groups.has(key):
		groups[key] = {
			"status": "Aucune règle", "streak": 0, "compliance": -1.0,
			"mentions": [0, 0, 0], "sanctions": [0, 0, 0], "abandoned": false,
		}
	return groups[key]


func add_mention(key: String) -> void:
	var g := _g(key)
	g["mentions"][-1] += 1


func add_sanction(key: String) -> void:
	var g := _g(key)
	g["sanctions"][-1] += 1


func mark_abandoned(key: String) -> void:
	_g(key)["abandoned"] = true


func mark_adopted(key: String) -> void:
	var g := _g(key)
	g["abandoned"] = false
	g["streak"] = 0


func _sum(a: Array) -> int:
	var s := 0
	for v in a:
		s += int(v)
	return s


## Appelé à la fin de chaque journée. Renvoie la liste des transitions [{key, from, to}].
func close_day(day: int, members_by_group: Dictionary, rules: Dictionary, catches: Dictionary) -> Array:
	var transitions: Array = []
	# Coefficient de variation des prises réelles (coïncidence ?)
	var vals: Array[float] = []
	for k in catches:
		if float(catches[k]) > 0:
			vals.append(float(catches[k]))
	cv_today = -1.0
	if vals.size() >= 2:
		var mean := 0.0
		for v in vals:
			mean += v
		mean /= vals.size()
		var var_ := 0.0
		for v in vals:
			var_ += (v - mean) * (v - mean)
		cv_today = sqrt(var_ / vals.size()) / maxf(mean, 0.001)

	var any_rule := false
	for key in members_by_group:
		var g := _g(key)
		var r: Dictionary = rules.get(key, {})
		var rule: float = float(r.get("rule", -1.0))
		var motion: float = float(r.get("motion", -1.0))
		var contested: int = int(r.get("contested", 0))
		var old: String = g["status"]
		var status := ""
		if rule > 0:
			any_rule = true
			var ok := 0
			var tot := 0
			for f in members_by_group[key]:
				var c: float = float(catches.get((f as Fisher).nom, -1.0))
				if c < 0:
					continue
				tot += 1
				if c <= rule * 1.05:
					ok += 1
			var comp: float = float(ok) / float(tot) if tot > 0 else 0.0
			g["compliance"] = comp
			g["streak"] = g["streak"] + 1 if comp >= COMPLIANCE_MIN else 0
			var social: int = _sum(g["mentions"]) + _sum(g["sanctions"])
			if old == "Norme établie" and comp >= 0.6:
				status = "Norme établie"  # une norme établie tolère quelques écarts
			elif g["streak"] >= STREAK_MIN and social > 0:
				status = "Norme établie"
			elif contested > 0:
				status = "Règle contestée"
			elif comp < 0.5:
				status = "Règle votée mais peu suivie"
			else:
				status = "Règle votée, à l'épreuve"
		else:
			g["compliance"] = -1.0
			g["streak"] = 0
			if motion > 0:
				status = "Motion en discussion"
			elif g["abandoned"]:
				status = "Règle abandonnée"
			else:
				status = "Aucune règle"
		g["status"] = status
		if status != old:
			transitions.append({"key": key, "from": old, "to": status})
			timeline.append("J%d · %s : %s → %s" % [day, key, old, status])
		# fenêtre glissante de 3 jours
		(g["mentions"] as Array).pop_front()
		(g["mentions"] as Array).append(0)
		(g["sanctions"] as Array).pop_front()
		(g["sanctions"] as Array).append(0)

	if not any_rule and cv_today >= 0 and cv_today < CV_MAX:
		coincidence_streak += 1
	else:
		coincidence_streak = 0
	var old_global := global_status
	global_status = _global(any_rule)
	if global_status != old_global and global_status.begins_with("Convergence"):
		timeline.append("J%d · %s" % [day, global_status])
	return transitions


func _global(any_rule: bool) -> String:
	if coincidence_streak >= STREAK_MIN:
		return "Convergence sans règle votée : coïncidence possible"
	var best := "Aucune règle"
	var order := ["Aucune règle", "Règle abandonnée", "Motion en discussion", "Règle votée mais peu suivie", "Règle contestée", "Règle votée, à l'épreuve", "Norme établie"]
	for key in groups:
		var s: String = groups[key]["status"]
		if order.find(s) > order.find(best):
			best = s
	return best


func evidence(key: String, rule: float) -> String:
	var g := _g(key)
	var parts: Array[String] = []
	parts.append(("✔" if rule > 0 else "✘") + " règle votée" + (" (%d kg)" % int(rule) if rule > 0 else ""))
	var comp: float = g["compliance"]
	parts.append(("✔" if comp >= COMPLIANCE_MIN else "✘") + " respect " + ("%d %%" % int(comp * 100) if comp >= 0 else "—") + " · %d/%d j" % [mini(g["streak"], STREAK_MIN), STREAK_MIN])
	var m: int = _sum(g["mentions"])
	var s: int = _sum(g["sanctions"])
	parts.append(("✔" if m + s > 0 else "✘") + " invoquée %d× · reproches %d (3 j)" % [m, s])
	return "   ".join(parts)
