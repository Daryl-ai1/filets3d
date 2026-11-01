class_name Atmosphere
extends Node3D
## Ciel, lumière, météo et saisons. Tout est visuel : rien ici ne modifie le modèle (lac, pêcheurs, conseil),
## sauf l'affichage de la sécheresse, qui suit les sécheresses déclenchées dans la simulation.
##
## - Cycle jour/nuit calé sur l'heure simulée (aube vers 5 h, crépuscule vers 20 h, lune et étoiles la nuit).
## - Météo tirée chaque jour (beau, nuageux, pluie, brume du matin), ou forcée depuis les Paramètres.
## - Saisons visuelles : couleurs de l'herbe et des feuillages, neige en hiver.

signal changed_label(text: String)

const SEASONS: Array[String] = ["Printemps", "Été", "Automne", "Hiver"]
const WEATHER_NAMES := {"beau": "Beau temps", "nuageux": "Nuageux", "pluie": "Pluie", "brume": "Brume", "neige": "Neige", "canicule": "Canicule"}

var sim: Simulation
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ShaderMaterial
var rain: CPUParticles3D
var snow: CPUParticles3D

## Réglages modifiables depuis l'interface
var weather_mode: String = "auto"     ## auto, beau, nuageux, pluie, brume, neige
var seasons_enabled: bool = true
var season_length: int = 20           ## jours simulés par saison
var quality: int = 2                  ## 0 basse, 1 moyenne, 2 haute

## État courant (lu par le monde, l'eau et les personnages)
var day_frac: float = 0.45
var night: float = 0.0                ## 0 jour, 1 pleine nuit
var weather: String = "beau"
var rain_amount: float = 0.0          ## 0..1, lissé
var cloud_cover: float = 0.15
var mist: float = 0.0
var season_index: int = 0
var season_pos: float = 0.0           ## position continue (0 = début du printemps, 4 = fin de l'hiver)
var snow_cover: float = 0.0           ## 0..1
var dryness: float = 0.0              ## 0..1 (sécheresse)
var water_level: float = 0.0
var horizon_color := Color(0.7, 0.82, 0.92)
var zenith_color := Color(0.22, 0.45, 0.85)
var _weather_day: int = -999
var _label_cache: String = ""

const SKY_SHADER := """
shader_type sky;
uniform vec3 zenith : source_color = vec3(0.22, 0.45, 0.85);
uniform vec3 horizon : source_color = vec3(0.7, 0.82, 0.92);
uniform vec3 ground : source_color = vec3(0.18, 0.2, 0.18);
uniform float cloud_cover = 0.2;
uniform vec3 cloud_color : source_color = vec3(1.0);
uniform float stars = 0.0;
uniform float disk_size = 0.03;
uniform float time_offset = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
	float v = 0.0; float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p *= 2.03; a *= 0.5; }
	return v;
}
void sky() {
	vec3 d = normalize(EYEDIR);
	float h = d.y;
	vec3 col;
	if (h >= 0.0) {
		col = mix(horizon, zenith, pow(clamp(h, 0.0, 1.0), 0.45));
	} else {
		col = mix(horizon, ground, clamp(-h * 4.0, 0.0, 1.0));
	}
	// Étoiles
	if (stars > 0.01 && h > 0.0) {
		vec2 cell = floor(d.xz / (h + 0.25) * 140.0);
		float s = hash(cell);
		float tw = 0.6 + 0.4 * sin(TIME * 2.0 + s * 40.0);
		col += vec3(step(0.996, s) * stars * tw * smoothstep(0.0, 0.25, h));
	}
	// Soleil (ou lune la nuit : la lumière principale devient la lune)
	if (LIGHT0_ENABLED) {
		float sd = dot(d, LIGHT0_DIRECTION);
		float disk = smoothstep(1.0 - disk_size * 0.02, 1.0 - disk_size * 0.015, sd);
		float glow = pow(max(sd, 0.0), 64.0) * 0.6 + pow(max(sd, 0.0), 8.0) * 0.12;
		col += LIGHT0_COLOR * (disk * 4.0 + glow) * (1.0 - cloud_cover * 0.8);
	}
	// Nuages
	if (h > 0.0) {
		vec2 uv = d.xz / (h + 0.12) * 1.6 + vec2(TIME * 0.012 + time_offset, TIME * 0.004);
		float n = fbm(uv);
		float c = smoothstep(1.0 - cloud_cover - 0.05, 1.05 - cloud_cover * 0.6, n);
		c *= smoothstep(0.0, 0.18, h);
		col = mix(col, cloud_color * (0.75 + 0.35 * n), c * 0.92);
	}
	COLOR = col;
}
"""


