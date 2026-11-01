class_name Geo
extends RefCounted
## Géographie de la vallée : forme du lac, relief, emplacement des villages, chemins à pied.
## Le lac est une ellipse centrée sur l'origine ; la surface de l'eau est à y = 0.

const RX := 26.0                ## demi-axe est-ouest du lac
const RZ := 19.0                ## demi-axe nord-sud du lac
const VILLAGE_D := 1.42         ## distance relative des places de village
const VILLAGE_ANGLES: Array[float] = [-PI / 2.0, 0.0, PI / 2.0, PI]  ## Ostrel N, Bramois E, Tilque S, Hennad O
const VILLAGE_COLORS: Array[Color] = [Color("d9534f"), Color("3d7fd9"), Color("e3b23c"), Color("4caf6a")]
const ELDER_ANGLE := PI * 0.75
const ELDER_D := 1.5
const DECK_Y := 0.45
const TERRAIN_HALF := 70.0

static var _noise: FastNoiseLite
static var water_level: float = 0.0   ## niveau de l'eau (baisse pendant une sécheresse)


static func noise() -> FastNoiseLite:
	if _noise == null:
		_noise = FastNoiseLite.new()
		_noise.seed = 7
		_noise.frequency = 0.035
		_noise.fractal_octaves = 3
	return _noise


static func ell_d(x: float, z: float) -> float:
	return sqrt((x / RX) * (x / RX) + (z / RZ) * (z / RZ))


static func angle_of(p: Vector3) -> float:
	return atan2(p.z / RZ, p.x / RX)


static func ring(angle: float, d: float) -> Vector3:
	return Vector3(cos(angle) * RX * d, 0.0, sin(angle) * RZ * d)


static func village_center(i: int) -> Vector3:
	var p := ring(VILLAGE_ANGLES[i], VILLAGE_D)
	p.y = height(p.x, p.z)
	return p


static func elder_pos() -> Vector3:
	var p := ring(ELDER_ANGLE, ELDER_D)
	p.y = height(p.x, p.z)
	return p


static func _smooth(e0: float, e1: float, x: float) -> float:
	var t: float = clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Altitude du terrain : cuvette sous l'eau, plage, puis collines vers les bords.
static func height(x: float, z: float) -> float:
	var d: float = ell_d(x, z)
	var h: float
	if d < 1.0:
		h = -2.6 * (1.0 - d * d) - 0.25
	else:
		h = lerpf(-0.25, 1.0, _smooth(1.0, 1.22, d))
		h += maxf(0.0, d - 1.75) * 6.0
	h += noise().get_noise_2d(x, z) * 2.2 * _smooth(1.2, 1.9, d)
	# Terre-pleins plats pour les villages et la maison de l'ancien
	var flats: Array[Vector3] = []
	for a in VILLAGE_ANGLES:
		flats.append(ring(a, VILLAGE_D + 0.08))
	flats.append(ring(ELDER_ANGLE, ELDER_D))
	for c in flats:
		var dist: float = Vector2(x - c.x, z - c.z).length()
		var w: float = 1.0 - _smooth(7.0, 11.0, dist)
		if w > 0.0 and d > 1.02:
			h = lerpf(h, 1.0, w)
	return h


static func on_ground(p: Vector3) -> Vector3:
	return Vector3(p.x, maxf(height(p.x, p.z), 0.0), p.z)


## Chemin à pied d'un point de la rive à un autre, en contournant le lac par la berge.
static func land_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var a0: float = angle_of(from)
	var a1: float = angle_of(to)
	var da: float = wrapf(a1 - a0, -PI, PI)
	if absf(da) > 0.35:
		var steps: int = int(ceil(absf(da) / 0.22))
		for i in range(1, steps):
			var a: float = a0 + da * float(i) / float(steps)
			pts.append(on_ground(ring(a, 1.32)))
	pts.append(to)
	return pts
