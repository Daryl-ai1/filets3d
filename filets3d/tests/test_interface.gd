extends SceneTree
## Test fonctionnel de l'interface : boutons, scénarios, paramètres, sécheresse, comparaison A/B/C.
## godot --path . --script res://tests/test_interface.gd
func _initialize() -> void:
	await process_frame
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var hud = main.hud
	var sim = main.sim
	print("depart: started=", sim.started, " running=", sim.running, " btn_start.disabled=", hud.btn_start.disabled, " pause.disabled=", hud.btn_pause.disabled)
	hud.btn_start.emit_signal("pressed")
	print("apres Démarrer: started=", sim.started, " running=", sim.running, " pause.text=", hud.btn_pause.text)
	sim.params["speed"] = 1.0
	var t0: float = sim.time_days
	for i in 40:
		await process_frame
	print("temps avance: ", snappedf(sim.time_days - t0, 0.001), " j")
	hud.btn_pause.emit_signal("pressed")
	var t1: float = sim.time_days
	for i in 20:
		await process_frame
	print("apres Pause: running=", sim.running, " temps fige=", sim.time_days == t1, " texte=", hud.btn_pause.text)
	hud.btn_pause.emit_signal("pressed")
	print("apres Reprendre: running=", sim.running)
	for k in 300:
		sim.advance(0.02)
	print("jour ", sim.current_day(), " stock ", int(sim.lake.stock), " jours clos ", sim.day_stats.size(), " coop ", snappedf(sim.cooperation(),0.01), " avatars ", main.avatars.size())
	hud.btn_reset.emit_signal("pressed")
	print("apres Réinitialiser: jour ", sim.current_day(), " stock ", int(sim.lake.stock), " started=", sim.started, " experiences=", hud.experiments.size())
	for idx in [0, 1, 2]:
		hud.scen_opt.select(idx)
		hud.scen_opt.emit_signal("item_selected", idx)
		hud.btn_start.emit_signal("pressed")
		for k in 1500:
			sim.advance(0.02)
		print("scenario ", sim.params["scenario"], " comm=", sim.params["communication"], " visible=", sim.params["visible"], " -> jour ", sim.current_day(), " stock ", int(sim.lake.ratio()*100), "% ", sim.eco_state(), " statut ", sim.tracker.global_status)
	# Paramètre modifié : 4 pêcheurs par village
	hud.pending["per_hamlet"] = 4
	hud.btn_reset.emit_signal("pressed")
	print("pêcheurs apres 4/village: ", sim.fishers.size(), " avatars ", main.avatars.size())
	# Sécheresse
	var before: float = sim.lake.stock
	sim.drought()
	print("secheresse: ", int(before), " -> ", int(sim.lake.stock))
	# Comparaison A/B/C
	hud.compare_days.value = 40
	hud._on_compare()
	while hud._batch_running:
		await process_frame
	print("comparaison: ", hud.compare_status.text)
	for e in hud.experiments:
		print("   ", e["source"], " ", e["scenario"], " jours=", e["jours"], " stock=", int(float(e["stock"])*100), "% ", e["etat"], " effondrement=", e["effondrement"])
	await process_frame
	quit()
