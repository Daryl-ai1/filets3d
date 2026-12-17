class_name WorldBuilder
extends Node3D
## Construit la vallée en 3D par programme (aucun modèle externe) et anime tout ce qui vit :
## eau, poissons, ronds dans l'eau, oiseaux, fumée des cheminées, fenêtres et lanternes la nuit,
## feu du conseil, végétation qui bouge au vent et change de couleur avec les saisons.

const MAX_FISH := 220
const MAX_RINGS := 48

var sim: Simulation
var atmo: Atmosphere
var water: MeshInstance3D
var water_mat: ShaderMaterial
var terrain_mat: ShaderMaterial
var leaf_mat: ShaderMaterial        ## feuillus (couleur selon la saison)
var pine_mat: ShaderMaterial        ## résineux
var grass_mat: ShaderMaterial
var reed_mat: ShaderMaterial
var window_mat: StandardMaterial3D
var lamp_mat: StandardMaterial3D
var fish_mm: MultiMesh
var ring_mm: MultiMesh
var grass_node: MultiMeshInstance3D
var _fish_data: Array = []          ## [centre, rayon, vitesse, phase, profondeur, saut]
var _fish_jumped: Array[bool] = []
var _rings: Array = []              ## [position, âge]
var _ring_next: int = 0
var _rain_acc: float = 0.0
var village_labels: Array[Label3D] = []
var elder_label: Label3D
var elder_light: OmniLight3D
var fire: CPUParticles3D
var lanterns: Array[OmniLight3D] = []
var smokes: Array[CPUParticles3D] = []
var birds: Array = []               ## {node, wing_l, wing_r, centre, rayon, hauteur, vitesse, phase}
var docks: Array = []               ## par village : {base, end, dir}
var markets: Array[Vector3] = []
var houses: Array = []              ## par village : Array[Vector3] (portes)
var _mats: Dictionary = {}
var _tree_mms: Array[MultiMesh] = []
var _tree_counts: Array[int] = []
var _shore_d: float = 1.06
var _last_wl: float = 99.0
var quality: int = 2


# ---------------------------------------------------------------------------
# SHADERS
# ---------------------------------------------------------------------------

const NOISE_FN := """
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
"""

const TERRAIN_SHADER := """
shader_type spatial;
uniform vec3 grass_tint : source_color = vec3(1.0);
uniform float snow = 0.0;
uniform float dryness = 0.0;
uniform float water_level = 0.0;
varying vec3 wpos;
varying vec3 wnorm;
%s
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	float n = vnoise(wpos.xz * 0.7) * 0.6 + vnoise(wpos.xz * 3.1) * 0.4;
	vec3 base = COLOR.rgb;
	float g = COLOR.a;
	vec3 grass = base * grass_tint * (0.82 + 0.36 * n);
	grass = mix(grass, vec3(0.63, 0.55, 0.33) * (0.85 + 0.3 * n), dryness * 0.7);
	vec3 c = mix(base * (0.9 + 0.2 * n), grass, g);
	// Sable mouillé au bord de l'eau, vase découverte quand l'eau baisse
	float wet = smoothstep(0.35, 0.0, wpos.y - water_level) * step(water_level - 0.05, wpos.y);
	c *= 1.0 - 0.28 * wet;
	float mud = step(wpos.y, 0.05) * step(water_level, wpos.y) * smoothstep(0.0, 0.3, -water_level);
	c = mix(c, vec3(0.36, 0.30, 0.22) * (0.85 + 0.3 * n), mud * 0.8);
	// Neige sur les surfaces exposées, hors de l'eau
	float s = snow * smoothstep(0.32, 0.6, n * 0.7 + wnorm.y * 0.55 - 0.15) * smoothstep(0.1, 0.6, wpos.y);
	c = mix(c, vec3(0.92, 0.94, 0.98), s);
	ALBEDO = c;
	ROUGHNESS = mix(0.95, 0.6, wet);
}
""" % NOISE_FN

