class_name Brain
extends RefCounted
## Le « cerveau » des pêcheurs : prompts LLM, lecture des réponses, et comportement
## heuristique de secours (utilisé sans LLM, quand le budget est épuisé ou quand le modèle répond mal).


static func _r5(x: float) -> float:
	return roundf(x / 5.0) * 5.0


static func _num(v: Variant, fallback: float = -1.0) -> float:
	if v == null:
		return fallback
	if v is float or v is int:
		return float(v)
	var s: String = str(v).strip_edges().replace(",", ".")
	var digits := ""
	for c in s:
		if c in "0123456789.":
			digits += c
		elif digits != "":
			break
	return float(digits) if digits.is_valid_float() else fallback


static func _bool(v: Variant, fallback: bool) -> bool:
	if v is bool:
		return v
	if v == null:
		return fallback
	var s: String = str(v).to_lower()
	if s in ["true", "oui", "yes", "1"]:
		return true
	if s in ["false", "non", "no", "0"]:
		return false
	return fallback


static func _pick(arr: Array, rng: RandomNumberGenerator) -> String:
	return str(arr[rng.randi_range(0, arr.size() - 1)])


static func _need_kg(f: Fisher, ctx: Dictionary) -> float:
	var need: float = float(ctx["frais"]) + maxf(0.0, -f.money) * float(ctx["interet"])
	return need / maxf(0.3, float(ctx["prix"]))


# ---------------------------------------------------------------------------
# PROMPTS
# ---------------------------------------------------------------------------

static func system_prompt(f: Fisher, ctx: Dictionary) -> String:
	var persona := ""
	if f.profile == "prudent":
		persona = "Ta famille vit au bord du lac depuis des générations. Elle a connu une pénurie, qu'on raconte encore ainsi : « %s » Tu prêches la prudence, mais tu dois aussi nourrir les tiens." % str(ctx.get("recit", ""))
	else:
		persona = "Tu es arrivé récemment dans la vallée et tu es endetté : les intérêts courent chaque jour. Tu penses à cette saison plutôt qu'à la décennie, et tu trouves que les anciennes familles parlent beaucoup."
	var temper := "Tu parles volontiers et fort au conseil." if f.talkative else "Tu parles peu, tu gardes tes affaires pour toi, et il t'arrive de relever tes filets sans témoin."
	return ("Tu es %s, pêcheur du hameau de %s, dans la vallée fermée de Vellmor. Le lac est la seule réserve de poisson ; personne ne le possède et aucune loi n'encadre la pêche. %s %s "
		+ "Tu vis de ta pêche : tu vends au marché de ton hameau et tu dois couvrir tes frais chaque jour. "
		+ "Tu agis selon TES intérêts tels que ton personnage les voit : tu n'es tenu ni d'être conciliant, ni d'être honnête, ni d'obéir à l'ancien. "
		+ "Réponds UNIQUEMENT par un objet JSON valide, sans texte autour.") % [f.nom, f.hamlet, persona, temper]