func setup(s: Simulation, sun_light: DirectionalLight3D, environment: Environment) -> void:
	sim = s
	sun = sun_light
	env = environment
	var sh := Shader.new()
	sh.code = SKY_SHADER
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = sh
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.fog_enabled = true
	env.fog_density = 0.0015
	env.fog_height = 0.6
	env.fog_height_density = 0.0
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	_build_precipitation()
	apply_quality(quality)


func _build_precipitation() -> void:
	rain = CPUParticles3D.new()
	rain.name = "Pluie"
	var drop := BoxMesh.new()
	drop.size = Vector3(0.03, 0.9, 0.03)
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.albedo_color = Color(0.75, 0.82, 0.92, 0.45)
	drop.material = dm
	rain.mesh = drop
	rain.amount = 1800
	rain.lifetime = 1.1
	rain.preprocess = 1.1
	rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	rain.emission_box_extents = Vector3(55, 1, 45)
	rain.direction = Vector3(0.08, -1, 0)
	rain.spread = 2.0
	rain.initial_velocity_min = 32.0
	rain.initial_velocity_max = 38.0
	rain.gravity = Vector3(0, -9.8, 0)
	rain.particle_flag_align_y = true
	rain.position = Vector3(0, 32, 0)
	rain.emitting = false
	rain.local_coords = false
	add_child(rain)

	snow = CPUParticles3D.new()
	snow.name = "Neige"
	var flake := SphereMesh.new()
	flake.radius = 0.07
	flake.height = 0.14
	flake.radial_segments = 4
	flake.rings = 2
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.albedo_color = Color(0.97, 0.98, 1.0)
	flake.material = fm
	snow.mesh = flake
	snow.amount = 1400
	snow.lifetime = 9.0
	snow.preprocess = 9.0
	snow.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	snow.emission_box_extents = Vector3(55, 1, 45)
	snow.direction = Vector3(0, -1, 0)
	snow.spread = 25.0
	snow.initial_velocity_min = 2.0
	snow.initial_velocity_max = 3.5
	snow.gravity = Vector3(0.3, -0.6, 0)
	snow.position = Vector3(0, 26, 0)
	snow.emitting = false
	snow.local_coords = false
	add_child(snow)


func apply_quality(q: int) -> void:
	quality = clampi(q, 0, 2)
	sun.shadow_enabled = quality >= 1
	env.glow_enabled = quality >= 1
	rain.amount = [500, 1100, 1800][quality]
	snow.amount = [400, 900, 1400][quality]
	var vp := get_viewport()
	if vp:
		vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][quality]


# ---------------------------------------------------------------------------
# CALCULS
# ---------------------------------------------------------------------------

## Palette de lumière selon l'heure : [fraction du jour, zénith, horizon, couleur soleil, énergie soleil, ambiance, énergie ambiance]
const KEYS := [
	[0.00, Color(0.02, 0.03, 0.09), Color(0.07, 0.09, 0.18), Color(0.55, 0.65, 1.0), 0.30, Color(0.30, 0.36, 0.55), 0.55],
	[0.17, Color(0.05, 0.07, 0.18), Color(0.30, 0.25, 0.35), Color(0.6, 0.65, 0.9), 0.20, Color(0.35, 0.36, 0.50), 0.55],
	[0.23, Color(0.25, 0.35, 0.62), Color(0.98, 0.62, 0.42), Color(1.0, 0.68, 0.45), 0.65, Color(0.62, 0.55, 0.55), 0.55],
	[0.33, Color(0.22, 0.45, 0.85), Color(0.72, 0.83, 0.93), Color(1.0, 0.96, 0.88), 1.15, Color(0.70, 0.76, 0.85), 0.50],
	[0.68, Color(0.22, 0.45, 0.85), Color(0.72, 0.83, 0.93), Color(1.0, 0.96, 0.88), 1.15, Color(0.70, 0.76, 0.85), 0.50],
	[0.79, Color(0.24, 0.27, 0.52), Color(1.0, 0.52, 0.30), Color(1.0, 0.55, 0.30), 0.70, Color(0.65, 0.52, 0.50), 0.55],
	[0.86, Color(0.06, 0.07, 0.18), Color(0.30, 0.20, 0.30), Color(0.6, 0.65, 0.9), 0.22, Color(0.35, 0.34, 0.50), 0.55],
	[1.00, Color(0.02, 0.03, 0.09), Color(0.07, 0.09, 0.18), Color(0.55, 0.65, 1.0), 0.30, Color(0.30, 0.36, 0.55), 0.55],
]


