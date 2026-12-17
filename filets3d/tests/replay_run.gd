extends SceneTree
## Rejoue un run enregistré SANS appeler aucun LLM, et compare chaque journée à l'enregistrement.
##
##   godot --headless --path . --script res://tests/replay_run.gd -- [dossier]
##
## Par défaut : res://runs/demo. Affiche, jour par jour, le stock enregistré et le stock rejoué,
## puis le nombre de réponses introuvables (doit être 0) et d'appels réseau (toujours 0 en rejeu).

func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var dir: String = args[0] if args.size() > 0 else "res://runs/demo"
	var sim := Simulation.new()
	root.add_child(sim)
	await process_frame
	sim.params["write_logs"] = false
	sim.llm.replay_pace = 0.0   # pas de pause de lecture en test
	var err := sim.load_replay(dir)
	if err != "":
		print("ÉCHEC : ", err)
		quit(1)
		return
	var recorded := _read_days(dir.path_join("jours.csv"))
	var days: int = recorded.size()
	print("Rejeu de ", dir, " sur ", days, " jours · cerveaux : ", sim.brains_summary())
	while sim.time_days < days:
		if sim.is_waiting():
			await process_frame
			continue
		if sim.time_days + 0.02 >= days:
			sim.params["use_llm"] = false   # le run enregistré s'arrête ici
		sim.advance(0.02)
	var max_gap := 0.0
	print("jour | stock enregistré | stock rejoué | statut enregistré → rejoué")
	for i in mini(days, sim.day_stats.size()):
		var rec: Dictionary = recorded[i]
		var got: Dictionary = sim.day_stats[i]
		var gap: float = absf(float(rec["stock"]) - float(got["stock"]))
		max_gap = maxf(max_gap, gap)
		print("%4d | %16d | %12d | %s → %s" % [i + 1, int(float(rec["stock"])), int(float(got["stock"])), rec["statut_norme"], got.get("statut", "?")])
	print("Écart maximal de stock : %d kg · réponses introuvables : %d · réponses resservies : %d" % [
		int(max_gap), sim.llm.replay_misses, sim.llm.calls_made])
	quit(0 if sim.llm.replay_misses == 0 else 2)


func _read_days(path: String) -> Array:
	var out: Array = []
	var fh := FileAccess.open(path, FileAccess.READ)
	if fh == null:
		return out
	var head := fh.get_csv_line()
	while not fh.eof_reached():
		var row := fh.get_csv_line()
		if row.size() < head.size():
			continue
		var d := {}
		for i in head.size():
			d[head[i]] = row[i]
		out.append(d)
	return out