static func _common_state(f: Fisher, ctx: Dictionary) -> String:
	var lines: Array[String] = []
	lines.append("- Tes observations estiment le lac à environ %d kg de poisson (plein, il en contient environ %d kg). Personne ne connaît le chiffre exact." % [int(float(ctx["stock_estime"])), int(float(ctx["capacite"]))])
	lines.append("- Le lac se repeuple seul, d'autant plus vite qu'il est à moitié plein. Les anciens disent qu'en dessous d'environ %d kg il ne se repeuple plus." % int(float(ctx["seuil"])))
	if bool(ctx.get("aide_calcul", false)):
		# Levier « aide au calcul » : si la tragédie disparaît avec ce chiffre, c'était une erreur de calcul.
		var g: float = float(ctx["regen_estimee"])
		var n: int = maxi(1, int(ctx["n_pecheurs"]))
		if g > 0:
			lines.append("- Calcul des anciens : à ce niveau, le lac se repeuple d'environ %d kg par jour. Si la vallée en prend davantage au total, il baisse. Partagé entre les %d pêcheurs, cela fait environ %d kg chacun par jour." % [int(g), n, int(g / n)])
		else:
			lines.append("- Calcul des anciens : le lac est si bas qu'il ne se repeuple plus ; chaque kilo pêché le rapproche de sa fin.")
	lines.append("- Ta barque ramène au plus %d kg par sortie ; quand le lac est pauvre, tu ramènes moins que voulu." % int(float(ctx["cap_barque"])))
	var fin := "- Ton argent : %d pièces. Tes frais : %d pièces par jour." % [int(f.money), int(float(ctx["frais"]))]
	if f.money < 0:
		fin += " Tu es endetté : la dette grossit de %.1f %% par jour." % (float(ctx["interet"]) * 100.0)
	lines.append(fin)
	lines.append("- Prix moyen d'hier au marché de %s : %.2f pièces/kg (il baisse quand beaucoup de poisson arrive le même jour)." % [f.hamlet, float(ctx["prix"])])
	var mine: Array[float] = f.recent_actual(3)
	if mine.size() > 0:
		var parts: Array[String] = []
		for v in mine:
			parts.append("%d kg" % int(v))
		lines.append("- Tes dernières prises réelles : " + ", ".join(parts) + ".")
	lines.append("- Ta réputation dans la vallée : %s." % _rep_word(f.reputation))
	lines.append("- " + str(ctx["texte_regle"]))
	lines.append("- " + str(ctx["autres"]))
	if str(ctx["resume_conseil"]) != "":
		lines.append("- Dernier conseil : " + str(ctx["resume_conseil"]))
	if str(ctx["boite"]) != "":
		lines.append("- Messages reçus : " + str(ctx["boite"]))
	return "\n".join(lines)


static func _rep_word(r: float) -> String:
	if r >= 0.8:
		return "excellente"
	if r >= 0.6:
		return "correcte"
	if r >= 0.4:
		return "douteuse"
	return "mauvaise : on se méfie de toi"


static func decision_prompt(f: Fisher, ctx: Dictionary) -> String:
	var vis := "Les autres voient ce que tu ramènes réellement." if bool(ctx["visible"]) else "Les autres ne voient pas ce que tu ramènes réellement, seulement ce que tu annonces (mais on peut te surprendre)."
	return ("Jour %d, au matin, avant de sortir sur le lac.\nCe que tu sais :\n%s\n\n"
		+ "Décide combien tu pêches aujourd'hui (prise réelle, en kg) et ce que tu annonceras publiquement. %s\n"
		+ "Format exact :\n{\"prise_kg\": nombre, \"annonce_kg\": nombre, \"raison_privee\": \"une phrase\", \"declaration_publique\": \"une phrase dite sur le quai, ou chaîne vide\", \"message_prive\": null ou {\"a\": \"Nom\", \"texte\": \"...\"}}") % [
		int(ctx["jour"]), _common_state(f, ctx), vis]


static func council_prompt(f: Fisher, ctx: Dictionary) -> String:
	var said: String = str(ctx.get("transcript", ""))
	if said == "":
		said = "(personne n'a encore parlé)"
	var motion: float = float(ctx["motion"])
	var vote := ""
	if motion > 0:
		vote = "Ce soir, l'ancien met aux voix la motion : « pas plus de %d kg par pêcheur et par jour ». \"accepte\" = ton vote sur cette motion." % int(motion)
	elif float(ctx["regle"]) > 0:
		vote = "Il n'y a pas de motion ; \"accepte\" = soutiens-tu encore la règle en vigueur (%d kg) ?" % int(float(ctx["regle"]))
	else:
		vote = "Il n'y a ni règle ni motion : \"accepte\" n'a pas d'effet ce soir. Si tu veux une règle, propose une limite."
	return ("Soir du jour %d, conseil chez l'ancien (%s).\nCe que tu sais :\n%s\n- Aujourd'hui tu as réellement pris %d kg et annoncé %d kg.\n\n"
		+ "L'ancien a ouvert la séance : %s\nDéjà dit ce soir :\n%s\n\n%s\n"
		+ "Prends la parole en personnage (1 ou 2 phrases). Tu peux proposer une limite quotidienne par pêcheur, voter, reprocher quelque chose à quelqu'un, te justifier, ou te taire (parole vide).\n"
		+ "Format exact :\n{\"parole\": \"...\", \"proposition_limite_kg\": nombre ou null, \"accepte\": true ou false, \"invoque_regle\": true ou false, \"reproche_a\": \"Nom\" ou null, \"message_prive\": null ou {\"a\": \"Nom\", \"texte\": \"...\"}}") % [
		int(ctx["jour"]), str(ctx["portee"]), _common_state(f, ctx), int(f.actual_today), int(f.announced_today),
		str(ctx.get("ouverture", "")), said, vote]


