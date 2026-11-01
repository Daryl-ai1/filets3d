extends Node3D
## Point d'entrée : crée la simulation, construit la vallée en 3D, place les pêcheurs et l'interface.
## La simulation (scripts/simulation.gd) ne dépend pas de l'affichage ; ce script ne fait que relier les deux.

var sim: Simulation
var world: WorldBuilder
var atmo: Atmosphere
var hud: Hud
var avatars: Array[FisherAvatar] = []
var _last_t: float = 0.0
var _label_acc: float = 0.0
var _shot_pick: int = -1

@onready var sun: DirectionalLight3D = $Sun
@onready var cam: Camera3D = $Camera3D
@onready var world_env: WorldEnvironment = $WorldEnvironment


func _ready() -> void:
	sim = Simulation.new()
	sim.name = "Simulation"
	add_child(sim)
	atmo = Atmosphere.new()
	atmo.name = "Atmosphere"
	add_child(atmo)
	atmo.setup(sim, sun, world_env.environment)
	world = WorldBuilder.new()
	world.name = "Vallee"
	world.add_to_group("filets_world")
	add_child(world)
	world.build(sim, atmo)
	hud = Hud.new()
	hud.name = "Interface"
	add_child(hud)
	hud.setup(sim)
	hud.atmo = atmo
	hud.world = world
	hud.reset_view_requested.connect(func(): cam.call("reset_view"))
	hud.cinema_requested.connect(func(): cam.call("set_cinema", not cam.get("cinema")))
	cam.connect("cinema_changed", _on_cinema)
	cam.set("shot_provider", Callable(self, "_cinema_shot"))
	atmo.changed_label.connect(hud.set_weather_label)
	sim.reset_done.connect(_on_reset)
	sim.spoke.connect(_on_spoke)
	sim.apply_scenario(str(sim.params["scenario"]))
	sim.reset()


func _on_reset() -> void:
	for a in avatars:
		a.boat.queue_free()
		a.net.queue_free()
		a.queue_free()
	avatars.clear()
	for f in sim.fishers:
		var a := FisherAvatar.new()
		a.name = "Pecheur_" + f.nom
		world.add_child(a)
		a.setup(f, world, sim)
		avatars.append(a)
	_last_t = sim.time_days
	world.update_village_labels()


func _on_spoke(nom: String, text: String) -> void:
	# Au conseil, une seule bulle à la fois : celle de la personne qui parle.
	for a in avatars:
		if a.f.nom == nom:
			a.say(text)
		elif sim.council_running:
			a.bubble.visible = false


func _on_cinema(on: bool) -> void:
	hud.set_ui_visible(not on)
	if on and not sim.running:
		hud.start_or_resume()


## Point d'intérêt pour le mode cinéma : le conseil s'il a lieu, sinon une barque au travail.
func _cinema_shot() -> Variant:
	if sim.council_running:
		return world.fire_pos()
	var at_sea: Array[FisherAvatar] = []
	for a in avatars:
		if a.phase != FisherAvatar.Phase.IDLE and a.phase != FisherAvatar.Phase.TO_MARKET and a.phase != FisherAvatar.Phase.TO_DOCK:
			at_sea.append(a)
	if at_sea.is_empty():
		return null
	if _shot_pick < 0 or _shot_pick >= at_sea.size():
		_shot_pick = randi() % at_sea.size()
	return at_sea[_shot_pick].boat.global_position


func _council_goal(a: FisherAvatar, idx_in_group: int, n_group: int) -> Variant:
	if not sim.started or sim.params["communication"] == "aucune":
		return null
	var frac: float = sim.day_fraction()
	var every: int = maxi(1, int(sim.params["council_every"]))
	if sim.current_day() % every != 0 and not sim.council_running:
		return null
	if not (sim.council_running or (frac > 0.70 and frac < 0.97)):
		return null
	if sim.params["communication"] == "vallee":
		return world.council_spot(idx_in_group, n_group)
	# Conseil par village : on se réunit sur la place du village
	var c := Geo.village_center(a.f.village_index)
	var ang: float = TAU * float(a.f.slot) / 4.0
	return Geo.on_ground(c + Vector3(cos(ang), 0, sin(ang)) * 2.4)


func _process(delta: float) -> void:
	if sim == null or sim.lake == null:
		return
	var dt: float = maxf(0.0, sim.time_days - _last_t)
	_last_t = sim.time_days
	for i in avatars.size():
		avatars[i].step(dt, _council_goal(avatars[i], i, avatars.size()), delta)
	_label_acc += delta
	if _label_acc > 0.5:
		_label_acc = 0.0
		world.update_village_labels()
		if randf() < 0.05:
			_shot_pick = -1