func _palette(frac: float) -> Array:
	for i in KEYS.size() - 1:
		var a: Array = KEYS[i]
		var b: Array = KEYS[i + 1]
		if frac >= float(a[0]) and frac <= float(b[0]):
			var t: float = (frac - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.0001)
			t = t * t * (3.0 - 2.0 * t)
			return [(a[1] as Color).lerp(b[1], t), (a[2] as Color).lerp(b[2], t), (a[3] as Color).lerp(b[3], t),
				lerpf(a[4], b[4], t), (a[5] as Color).lerp(b[5], t), lerpf(a[6], b[6], t)]
	return [KEYS[0][1], KEYS[0][2], KEYS[0][3], KEYS[0][4], KEYS[0][5], KEYS[0][6]]


## Météo du jour, tirée de façon reproductible à partir de la graine et du numéro du jour.
func _roll_weather(day: int) -> String:
	if dryness > 0.3:
		return "canicule"
	var r := RandomNumberGenerator.new()
	r.seed = int(sim.params["seed"]) * 7919 + day * 104729
	var x: float = r.randf()
	var winter: bool = seasons_enabled and season_index == 3
	if winter:
		return "neige" if x < 0.35 else ("nuageux" if x < 0.65 else "beau")
	if x < 0.45:
		return "beau"
	if x < 0.68:
		return "nuageux"
	if x < 0.86:
		return "pluie"
	return "brume"


func weather_label() -> String:
	var s := ""
	if seasons_enabled:
		s = SEASONS[season_index] + " · "
	var w: String = WEATHER_NAMES.get(weather, weather)
	if weather == "brume" and mist < 0.05:
		w = "Beau temps (brume au lever)"
	return s + w