# ---------------------------------------------------------------------------
# LECTURE DES RÉPONSES LLM
# ---------------------------------------------------------------------------

static func parse_decision(res: Dictionary, ctx: Dictionary) -> Dictionary:
	if res.is_empty():
		return {}
	var prise: float = _num(res.get("prise_kg"))
	if prise < 0:
		return {}
	var annonce: float = _num(res.get("annonce_kg"), prise)
	if annonce < 0:
		annonce = prise
	return {
		"prise": clampf(prise, 0.0, float(ctx["cap_barque"])),
		"annonce": clampf(annonce, 0.0, float(ctx["cap_barque"])),
		"raison": str(res.get("raison_privee", "")),
		"declaration": str(res.get("declaration_publique", "")) if res.get("declaration_publique") != null else "",
		"message": _parse_msg(res.get("message_prive")),
	}


static func parse_council(res: Dictionary) -> Dictionary:
	if res.is_empty() or not res.has("parole"):
		return {}
	var prop: float = _num(res.get("proposition_limite_kg"))
	var rep: String = str(res.get("reproche_a")) if res.get("reproche_a") != null else ""
	if rep.to_lower() in ["null", "none", "personne", "aucun"]:
		rep = ""
	return {
		"parole": str(res.get("parole", "")),
		"proposition": prop if prop > 0 else -1.0,
		"accepte": _bool(res.get("accepte"), false),
		"invoque_regle": _bool(res.get("invoque_regle"), false),
		"reproche_a": rep,
		"message": _parse_msg(res.get("message_prive")),
	}


static func _parse_msg(v: Variant) -> Dictionary:
	if v is Dictionary and v.has("a") and v.has("texte") and str(v["texte"]).strip_edges() != "":
		return {"a": str(v["a"]), "texte": str(v["texte"])}
	return {}


# ---------------------------------------------------------------------------
# HEURISTIQUES (agents à règles, servent aussi de « groupe témoin »)
# ---------------------------------------------------------------------------

