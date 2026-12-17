extends SceneTree
## Enregistre un run réel avec les LLM du .env (mode synchrone), puis le copie dans res://runs/<nom>/
## pour qu'il soit rejouable sans aucun appel à un modèle.
##
##   godot --headless --path . --script res://tests/record_run.gd -- [jours] [nom] [jour_secheresse] [modèle_groq] [max_tokens=N] [rpm=N] [reasoning=…]
##
## Par défaut : 12 jours, nom « demo », sécheresse injectée en direct au milieu du jour 7 (0 = aucune).
## Paramètres du run : scénario C, 1 pêcheur par village, conseil chaque soir, graine 42.

func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var days: int = int(args[0]) if args.size() > 0 else 12
	var run_name: String = args[1] if args.size() > 1 else "demo"
	var drought_day: float = float(args[2]) if args.size() > 2 else 7.0
	var sim := Simulation.new()
	root.add_child(sim)
	await process_frame
	if args.size() > 3:
		sim.llm.providers["groq"]["model"] = args[3]   # ex. qwen/qwen3.8-27b, sans toucher au .env
	# Réglages Groq facultatifs, sans toucher au .env : max_tokens=250 rpm=4 reasoning=none
	# (qwen3.8-27b gratuit : 1 000 tokens de sortie par minute, la valeur max_tokens est comptée d'avance).
	for a in args.slice(4):
		var kv: PackedStringArray = str(a).split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"max_tokens":
				sim.llm.providers["groq"]["max_tokens"] = int(kv[1])
			"rpm":
				sim.llm.providers["groq"]["rpm"] = int(kv[1])
			"reasoning":
				sim.llm.providers["groq"]["extra"] = {"reasoning_effort": kv[1]}
	sim.apply_scenario("C")
	sim.params["per_hamlet"] = 1
	sim.params["seed"] = 42
	sim.params["use_llm"] = true
	sim.params["continuous_time"] = false   # synchrone : seul mode exactement rejouable
	sim.params["write_logs"] = true
	sim.reset()
	print("Cerveaux : ", sim.brains_summary())
	var injected := drought_day <= 0.0
	var last_day := -1
	while sim.time_days < days:
		if sim.is_waiting():
			await process_frame
			continue
		if not injected and sim.time_days >= drought_day - 0.5:
			injected = true
			sim.drought()   # événement injecté « en direct », enregistré dans injections.json
		if sim.time_days + 0.02 >= days:
			sim.params["use_llm"] = false   # dernière journée close : ne pas demander le lendemain
		sim.advance(0.02)
		if sim.current_day() != last_day:
			last_day = sim.current_day()
			print("jour %d · lac %d kg · appels LLM %d" % [last_day + 1, int(sim.lake.stock), sim.llm.calls_made])
		await process_frame
	sim.save_recording()
	var src: String = sim.log_dir
	var dst := "res://runs".path_join(run_name)
	DirAccess.make_dir_recursive_absolute(dst)
	for f in DirAccess.get_files_at(src):
		DirAccess.copy_absolute(ProjectSettings.globalize_path(src.path_join(f)), ProjectSettings.globalize_path(dst.path_join(f)))
	print("Run enregistré : ", ProjectSettings.globalize_path(dst), " (", sim.llm.recording.size(), " réponses de LLM)")
	quit()