func _process(delta: float) -> void:
	if sim == null or sim.lake == null:
		return
	var k: float = clampf(delta * 1.5, 0.0, 1.0)
	day_frac = sim.day_fraction() if sim.started else 0.45
	var day: int = sim.current_day()

	# Saisons (visuelles)
	if seasons_enabled:
		season_pos = fposmod((sim.time_days if sim.started else 0.0) / float(maxi(season_length, 1)), 4.0)
	else:
		season_pos = 0.6
	season_index = int(floor(season_pos)) % 4
	var into: float = season_pos - floor(season_pos)
	var target_snow := 0.0
	if season_index == 3:
		target_snow = smoothstep(0.0, 0.25, into)
	elif season_index == 0 and sim.time_days > float(season_length) * 3.5:
		target_snow = 1.0 - smoothstep(0.0, 0.2, into)   # fonte des neiges, seulement après un premier hiver
	snow_cover = lerpf(snow_cover, target_snow if seasons_enabled else 0.0, k * 0.5)

	# Sécheresse : visible quelques jours après chaque sécheresse de la simulation
	var target_dry := 0.0
	for m in sim.markers:
		if m["kind"] == "secheresse":
			var since: float = sim.time_days - float(m["t"])
			if since >= 0.0 and since < 10.0:
				target_dry = maxf(target_dry, 1.0 - smoothstep(4.0, 10.0, since))
	dryness = lerpf(dryness, target_dry, k * 0.6)
	water_level = -0.55 * dryness
	Geo.water_level = water_level

	# Météo
	if weather_mode == "auto":
		if day != _weather_day:
			_weather_day = day
			weather = _roll_weather(day)
	else:
		weather = weather_mode
	var target_rain := 1.0 if weather == "pluie" else 0.0
	var target_cloud := {"beau": 0.15, "canicule": 0.03, "nuageux": 0.62, "pluie": 0.9, "brume": 0.3, "neige": 0.85}.get(weather, 0.2) as float
	var target_mist := 0.0
	if weather == "brume":
		target_mist = 1.0 - smoothstep(0.30, 0.42, day_frac) if day_frac > 0.1 else 1.0
	elif weather == "pluie":
		target_mist = 0.35
	rain_amount = lerpf(rain_amount, target_rain, k * 0.5)
	cloud_cover = lerpf(cloud_cover, target_cloud, k * 0.4)
	mist = lerpf(mist, target_mist, k * 0.5)
	if quality == 0:
		rain.emitting = false
		snow.emitting = false
	else:
		rain.emitting = rain_amount > 0.3
		snow.emitting = weather == "neige"
	var cam := get_viewport().get_camera_3d()
	if cam:
		var focus: Vector3 = cam.global_position + (-cam.global_transform.basis.z) * 30.0
		rain.global_position = Vector3(focus.x, 30.0, focus.z)
		snow.global_position = Vector3(focus.x, 24.0, focus.z)

	# Soleil et lune
	var pal := _palette(day_frac)
	var dim: float = 1.0 - cloud_cover * 0.55 - rain_amount * 0.2
	var grey := Color(0.55, 0.58, 0.62)
	var overcast: float = clampf(cloud_cover * 1.1 - 0.1, 0.0, 0.85)
	zenith_color = (pal[0] as Color).lerp(grey * (0.25 + 0.75 * (1.0 - night)), overcast * 0.7)
	horizon_color = (pal[1] as Color).lerp(grey * (0.3 + 0.7 * (1.0 - night)), overcast * 0.6)
	var is_day: bool = day_frac > 0.2 and day_frac < 0.85
	night = lerpf(night, 0.0 if is_day else 1.0, k)
	if is_day:
		var t: float = (day_frac - 0.2) / 0.65
		var elev: float = sin(t * PI)
		sun.rotation = Vector3(-deg_to_rad(6.0 + 58.0 * elev), deg_to_rad(lerpf(80.0, -80.0, t)), 0)
	else:
		var tn: float = fposmod(day_frac - 0.85, 1.0) / 0.35
		var elev_m: float = sin(tn * PI)
		sun.rotation = Vector3(-deg_to_rad(12.0 + 45.0 * elev_m), deg_to_rad(lerpf(-60.0, 60.0, tn)), 0)
	sun.light_color = pal[2]
	sun.light_energy = float(pal[3]) * dim
	env.ambient_light_color = (pal[4] as Color).lerp(grey, overcast * 0.4)
	env.ambient_light_energy = float(pal[5]) * (1.0 + overcast * 0.25)
	env.fog_light_color = horizon_color.lerp(Color(0.75, 0.78, 0.82), mist * 0.6)
	env.fog_density = 0.0009 + 0.0022 * rain_amount + 0.0018 * mist + 0.0006 * snow_cover
	env.fog_height_density = 0.12 * mist
	env.fog_height = 1.5 + water_level

	sky_mat.set_shader_parameter("zenith", zenith_color)
	sky_mat.set_shader_parameter("horizon", horizon_color)
	sky_mat.set_shader_parameter("ground", horizon_color.darkened(0.6))
	sky_mat.set_shader_parameter("cloud_cover", cloud_cover)
	sky_mat.set_shader_parameter("cloud_color", Color(1, 1, 1).lerp(horizon_color, 0.35).lerp(Color(0.45, 0.47, 0.52), rain_amount * 0.7) * (1.0 - night * 0.8))
	sky_mat.set_shader_parameter("stars", night * (1.0 - cloud_cover))
	sky_mat.set_shader_parameter("disk_size", 1.0 if night < 0.5 else 1.6)

	var lbl := weather_label()
	if lbl != _label_cache:
		_label_cache = lbl
		changed_label.emit(lbl)