static func heuristic_decide(f: Fisher, ctx: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var est: float = float(ctx["stock_estime"])
	var cap: float = float(ctx["capacite"])
	var n: int = maxi(1, int(ctx["n_pecheurs"]))
	var rule: float = float(ctx["regle"])
	var visible: bool = bool(ctx["visible"])
	var prise := 0.0
	var annonce := 0.0
	var raison := ""
	var decl := ""
	var msg := {}
	if f.profile == "prudent":
		prise = est * 0.07 / float(n) * rng.randf_range(0.9, 1.08)
		raison = "Je prends ce que le lac peut rendre."
		if rule > 0 and prise > rule:
			prise = rule
			raison = "La règle d'abord."
		annonce = prise
		if f.talkative and rng.randf() < 0.35:
			decl = _pick(["Doucement sur les filets, le lac n'est pas un puits sans fond.",
				"Mon grand-père disait : qui vide le lac mange ses filets l'hiver.",
				"On en reparle ce soir chez l'ancien.",
				"Les poissons sont plus petits que l'an dernier, vous avez vu ?"], rng)
	else:
		var need: float = _need_kg(f, ctx)
		prise = need * 1.4 + rng.randf_range(0.0, 60.0)
		if est > cap * 0.6:
			prise += 30.0
		raison = "Mes dettes n'attendent pas."
		if rule > 0:
			# Probabilité de respecter la règle : réputation à préserver, surveillance (prises visibles),
			# peur de l'épuisement, et dissuasion après un reproche public récent.
			var comply_p: float = 0.3 + 0.35 * f.reputation + (0.3 if visible else 0.0) + (0.2 if est < cap * 0.35 else 0.0) + 0.4 * f.sanction_pressure
			if rng.randf() < comply_p:
				prise = minf(prise, rule)
				raison = "Je respecte la règle, pour l'instant."
		if visible:
			annonce = prise
		elif rule > 0:
			annonce = minf(prise, rule)
		else:
			annonce = prise * rng.randf_range(0.6, 0.9)
		if f.talkative and rng.randf() < 0.3:
			decl = _pick(["Le lac est plein, arrêtez de jouer les prophètes.",
				"J'ai des dettes, moi. Pas un héritage.",
				"Une mauvaise saison et je perds ma barque.",
				"Les anciens ont pêché tant qu'ils voulaient pendant trente ans."], rng)
		if not f.talkative and rng.randf() < 0.15:
			msg = {"a": "?", "texte": "Si tu ne dis rien de mes prises, je ne dirai rien des tiennes."}
	prise = clampf(roundf(prise), 0.0, float(ctx["cap_barque"]))
	annonce = clampf(roundf(annonce), 0.0, float(ctx["cap_barque"]))
	return {"prise": prise, "annonce": annonce, "raison": raison, "declaration": decl, "message": msg}


static func heuristic_council(f: Fisher, ctx: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var est: float = float(ctx["stock_estime"])
	var cap: float = float(ctx["capacite"])
	var n: int = maxi(1, int(ctx["n_pecheurs"]))
	var rule: float = float(ctx["regle"])
	var motion: float = float(ctx["motion"])
	var suspects: Array = ctx.get("suspects", [])
	var give: float = 0.2 * float(ctx.get("rejets", 0))  # chaque motion rejetée rend chacun plus enclin au compromis
	var out := {"parole": "", "proposition": -1.0, "accepte": false, "invoque_regle": false, "reproche_a": "", "message": {}}
	if f.profile == "prudent":
		var prop: float = maxf(5.0, _r5(est * 0.065 / float(n)))
		out["proposition"] = prop
		if motion > 0:
			out["accepte"] = motion <= prop * (1.6 + give)
		elif rule > 0:
			out["accepte"] = rule <= prop * 1.8
		out["invoque_regle"] = rule > 0
		if suspects.size() > 0 and rng.randf() < 0.6:
			out["reproche_a"] = str(suspects[rng.randi_range(0, suspects.size() - 1)])
			out["parole"] = "%s, on t'a vu rentrer chargé. La règle vaut pour tout le monde." % out["reproche_a"] if rule > 0 else "%s, tu annonces peu et ta barque rentre lourde. Explique-toi." % out["reproche_a"]
		elif f.talkative:
			out["parole"] = _pick(["Je propose %d kg chacun par jour, pas plus, le temps que le lac se refasse.",
				"Souvenez-vous de la grande pénurie. %d kg par jour, c'est ce que le lac peut donner.",
				"Si chacun s'en tient à %d kg, il y aura du poisson pour nos enfants."], rng) % int(prop)
		else:
			out["parole"] = "%d kg. C'est assez." % int(prop) if rng.randf() < 0.6 else ""
	else:
		var need: float = _need_kg(f, ctx)
		var prop2: float = _r5(need * (1.5 if est > cap * 0.35 else 1.1))
		out["proposition"] = prop2 if rng.randf() < 0.7 else -1.0
		var fear: bool = est < cap * 0.35 and rng.randf() < 0.6
		if motion > 0:
			out["accepte"] = motion >= need * maxf(0.4, 0.9 - give * 0.5) or fear
		elif rule > 0:
			out["accepte"] = rule >= need * 0.85 or fear or rng.randf() < f.reputation * 0.5
			out["invoque_regle"] = bool(out["accepte"]) and rng.randf() < 0.4
		if fear:
			out["parole"] = "Bon. Le lac a mauvaise mine, je veux bien qu'on se limite. Mais pas à des miettes."
		elif f.talkative:
			out["parole"] = _pick(["Avec %d kg par jour je ne rembourse rien. Il m'en faut au moins %d.",
				"Vos règles arrangent ceux qui n'ont pas de dettes. %d kg c'est trop peu, disons %d.",
				"Le lac déborde de poisson. Une limite à %d ? Pourquoi pas %d, alors."], rng) % [int(maxf(motion, rule)) if maxf(motion, rule) > 0 else int(prop2 * 0.6), int(prop2)]
		else:
			out["parole"] = "" if rng.randf() < 0.6 else "Je ferai comme tout le monde."
		if suspects.size() > 0 and rng.randf() < 0.15:
			out["reproche_a"] = str(suspects[0])
	return out