const WATER_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, specular_schlick_ggx;
uniform vec4 shallow : source_color = vec4(0.20, 0.66, 0.68, 1.0);
uniform vec4 deep : source_color = vec4(0.03, 0.24, 0.38, 1.0);
uniform vec4 murky : source_color = vec4(0.38, 0.36, 0.22, 1.0);
uniform float murk = 0.0;
uniform vec3 sky_horizon : source_color = vec3(0.7, 0.82, 0.92);
uniform vec3 sky_zenith : source_color = vec3(0.22, 0.45, 0.85);
uniform float rx = 26.0;
uniform float rz = 19.0;
uniform float shore_d = 1.06;
uniform float rain = 0.0;
uniform float night = 0.0;
uniform float winter = 0.0;
uniform sampler2D ripple_a : hint_normal;
uniform sampler2D ripple_b : hint_normal;
varying float ell;
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 p = wpos.xz;
	float t = TIME;
	float a1 = dot(p, vec2(0.35, 0.12)) + t * 1.2;
	float a2 = dot(p, vec2(-0.18, 0.40)) + t * 1.6;
	float a3 = dot(p, vec2(0.60, -0.50)) + t * 2.3;
	VERTEX.y += 0.06 * sin(a1) + 0.04 * sin(a2) + 0.025 * sin(a3);
	float dx = 0.06 * 0.35 * cos(a1) - 0.04 * 0.18 * cos(a2) + 0.025 * 0.60 * cos(a3);
	float dz = 0.06 * 0.12 * cos(a1) + 0.04 * 0.40 * cos(a2) - 0.025 * 0.50 * cos(a3);
	NORMAL = normalize(vec3(-dx, 1.0, -dz));
	ell = length(vec2(wpos.x / rx, wpos.z / rz));
}
void fragment() {
	vec2 uv1 = wpos.xz * 0.045 + vec2(TIME * 0.018, TIME * 0.011);
	vec2 uv2 = wpos.xz * 0.09 - vec2(TIME * 0.015, -TIME * 0.02);
	NORMAL_MAP = normalize(texture(ripple_a, uv1).rgb + texture(ripple_b, uv2).rgb - vec3(1.0, 1.0, 0.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.55 + rain * 0.9;
	float shallowness = smoothstep(shore_d - 0.45, shore_d - 0.02, ell);
	vec3 c = mix(deep.rgb, shallow.rgb, shallowness);
	c = mix(c, murky.rgb, murk);
	c = mix(c, vec3(0.45, 0.55, 0.6), winter * 0.25);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	vec3 refl = mix(sky_horizon, sky_zenith, 0.3);
	c = mix(c, refl, clamp(0.12 + fres * 0.8, 0.0, 0.85));
	float band = smoothstep(shore_d - 0.05, shore_d - 0.018, ell) * (1.0 - smoothstep(shore_d - 0.004, shore_d + 0.03, ell));
	float fn = texture(ripple_a, wpos.xz * 0.21 + vec2(TIME * 0.03, 0.0)).r;
	float foam = band * smoothstep(0.42, 0.62, fn + 0.18 * sin(TIME * 1.4 + ell * 90.0));
	c = mix(c, vec3(0.93, 0.96, 0.98) * (1.0 - night * 0.75), foam * 0.85);
	ALBEDO = c;
	ROUGHNESS = 0.04 + rain * 0.2;
	SPECULAR = 0.65;
	ALPHA = clamp(0.66 - shallowness * 0.14 + fres * 0.3 + foam, 0.0, 1.0);
}
"""

const PLANT_SHADER := """
shader_type spatial;
uniform vec3 leaf : source_color = vec3(0.25, 0.5, 0.22);
uniform float snow = 0.0;
uniform float bare = 0.0;
uniform float sway = 1.0;
uniform float sway_height = 3.0;
varying vec3 wn;
void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float ph = o.x * 0.31 + o.z * 0.17;
	VERTEX = mix(VERTEX, VERTEX * 0.42, bare);
	float h = clamp((VERTEX.y + sway_height * 0.5) / sway_height, 0.0, 1.5);
	VERTEX.x += sin(TIME * 1.3 + ph) * 0.06 * h * sway;
	VERTEX.z += cos(TIME * 1.07 + ph * 1.3) * 0.045 * h * sway;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 c = leaf * COLOR.rgb;
	c = mix(c, vec3(0.42, 0.36, 0.30), bare);
	float s = snow * smoothstep(0.15, 0.55, wn.y);
	ALBEDO = mix(c, vec3(0.93, 0.95, 0.98), s);
	ROUGHNESS = 0.88;
}
"""


func build(s: Simulation, a: Atmosphere) -> void:
	sim = s
	atmo = a
	window_mat = StandardMaterial3D.new()
	window_mat.albedo_color = Color(0.35, 0.42, 0.5)
	window_mat.emission_enabled = true
	window_mat.emission = Color(1.0, 0.72, 0.38)
	window_mat.emission_energy_multiplier = 0.0
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(1.0, 0.85, 0.55)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.7, 0.35)
	lamp_mat.emission_energy_multiplier = 0.2
	_build_terrain()
	_build_water()
	for i in Geo.VILLAGE_ANGLES.size():
		_build_village(i)
	_build_elder()
	_build_vegetation()
	_build_rocks()
	_build_fish()
	_build_rings()
	_build_birds()


# ---------------------------------------------------------------------------
# OUTILS
# ---------------------------------------------------------------------------

func mat(col: Color, rough: float = 0.85) -> StandardMaterial3D:
	var key := "%s_%.2f" % [col.to_html(), rough]
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = col
		m.roughness = rough
		_mats[key] = m
	return _mats[key]


func box(parent: Node3D, size: Vector3, pos: Vector3, col: Color, rot_y: float = 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat(col)
	mi.position = pos
	mi.rotation.y = rot_y
	parent.add_child(mi)
	return mi


func cyl(parent: Node3D, r_top: float, r_bot: float, h: float, pos: Vector3, col: Color, segs: int = 10) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bot
	cm.height = h
	cm.radial_segments = segs
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat(col)
	mi.position = pos
	parent.add_child(mi)
	return mi


func _shader_mat(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _label(text: String, pos: Vector3, col: Color, font_size: int = 64, pixel: float = 0.012) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.modulate = col
	l.font_size = font_size
	l.pixel_size = pixel
	l.outline_size = 14
	l.outline_modulate = Color(0.05, 0.08, 0.1, 0.9)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.render_priority = 5
	l.outline_render_priority = 4
	l.visibility_range_begin = 32.0   # masqué en gros plan pour ne pas envahir l'écran
	add_child(l)
	return l


func _merge(parts: Array) -> ArrayMesh:
	## parts : [[Mesh, Transform3D], ...] -> un seul maillage
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in parts:
		st.append_from(p[0], 0, p[1])
	st.generate_normals()
	return st.commit()


func _smoke(parent: Node3D, pos: Vector3) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.7
	sm.radial_segments = 6
	sm.rings = 3
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	sm.material = m
	p.mesh = sm
	p.amount = 14
	p.lifetime = 5.0
	p.preprocess = 5.0
	p.direction = Vector3(0, 1, 0)
	p.spread = 8.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.2
	p.gravity = Vector3(0.35, 0.12, 0.1)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 0.9
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.5))
	curve.add_point(Vector2(1, 2.4))
	p.scale_amount_curve = curve
	var g := Gradient.new()
	g.set_color(0, Color(0.75, 0.75, 0.75, 0.45))
	g.set_color(1, Color(0.85, 0.85, 0.88, 0.0))
	p.color_ramp = g
	p.position = pos
	parent.add_child(p)
	smokes.append(p)
	return p


# ---------------------------------------------------------------------------
# TERRAIN ET EAU
# ---------------------------------------------------------------------------

## Distance d'un point (x, z) à un segment [a, b] dans le plan.
func _seg_dist(x: float, z: float, a: Vector3, b: Vector3) -> float:
	var p := Vector2(x, z)
	var pa := Vector2(a.x, a.z)
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var t: float = clampf((p - pa).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(pa + ab * t)


func _build_terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 150
	var half: float = Geo.TERRAIN_HALF
	var step: float = half * 2.0 / n
	var sand := Color(0.84, 0.76, 0.55)
	var mud := Color(0.40, 0.34, 0.24)
	var grass := Color(0.36, 0.56, 0.27)
	var grass2 := Color(0.27, 0.46, 0.21)
	var rock := Color(0.48, 0.46, 0.42)
	var dirt := Color(0.55, 0.44, 0.30)
	# Sentiers : du centre de chaque village à son ponton et à son marché, et vers la maison de l'ancien
	var paths: Array = []
	for i in Geo.VILLAGE_ANGLES.size():
		var c := Geo.village_center(i)
		paths.append([c, Geo.ring(Geo.VILLAGE_ANGLES[i], 1.07)])
	var verts: Array = []
	for j in n + 1:
		var row: Array = []
		for i in n + 1:
			var x: float = -half + i * step
			var z: float = -half + j * step
			var h: float = Geo.height(x, z)
			var d: float = Geo.ell_d(x, z)
			var col: Color
			var g := 0.0
			if h < -0.6:
				col = mud.lerp(sand, clampf((h + 2.8) / 2.2, 0.0, 1.0))
			elif h < 0.45:
				col = sand
			else:
				var nz: float = Geo.noise().get_noise_2d(x * 3.0, z * 3.0) * 0.5 + 0.5
				col = grass.lerp(grass2, nz)
				g = 1.0
				if h > 3.5:
					var rk: float = clampf((h - 3.5) / 3.0, 0.0, 0.8)
					col = col.lerp(rock, rk)
					g = 1.0 - rk
				var sandy: float = clampf((0.9 - h) / 0.45, 0.0, 1.0)
				col = col.lerp(sand, sandy)
				g *= 1.0 - sandy
				# sentier qui fait le tour du lac (celui qu'empruntent les pêcheurs) et sentiers des villages
				var pd: float = absf(d - 1.32) * 26.0
				for seg in paths:
					pd = minf(pd, _seg_dist(x, z, seg[0], seg[1]))
				var pw: float = 1.0 - smoothstep(0.5, 1.3, pd)
				col = col.lerp(dirt, pw * 0.85)
				g *= 1.0 - pw
			row.append([Vector3(x, h, z), Color(col.r, col.g, col.b, g)])
		verts.append(row)
	for j in n:
		for i in n:
			var a: Array = verts[j][i]
			var b: Array = verts[j][i + 1]
			var c2: Array = verts[j + 1][i]
			var d2: Array = verts[j + 1][i + 1]
			for v in [a, b, c2, b, d2, c2]:
				st.set_color(v[1])
				st.add_vertex(v[0])
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = st.commit()
	terrain_mat = _shader_mat(TERRAIN_SHADER)
	mi.material_override = terrain_mat
	add_child(mi)


func _normal_noise(seed_: int, freq: float) -> NoiseTexture2D:
	var fn := FastNoiseLite.new()
	fn.seed = seed_
	fn.frequency = freq
	fn.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.as_normal_map = true
	tex.bump_strength = 6.0
	tex.noise = fn
	return tex


func _build_water() -> void:
	water = MeshInstance3D.new()
	water.name = "Lac"
	var pm := PlaneMesh.new()
	pm.size = Vector2(Geo.RX * 2.6, Geo.RZ * 2.6)
	pm.subdivide_width = 80
	pm.subdivide_depth = 60
	water.mesh = pm
	water_mat = _shader_mat(WATER_SHADER)
	water_mat.set_shader_parameter("ripple_a", _normal_noise(3, 0.02))
	water_mat.set_shader_parameter("ripple_b", _normal_noise(9, 0.035))
	water_mat.set_shader_parameter("rx", Geo.RX)
	water_mat.set_shader_parameter("rz", Geo.RZ)
	water.material_override = water_mat
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)


## Distance relative (ellipse) où le terrain affleure au niveau de l'eau, pour placer l'écume.
func _compute_shore(wl: float) -> float:
	var lo := 0.6
	var hi := 1.3
	for i in 24:
		var mid: float = (lo + hi) * 0.5
		var h := 0.0
		for a in [0.3, 1.9, 3.6, 5.1]:
			var p := Geo.ring(a, mid)
			h += Geo.height(p.x, p.z)
		if h / 4.0 < wl:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


# ---------------------------------------------------------------------------
# VILLAGES
# ---------------------------------------------------------------------------

func _build_village(i: int) -> void:
	var a: float = Geo.VILLAGE_ANGLES[i]
	var col: Color = Geo.VILLAGE_COLORS[i]
	var root := Node3D.new()
	root.name = sim.HAMLETS[i]
	add_child(root)
	var center := Geo.village_center(i)
	var r := RandomNumberGenerator.new()
	r.seed = 500 + i
	# Maisons en arc de cercle, derrière la place, tournées vers le lac
	var doors: Array[Vector3] = []
	for k in 5:
		var aa: float = a + (k - 2) * 0.11
		var p := Geo.on_ground(Geo.ring(aa, Geo.VILLAGE_D + 0.2 + (0.04 if k % 2 == 0 else 0.0)))
		var face: float = atan2(-p.x, -p.z)
		var house := Node3D.new()
		house.position = p
		house.rotation.y = face
		root.add_child(house)
		var w: float = 2.6 if k != 2 else 3.2
		var wall := Color(0.88, 0.82, 0.70).lerp(Color(0.78, 0.74, 0.68), r.randf())
		box(house, Vector3(w, 0.35, 2.5), Vector3(0, 0.12, 0), Color(0.5, 0.48, 0.44))     # soubassement en pierre
		box(house, Vector3(w, 1.9, 2.3), Vector3(0, 1.1, 0), wall)
		for cx in [-w * 0.5 + 0.08, w * 0.5 - 0.08]:                                       # colombages
			box(house, Vector3(0.12, 1.9, 2.34), Vector3(cx, 1.1, 0), Color(0.36, 0.25, 0.16))
		var roof := MeshInstance3D.new()
		var pr := PrismMesh.new()
		pr.size = Vector3(w + 0.5, 1.35, 2.75)
		roof.mesh = pr
		roof.material_override = mat(col.darkened(0.25).lerp(Color(0.35, 0.25, 0.2), 0.25))
		roof.position = Vector3(0, 2.72, 0)
		roof.rotation.y = PI / 2.0
		house.add_child(roof)
		box(house, Vector3(0.7, 1.25, 0.08), Vector3(0, 0.78, 1.17), Color(0.32, 0.21, 0.13))   # porte
		for wx in [-w * 0.3, w * 0.3]:                                                          # fenêtres
			var win := box(house, Vector3(0.5, 0.48, 0.06), Vector3(wx, 1.35, 1.17), Color.WHITE)
			win.material_override = window_mat
			box(house, Vector3(0.62, 0.08, 0.1), Vector3(wx, 1.08, 1.19), Color(0.36, 0.25, 0.16))
		# cheminée et fumée
		var chim := box(house, Vector3(0.4, 1.1, 0.4), Vector3(w * 0.28, 3.1, -0.45), Color(0.45, 0.42, 0.40))
		chim.name = "Cheminee"
		_smoke(house, Vector3(w * 0.28, 3.8, -0.45))
		doors.append(p + Vector3(sin(face), 0, cos(face)) * 2.0)
	houses.append(doors)
	# Clôture derrière les maisons
	var steps := 14
	for k in steps + 1:
		var aa: float = a - 0.36 + 0.72 * float(k) / steps
		var p := Geo.on_ground(Geo.ring(aa, Geo.VILLAGE_D + 0.36))
		box(root, Vector3(0.14, 1.1, 0.14), p + Vector3(0, 0.55, 0), Color(0.42, 0.31, 0.2))
		if k < steps:
			var q := Geo.on_ground(Geo.ring(a - 0.36 + 0.72 * float(k + 1) / steps, Geo.VILLAGE_D + 0.36))
			var mid: Vector3 = (p + q) * 0.5
			var len: float = p.distance_to(q)
			var yaw: float = atan2(q.x - p.x, q.z - p.z)
			for hy in [0.45, 0.85]:
				var rail := box(root, Vector3(0.07, 0.07, len), mid + Vector3(0, hy, 0), Color(0.48, 0.36, 0.24), yaw)
				rail.rotation.x = -atan2(q.y - p.y, len)
	# Mât et drapeau aux couleurs du village
	cyl(root, 0.07, 0.09, 5.0, center + Vector3(0, 2.5, 0), Color(0.5, 0.4, 0.3))
	var flag := box(root, Vector3(1.6, 0.9, 0.05), center + Vector3(0.85, 4.4, 0), col)
	flag.name = "Drapeau"
	var lbl := _label(sim.HAMLETS[i].to_upper(), center + Vector3(0, 6.6, 0), col.lightened(0.25), 72, 0.013)
	village_labels.append(lbl)
	# Ponton : de la berge vers le large, planches et pieux
	var base := Geo.ring(a, 1.07)
	base.y = Geo.DECK_Y
	var end := Geo.ring(a, 0.80)
	end.y = Geo.DECK_Y
	var dir: Vector3 = (end - base).normalized()
	var length: float = base.distance_to(end)
	var yaw_d: float = atan2(dir.x, dir.z)
	var planks: int = int(length / 0.45)
	for k in planks:
		var pp: Vector3 = base.lerp(end, (float(k) + 0.5) / planks)
		var shade: float = r.randf_range(-0.05, 0.05)
		box(root, Vector3(1.7, 0.12, 0.4), pp, Color(0.55 + shade, 0.40 + shade, 0.26 + shade), yaw_d)
	var nposts: int = int(length / 2.0)
	for k in nposts + 1:
		var pp: Vector3 = base.lerp(end, float(k) / maxf(nposts, 1))
		for side in [-0.75, 0.75]:
			var off: Vector3 = Vector3(dir.z, 0, -dir.x) * side
			cyl(root, 0.1, 0.11, 2.4, pp + off + Vector3(0, -0.9, 0), Color(0.36, 0.27, 0.18), 6)
	docks.append({"base": base, "end": end, "dir": dir})
	# Lanterne au bout du ponton
	var lp: Vector3 = end + Vector3(dir.z, 0, -dir.x) * 0.75
	cyl(root, 0.05, 0.06, 1.6, lp + Vector3(0, 0.8, 0), Color(0.3, 0.22, 0.15), 6)
	var lamp := MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = 0.16
	lm.height = 0.32
	lamp.mesh = lm
	lamp.material_override = lamp_mat
	lamp.position = lp + Vector3(0, 1.7, 0)
	root.add_child(lamp)
	var ol := OmniLight3D.new()
	ol.light_color = Color(1.0, 0.72, 0.4)
	ol.omni_range = 9.0
	ol.light_energy = 0.0
	ol.position = lp + Vector3(0, 1.8, 0)
	root.add_child(ol)
	lanterns.append(ol)
	# Tonneaux et caisses au pied du ponton
	for k in 3:
		var bp := Geo.on_ground(Geo.ring(a + 0.05 + k * 0.025, 1.12)) + Vector3(0, 0.4, 0)
		if k == 1:
			box(root, Vector3(0.7, 0.6, 0.7), bp - Vector3(0, 0.1, 0), Color(0.55, 0.42, 0.28), r.randf() * 3.0)
		else:
			cyl(root, 0.32, 0.3, 0.8, bp, Color(0.45, 0.32, 0.2), 10)
	# Étal du marché sur la place
	var mk: Vector3 = Geo.on_ground(Geo.ring(a + 0.16, Geo.VILLAGE_D - 0.02))
	markets.append(mk)
	var face_m: float = atan2(-mk.x, -mk.z)
	var stall := Node3D.new()
	stall.position = mk
	stall.rotation.y = face_m
	root.add_child(stall)
	box(stall, Vector3(2.4, 0.9, 1.0), Vector3(0, 0.45, 0), Color(0.6, 0.45, 0.3))
	box(stall, Vector3(2.9, 0.1, 1.7), Vector3(0, 2.15, 0), col.lightened(0.15))
	for sx in [-1.2, 1.2]:
		for sz in [-0.45, 0.45]:
			box(stall, Vector3(0.1, 2.1, 0.1), Vector3(sx, 1.05, sz), Color(0.4, 0.3, 0.2))
	box(stall, Vector3(1.8, 0.1, 0.6), Vector3(0, 0.95, 0), Color(0.72, 0.78, 0.82))
	for k in 5:
		var fish := box(stall, Vector3(0.12, 0.08, 0.38), Vector3(-0.7 + k * 0.35, 1.04, 0), Color(0.75, 0.78, 0.8))
		fish.rotation.y = 0.3 * (k % 2)
	# Séchoir à poissons
	var rk := Node3D.new()
	rk.position = Geo.on_ground(Geo.ring(a - 0.17, Geo.VILLAGE_D - 0.04))
	rk.rotation.y = face_m + 0.4
	root.add_child(rk)
	for sx in [-1.1, 1.1]:
		box(rk, Vector3(0.1, 1.9, 0.1), Vector3(sx, 0.95, 0), Color(0.42, 0.31, 0.2))
	box(rk, Vector3(2.4, 0.08, 0.08), Vector3(0, 1.85, 0), Color(0.42, 0.31, 0.2))
	for k in 7:
		box(rk, Vector3(0.1, 0.42, 0.05), Vector3(-0.9 + k * 0.3, 1.55, 0), Color(0.78, 0.62, 0.42).lerp(Color(0.7, 0.72, 0.74), float(k % 2)))


func _build_elder() -> void:
	var p := Geo.elder_pos()
	var root := Node3D.new()
	root.name = "MaisonAncien"
	root.position = p
	root.rotation.y = atan2(-p.x, -p.z)
	add_child(root)
	box(root, Vector3(4.6, 0.4, 3.8), Vector3(0, 0.15, 0), Color(0.5, 0.47, 0.43))
	box(root, Vector3(4.4, 2.6, 3.6), Vector3(0, 1.5, 0), Color(0.80, 0.73, 0.60))
	for cx in [-2.15, 2.15]:
		box(root, Vector3(0.15, 2.6, 3.65), Vector3(cx, 1.5, 0), Color(0.34, 0.23, 0.15))
	var roof := MeshInstance3D.new()
	var pr := PrismMesh.new()
	pr.size = Vector3(5.0, 1.8, 4.2)
	roof.mesh = pr
	roof.material_override = mat(Color(0.42, 0.21, 0.15))
	roof.position = Vector3(0, 3.7, 0)
	roof.rotation.y = PI / 2.0
	root.add_child(roof)
	box(root, Vector3(0.9, 1.5, 0.08), Vector3(0, 0.95, 1.81), Color(0.30, 0.2, 0.12))
	for wx in [-1.3, 1.3]:
		var win := box(root, Vector3(0.6, 0.55, 0.06), Vector3(wx, 1.7, 1.81), Color.WHITE)
		win.material_override = window_mat
	box(root, Vector3(0.45, 1.3, 0.45), Vector3(1.2, 4.2, -0.6), Color(0.45, 0.42, 0.40))
	_smoke(root, Vector3(1.2, 4.95, -0.6))
	# Rondins en cercle autour du feu du conseil
	for k in 8:
		var ang: float = TAU * k / 8.0
		var log_ := cyl(root, 0.22, 0.22, 1.3, Vector3(cos(ang) * 2.7, 0.22, 5.2 + sin(ang) * 2.7), Color(0.45, 0.32, 0.2), 8)
		log_.rotation = Vector3(PI / 2.0, -ang, 0)
	for k in 6:
		var ang2: float = TAU * k / 6.0
		var st := box(root, Vector3(0.35, 0.25, 0.3), Vector3(cos(ang2) * 0.65, 0.12, 5.2 + sin(ang2) * 0.65), Color(0.5, 0.5, 0.5), ang2)
		st.name = "Pierre"
	elder_light = OmniLight3D.new()
	elder_light.position = Vector3(0, 1.4, 5.2)
	elder_light.light_color = Color(1.0, 0.62, 0.3)
	elder_light.omni_range = 11.0
	elder_light.light_energy = 0.0
	root.add_child(elder_light)
	fire = CPUParticles3D.new()
	var fq := QuadMesh.new()
	fq.size = Vector2(0.5, 0.5)
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	fm.vertex_color_use_as_albedo = true
	fq.material = fm
	fire.mesh = fq
	fire.amount = 40
	fire.lifetime = 0.9
	fire.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fire.emission_sphere_radius = 0.35
	fire.direction = Vector3(0, 1, 0)
	fire.spread = 12.0
	fire.initial_velocity_min = 1.2
	fire.initial_velocity_max = 2.2
	fire.gravity = Vector3(0, 0.6, 0)
	var curve := Curve.new()
	curve.add_point(Vector2(0, 1.0))
	curve.add_point(Vector2(1, 0.2))
	fire.scale_amount_curve = curve
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.85, 0.4, 0.9))
	g.add_point(0.4, Color(1.0, 0.45, 0.12, 0.7))
	g.set_color(g.get_point_count() - 1, Color(0.3, 0.1, 0.05, 0.0))
	fire.color_ramp = g
	fire.position = Vector3(0, 0.25, 5.2)
	root.add_child(fire)
	elder_label = _label("Maison de l'ancien", p + Vector3(0, 6.6, 0), Color(0.95, 0.88, 0.75), 56, 0.012)


func council_spot(slot: int, total: int) -> Vector3:
	var p := Geo.elder_pos()
	var fwd := Vector3(-p.x, 0, -p.z).normalized()
	var c: Vector3 = p + fwd * 5.2
	var a: float = TAU * float(slot) / float(maxi(total, 1))
	return Geo.on_ground(c + Vector3(cos(a), 0, sin(a)) * 3.4)


func fire_pos() -> Vector3:
	var p := Geo.elder_pos()
	return Geo.on_ground(p + Vector3(-p.x, 0, -p.z).normalized() * 5.2)


# ---------------------------------------------------------------------------
# VÉGÉTATION ET ROCHERS
# ---------------------------------------------------------------------------

func _avoid_points() -> Array[Vector3]:
	var avoid: Array[Vector3] = []
	for i in Geo.VILLAGE_ANGLES.size():
		avoid.append(Geo.village_center(i))
		for da in [-0.22, -0.11, 0.0, 0.11, 0.22]:
			avoid.append(Geo.ring(Geo.VILLAGE_ANGLES[i] + da, Geo.VILLAGE_D + 0.2))
		avoid.append(Geo.ring(Geo.VILLAGE_ANGLES[i], 1.1))
	avoid.append(Geo.elder_pos())
	avoid.append(fire_pos())
	return avoid


func _free_spot(x: float, z: float, avoid: Array[Vector3], radius: float) -> bool:
	for a in avoid:
		if Vector2(x - a.x, z - a.z).length() < radius:
			return false
	return absf(Geo.ell_d(x, z) - 1.32) * 26.0 > 1.6   # pas sur le sentier du lac


func _multimesh(mesh: Mesh, transforms: Array, colors: Array, material: Material, shadows: bool = true) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for k in transforms.size():
		mm.set_instance_transform(k, transforms[k])
		mm.set_instance_color(k, colors[k] if k < colors.size() else Color.WHITE)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	_tree_mms.append(mm)
	_tree_counts.append(transforms.size())
	return mm


func _build_vegetation() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 11
	var avoid := _avoid_points()
	var pine_spots: Array = []
	var leafy_spots: Array = []
	var tries := 0
	while (pine_spots.size() < 130 or leafy_spots.size() < 100) and tries < 9000:
		tries += 1
		var x: float = r.randf_range(-Geo.TERRAIN_HALF + 3, Geo.TERRAIN_HALF - 3)
		var z: float = r.randf_range(-Geo.TERRAIN_HALF + 3, Geo.TERRAIN_HALF - 3)
		var d: float = Geo.ell_d(x, z)
		if d < 1.2 or not _free_spot(x, z, avoid, 7.0):
			continue
		var y: float = Geo.height(x, z)
		var s: float = r.randf_range(0.8, 1.5)
		var t := Transform3D(Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3(s, s * r.randf_range(0.9, 1.25), s)), Vector3(x, y, z))
		if (y > 2.5 or r.randf() < 0.45) and pine_spots.size() < 130:
			pine_spots.append(t)
		elif leafy_spots.size() < 100:
			leafy_spots.append(t)
	# Troncs (communs)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.13
	trunk.bottom_radius = 0.24
	trunk.height = 1.8
	trunk.radial_segments = 7
	var trunks: Array = []
	for t in pine_spots + leafy_spots:
		var tt: Transform3D = t
		trunks.append(Transform3D(tt.basis, tt.origin + tt.basis.y * 0.9))
	_multimesh(trunk, trunks, [], mat(Color(0.36, 0.26, 0.17)))
	# Résineux : trois cônes empilés
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 9
	var pine_mesh := _merge([
		[cone, Transform3D(Basis().scaled(Vector3(1.35, 1.7, 1.35)), Vector3(0, -0.9, 0))],
		[cone, Transform3D(Basis().scaled(Vector3(1.05, 1.5, 1.05)), Vector3(0, 0.1, 0))],
		[cone, Transform3D(Basis().scaled(Vector3(0.72, 1.3, 0.72)), Vector3(0, 1.0, 0))],
	])
	pine_mat = _shader_mat(PLANT_SHADER)
	pine_mat.set_shader_parameter("leaf", Color(0.16, 0.36, 0.22))
	pine_mat.set_shader_parameter("sway_height", 3.5)
	var crowns: Array = []
	var ccol: Array = []
	for t in pine_spots:
		var tt: Transform3D = t
		crowns.append(Transform3D(tt.basis, tt.origin + tt.basis.y * 2.9))
		ccol.append(Color(1, 1, 1).lerp(Color(0.8, 0.95, 0.85), r.randf()))
	_multimesh(pine_mesh, crowns, ccol, pine_mat)
	# Feuillus : couronne de sphères
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.radial_segments = 10
	sph.rings = 6
	var leafy_mesh := _merge([
		[sph, Transform3D(Basis().scaled(Vector3(1.3, 1.1, 1.3)), Vector3(0, 0, 0))],
		[sph, Transform3D(Basis().scaled(Vector3(0.9, 0.85, 0.9)), Vector3(0.7, 0.6, 0.3))],
		[sph, Transform3D(Basis().scaled(Vector3(0.85, 0.8, 0.85)), Vector3(-0.6, 0.5, -0.4))],
		[sph, Transform3D(Basis().scaled(Vector3(0.8, 0.75, 0.8)), Vector3(0.1, 0.9, -0.5))],
	])
	leaf_mat = _shader_mat(PLANT_SHADER)
	leaf_mat.set_shader_parameter("sway_height", 2.5)
	var lcrowns: Array = []
	var lcol: Array = []
	for t in leafy_spots:
		var tt: Transform3D = t
		lcrowns.append(Transform3D(tt.basis, tt.origin + tt.basis.y * 2.9))
		lcol.append(Color(1, 1, 1).lerp(Color(1.15, 0.85, 0.7), r.randf() * 0.6))
	_multimesh(leafy_mesh, lcrowns, lcol, leaf_mat)
	# Roseaux le long de la rive
	var reed := BoxMesh.new()
	reed.size = Vector3(0.05, 1.3, 0.05)
	reed_mat = _shader_mat(PLANT_SHADER)
	reed_mat.set_shader_parameter("sway", 2.5)
	reed_mat.set_shader_parameter("sway_height", 1.3)
	var reeds: Array = []
	var rcol: Array = []
	tries = 0
	while reeds.size() < 700 and tries < 20000:
		tries += 1
		var ang: float = r.randf() * TAU
		var dd: float = r.randf_range(0.93, 1.08)
		var p := Geo.ring(ang, dd)
		var h: float = Geo.height(p.x, p.z)
		if h < -0.5 or h > 0.35 or not _free_spot(p.x, p.z, avoid, 3.5):
			continue
		if Vector2(Geo.noise().get_noise_2d(p.x * 4.0, p.z * 4.0), 0).x < -0.05:
			continue   # en touffes
		var sc: float = r.randf_range(0.7, 1.4)
		var b := Basis(Vector3.UP, r.randf() * TAU).rotated(Vector3(1, 0, 0), r.randf_range(-0.15, 0.15)).scaled(Vector3(1, sc, 1))
		reeds.append(Transform3D(b, Vector3(p.x, h + 0.6 * sc, p.z)))
		rcol.append(Color(1, 1, 1).lerp(Color(1.2, 1.1, 0.8), r.randf() * 0.5))
	_multimesh(reed, reeds, rcol, reed_mat, false)
	# Touffes d'herbe
	var tuft := CylinderMesh.new()
	tuft.top_radius = 0.0
	tuft.bottom_radius = 0.16
	tuft.height = 0.55
	tuft.radial_segments = 4
	tuft.rings = 1
	grass_mat = _shader_mat(PLANT_SHADER)
	grass_mat.set_shader_parameter("sway", 1.6)
	grass_mat.set_shader_parameter("sway_height", 0.6)
	var tufts: Array = []
	var tcol: Array = []
	tries = 0
	while tufts.size() < 1600 and tries < 30000:
		tries += 1
		var x: float = r.randf_range(-45, 45)
		var z: float = r.randf_range(-38, 38)
		var d: float = Geo.ell_d(x, z)
		if d < 1.12 or d > 2.1 or not _free_spot(x, z, avoid, 3.0):
			continue
		var y: float = Geo.height(x, z)
		if y < 0.6:
			continue
		var sc2: float = r.randf_range(0.6, 1.3)
		tufts.append(Transform3D(Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3(sc2, sc2, sc2)), Vector3(x, y + 0.2 * sc2, z)))
		tcol.append(Color(1, 1, 1).lerp(Color(1.15, 1.1, 0.8), r.randf() * 0.5))
	_multimesh(tuft, tufts, tcol, grass_mat, false)
	grass_node = get_child(get_child_count() - 1)


func _build_rocks() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 77
	var avoid := _avoid_points()
	var rock := SphereMesh.new()
	rock.radius = 1.0
	rock.height = 2.0
	rock.radial_segments = 7
	rock.rings = 4
	var ts: Array = []
	var cs: Array = []
	var tries := 0
	while ts.size() < 70 and tries < 4000:
		tries += 1
		var ang: float = r.randf() * TAU
		var dd: float = r.randf_range(0.97, 2.4)
		var p := Geo.ring(ang, dd)
		if absf(p.x) > 66 or absf(p.z) > 66 or not _free_spot(p.x, p.z, avoid, 4.0):
			continue
		var s := Vector3(r.randf_range(0.5, 1.6), r.randf_range(0.35, 0.8), r.randf_range(0.5, 1.4))
		var b := Basis(Vector3.UP, r.randf() * TAU).rotated(Vector3(1, 0, 0), r.randf_range(-0.2, 0.2)).scaled(s)
		ts.append(Transform3D(b, Vector3(p.x, Geo.height(p.x, p.z) + s.y * 0.3, p.z)))
		var g: float = r.randf_range(0.42, 0.58)
		cs.append(Color(g, g * 0.98, g * 0.94))
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	_multimesh(rock, ts, cs, m)


# ---------------------------------------------------------------------------
# POISSONS, RONDS DANS L'EAU, OISEAUX
# ---------------------------------------------------------------------------

func _fish_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := 8
	var segs := 8
	var pts: Array = []
	for i in rings + 1:
		var t: float = float(i) / rings
		var z: float = lerpf(0.42, -0.32, t)
		var rad: float = sin(pow(t, 0.8) * PI) * 0.12
		var ring: Array = []
		for k in segs:
			var a: float = TAU * k / segs
			ring.append(Vector3(cos(a) * rad * 0.65, sin(a) * rad, z))
		pts.append(ring)
	for i in rings:
		for k in segs:
			var a0: Vector3 = pts[i][k]
			var a1: Vector3 = pts[i][(k + 1) % segs]
			var b0: Vector3 = pts[i + 1][k]
			var b1: Vector3 = pts[i + 1][(k + 1) % segs]
			for v in [a0, b0, a1, a1, b0, b1]:
				st.set_color(Color(1, 1, 1) if v.y > 0.0 else Color(1.25, 1.25, 1.2))
				st.add_vertex(v)
	# nageoire caudale
	for v in [Vector3(0, 0, -0.3), Vector3(0, 0.13, -0.5), Vector3(0, -0.13, -0.5)]:
		st.set_color(Color(0.9, 0.9, 0.9))
		st.add_vertex(v)
	for v in [Vector3(0, 0, -0.3), Vector3(0, -0.13, -0.5), Vector3(0, 0.13, -0.5)]:
		st.set_color(Color(0.9, 0.9, 0.9))
		st.add_vertex(v)
	st.generate_normals()
	return st.commit()


func _build_fish() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 23
	fish_mm = MultiMesh.new()
	fish_mm.transform_format = MultiMesh.TRANSFORM_3D
	fish_mm.use_colors = true
	fish_mm.mesh = _fish_mesh()
	fish_mm.instance_count = MAX_FISH
	for i in MAX_FISH:
		var a: float = r.randf() * TAU
		var d: float = sqrt(r.randf()) * 0.62
		var c := Geo.ring(a, d)
		_fish_data.append([c, r.randf_range(1.2, 4.5), r.randf_range(0.25, 0.7) * (1 if r.randf() < 0.5 else -1), r.randf() * TAU, r.randf_range(-0.55, -0.2), r.randf()])
		_fish_jumped.append(false)
		var silver := Color(0.62, 0.68, 0.66)
		var perch := Color(0.55, 0.6, 0.3)
		var orange := Color(0.95, 0.55, 0.2)
		fish_mm.set_instance_color(i, silver.lerp(perch, r.randf()).lerp(orange, 0.35 if r.randf() < 0.2 else 0.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Poissons"
	mmi.multimesh = fish_mm
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.3
	m.metallic = 0.3
	mmi.material_override = m
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _build_rings() -> void:
	ring_mm = MultiMesh.new()
	ring_mm.transform_format = MultiMesh.TRANSFORM_3D
	ring_mm.use_colors = true
	var tm := TorusMesh.new()
	tm.inner_radius = 0.9
	tm.outer_radius = 1.0
	tm.rings = 24
	tm.ring_segments = 3
	ring_mm.mesh = tm
	ring_mm.instance_count = MAX_RINGS
	ring_mm.visible_instance_count = 0
	for i in MAX_RINGS:
		_rings.append([Vector3.ZERO, 99.0])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Ronds"
	mmi.multimesh = ring_mm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	mmi.material_override = m
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	ring_mm.visible_instance_count = MAX_RINGS


func splash(p: Vector3, big: bool = false) -> void:
	_rings[_ring_next] = [Vector3(p.x, Geo.water_level + 0.08, p.z), 0.0 if big else 0.35]
	_ring_next = (_ring_next + 1) % MAX_RINGS


func _build_birds() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 31
	var white := mat(Color(0.95, 0.95, 0.93))
	var grey := mat(Color(0.55, 0.57, 0.6))
	for i in 9:
		var b := Node3D.new()
		add_child(b)
		var body := MeshInstance3D.new()
		var cm := CapsuleMesh.new()
		cm.radius = 0.12
		cm.height = 0.6
		body.mesh = cm
		body.rotation.x = PI / 2.0
		body.material_override = white
		b.add_child(body)
		var wings: Array = []
		for side in [-1.0, 1.0]:
			var pivot := Node3D.new()
			pivot.position = Vector3(side * 0.08, 0.02, 0)
			b.add_child(pivot)
			var w := MeshInstance3D.new()
			var wm := BoxMesh.new()
			wm.size = Vector3(0.75, 0.03, 0.26)
			w.mesh = wm
			w.position = Vector3(side * 0.38, 0, 0)
			w.material_override = grey if i % 3 == 0 else white
			pivot.add_child(w)
			wings.append(pivot)
		birds.append({"node": b, "wl": wings[0], "wr": wings[1], "c": Geo.ring(r.randf() * TAU, r.randf_range(0.0, 0.6)),
			"rad": r.randf_range(7.0, 18.0), "h": r.randf_range(9.0, 16.0), "v": r.randf_range(0.18, 0.32) * (1 if r.randf() < 0.5 else -1),
			"ph": r.randf() * TAU})


# ---------------------------------------------------------------------------
# QUALITÉ
# ---------------------------------------------------------------------------

func apply_quality(q: int) -> void:
	quality = clampi(q, 0, 2)
	var frac: float = [0.45, 0.75, 1.0][quality]
	for k in _tree_mms.size():
		_tree_mms[k].visible_instance_count = int(_tree_counts[k] * frac)
	if grass_node:
		grass_node.visible = quality >= 1
	for i in smokes.size():
		smokes[i].emitting = quality == 2 or (quality == 1 and i % 5 == 2)
	for b in birds:
		(b["node"] as Node3D).visible = quality >= 1


# ---------------------------------------------------------------------------
# MISE À JOUR À CHAQUE IMAGE
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if sim == null or sim.lake == null or atmo == null:
		return
	var ratio: float = clampf(sim.lake.ratio(), 0.0, 1.0)
	var t: float = Time.get_ticks_msec() / 1000.0
	var wl: float = Geo.water_level
	if absf(wl - _last_wl) > 0.005:
		_last_wl = wl
		_shore_d = _compute_shore(wl)
		water.position.y = wl
		water_mat.set_shader_parameter("shore_d", _shore_d)
	# Saisons et lumières
	var night: float = atmo.night
	_apply_season()
	water_mat.set_shader_parameter("sky_horizon", atmo.horizon_color)
	water_mat.set_shader_parameter("sky_zenith", atmo.zenith_color)
	water_mat.set_shader_parameter("rain", atmo.rain_amount)
	water_mat.set_shader_parameter("night", night)
	water_mat.set_shader_parameter("murk", clampf(1.0 - ratio * 2.4, 0.0, 0.85))
	var dusk: float = clampf(night * 1.2 + (0.3 if atmo.day_frac > 0.76 else 0.0) + atmo.rain_amount * 0.3, 0.0, 1.0)
	window_mat.emission_energy_multiplier = 2.4 * dusk
	lamp_mat.emission_energy_multiplier = 0.2 + 3.0 * dusk
	for l in lanterns:
		l.light_energy = 1.3 * dusk
	# Feu du conseil : braises le jour, flammes le soir, grand feu pendant le conseil
	var council_day: bool = sim.current_day() % maxi(1, int(sim.params["council_every"])) == 0
	var council: bool = sim.council_running or (sim.params["communication"] != "aucune" and council_day and sim.day_fraction() > 0.72 and sim.day_fraction() < 0.97 and sim.started)
	var fire_level: float = 1.0 if council else (0.55 * dusk)
	fire.emitting = fire_level > 0.15 and atmo.quality >= 1
	var want_amount: int = 40 if council else 22
	if fire.amount != want_amount:
		fire.amount = want_amount
	var want_label: String = "Maison de l'ancien\nConseil en cours" if council else "Maison de l'ancien"
	if elder_label.text != want_label:
		elder_label.text = want_label
	elder_light.light_energy = lerpf(elder_light.light_energy, (2.6 + sin(t * 9.0) * 0.25 + sin(t * 23.0) * 0.15) * fire_level, 0.15)
	# Poissons : leur nombre suit le stock ; certains sautent et laissent des ronds
	var n: int = int(round(ratio * MAX_FISH))
	fish_mm.visible_instance_count = n
	for i in n:
		var fd: Array = _fish_data[i]
		var c: Vector3 = fd[0]
		var rad: float = fd[1]
		var ang: float = float(fd[3]) + t * float(fd[2])
		var p := c + Vector3(cos(ang) * rad, wl + float(fd[4]), sin(ang) * rad * 0.8)
		var tangent := Vector3(-sin(ang), 0, cos(ang) * 0.8) * signf(float(fd[2]))
		var pitch := 0.0
		var jump: float = fmod(t * 0.09 + float(fd[5]) * 9.0, 1.0)
		if i % 5 == 0 and jump < 0.06:
			var k: float = jump / 0.06
			p.y = wl + sin(k * PI) * 1.3 - 0.1
			pitch = lerpf(-0.9, 0.9, k)
			if not _fish_jumped[i] and k > 0.85:
				_fish_jumped[i] = true
				splash(p, true)
		elif i % 5 == 0:
			_fish_jumped[i] = false
		var basis := Basis.looking_at(tangent.normalized(), Vector3.UP).rotated(Basis.looking_at(tangent.normalized(), Vector3.UP).x, pitch).scaled(Vector3(1.9, 1.9, 1.9))
		fish_mm.set_instance_transform(i, Transform3D(basis, p))
	# Pluie : gouttes qui font des ronds sur l'eau
	if atmo.rain_amount > 0.3:
		_rain_acc += delta * 18.0 * atmo.rain_amount
		while _rain_acc > 1.0:
			_rain_acc -= 1.0
			splash(Geo.ring(randf() * TAU, sqrt(randf()) * (_shore_d - 0.05)))
	for i in MAX_RINGS:
		var rg: Array = _rings[i]
		rg[1] = float(rg[1]) + delta
		var age: float = rg[1]
		if age > 1.6:
			ring_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(0.001, 0.001, 0.001)), Vector3(0, -50, 0)))
			continue
		var s: float = 0.2 + age * 1.3
		ring_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(s, 0.05, s)), rg[0]))
		ring_mm.set_instance_color(i, Color(0.9, 0.95, 1.0, (1.0 - age / 1.6) * 0.55 * (1.0 - night * 0.6)))
	# Oiseaux : absents la nuit et sous la pluie
	var show_birds: bool = night < 0.5 and atmo.rain_amount < 0.5 and quality >= 1
	for b in birds:
		var node: Node3D = b["node"]
		node.visible = show_birds
		if not show_birds:
			continue
		var a: float = float(b["ph"]) + t * float(b["v"])
		var cc: Vector3 = b["c"]
		var pos := cc + Vector3(cos(a) * float(b["rad"]), float(b["h"]) + sin(t * 0.7 + float(b["ph"])) * 1.2, sin(a) * float(b["rad"]) * 0.8)
		var tang := Vector3(-sin(a), 0, cos(a) * 0.8) * signf(float(b["v"]))
		node.global_position = pos
		node.look_at(pos + tang, Vector3.UP)
		node.rotate_object_local(Vector3(0, 0, 1), -signf(float(b["v"])) * 0.25)
		var flap: float = sin(t * 7.0 + float(b["ph"])) * 0.55 if fmod(t * 0.2 + float(b["ph"]), 1.0) < 0.6 else 0.08
		(b["wl"] as Node3D).rotation.z = flap
		(b["wr"] as Node3D).rotation.z = -flap


func _apply_season() -> void:
	# Couleurs par saison : [herbe (multiplicateur), feuillage, roseaux, feuilles tombées]
	var sp: float = atmo.season_pos
	var grass_t := [Vector3(1.0, 1.08, 0.95), Vector3(1.12, 1.02, 0.72), Vector3(1.25, 0.95, 0.62), Vector3(0.95, 0.92, 0.85)]
	var leaf_c := [Color(0.38, 0.62, 0.26), Color(0.24, 0.48, 0.2), Color(0.85, 0.45, 0.14), Color(0.42, 0.36, 0.3)]
	var reed_c := [Color(0.42, 0.55, 0.28), Color(0.48, 0.55, 0.26), Color(0.66, 0.55, 0.3), Color(0.6, 0.52, 0.38)]
	var i0: int = int(floor(sp)) % 4
	var i1: int = (i0 + 1) % 4
	var f: float = smoothstep(0.75, 1.0, sp - floor(sp))   # transition sur la fin de chaque saison
	var gt: Vector3 = (grass_t[i0] as Vector3).lerp(grass_t[i1], f)
	var lc: Color = (leaf_c[i0] as Color).lerp(leaf_c[i1], f)
	var rc: Color = (reed_c[i0] as Color).lerp(reed_c[i1], f)
	var bare: float = (1.0 if i0 == 3 else 0.0) * (1.0 - f) + (1.0 if i1 == 3 else 0.0) * f
	var snow: float = atmo.snow_cover
	terrain_mat.set_shader_parameter("grass_tint", Color(gt.x, gt.y, gt.z))
	terrain_mat.set_shader_parameter("snow", snow)
	terrain_mat.set_shader_parameter("dryness", atmo.dryness)
	terrain_mat.set_shader_parameter("water_level", Geo.water_level)
	leaf_mat.set_shader_parameter("leaf", lc.lerp(Color(0.6, 0.55, 0.3), atmo.dryness * 0.5))
	leaf_mat.set_shader_parameter("bare", bare * 0.85)
	leaf_mat.set_shader_parameter("snow", snow)
	pine_mat.set_shader_parameter("snow", snow)
	reed_mat.set_shader_parameter("leaf", rc)
	grass_mat.set_shader_parameter("leaf", Color(0.36 * gt.x, 0.58 * gt.y, 0.27 * gt.z).lerp(Color(0.6, 0.55, 0.32), atmo.dryness * 0.6))
	grass_mat.set_shader_parameter("snow", snow)
	var wind: float = 1.0 + atmo.rain_amount * 1.2
	for m in [leaf_mat, pine_mat]:
		m.set_shader_parameter("sway", wind)
	water_mat.set_shader_parameter("winter", snow)


func update_village_labels() -> void:
	for i in village_labels.size():
		var n := 0
		var kg := 0.0
		for f in sim.fishers:
			if f.village_index == i:
				n += 1
				kg += f.actual_today
		var txt := "%s\n%d pêcheur%s · %d kg aujourd'hui" % [sim.HAMLETS[i].to_upper(), n, "s" if n > 1 else "", int(kg)]
		if bool(sim.params["use_llm"]):
			txt += "\nIA : " + sim.llm.label(str(sim.llm.assignment.get(sim.HAMLETS[i], LLMClient.HEURISTIC)))
		village_labels[i].text = txt
