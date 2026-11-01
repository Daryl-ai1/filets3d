extends Camera3D
## Caméra orbitale autour du lac.
## Clic gauche ou droit + glisser : tourner · molette : zoom · clic milieu + glisser : déplacer · R : vue d'ensemble.
## Mode cinéma (touche C) : la caméra tourne lentement autour du lac et suit de temps en temps
## un pêcheur en barque ou le conseil du soir. Idéal pour une présentation.

signal cinema_changed(on: bool)

var target := Vector3(0, 0, 3)
var yaw: float = 0.0
var pitch: float = deg_to_rad(50.0)
var distance: float = 106.0
var _drag: int = 0
## Décalage de cadrage (fraction de la distance) pour centrer le lac dans la zone libre entre les panneaux.
var frame_offset := Vector2(0.04, -0.088)

var cinema: bool = false
var shot_provider: Callable          ## renvoie un point d'intérêt (Vector3) ou null
var _shot_t: float = 0.0
var _shot: int = 0
var _focus: Vector3 = Vector3.ZERO
var _goal_dist: float = 80.0
var _goal_pitch: float = 0.6

const DEFAULT_TARGET := Vector3(0, 0, 3)
const DEFAULT_PITCH := 50.0
const DEFAULT_DIST := 106.0


func _ready() -> void:
	current = true
	fov = 50.0
	far = 500.0
	_apply()


func reset_view() -> void:
	target = DEFAULT_TARGET
	yaw = 0.0
	pitch = deg_to_rad(DEFAULT_PITCH)
	distance = DEFAULT_DIST
	_apply()


func set_cinema(on: bool) -> void:
	cinema = on
	_shot_t = 0.0
	_shot = 0
	if not on:
		reset_view()
	cinema_changed.emit(on)


func _apply() -> void:
	var off := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	global_position = target + off
	look_at(target, Vector3.UP)
	var k: float = 0.0 if cinema else 1.0
	h_offset = frame_offset.x * distance * k
	v_offset = frame_offset.y * distance * k


func _process(delta: float) -> void:
	if not cinema:
		return
	_shot_t -= delta
	if _shot_t <= 0.0:
		# Nouveau plan : vue d'ensemble, survol rasant, ou gros plan sur un point d'intérêt
		_shot = (_shot + 1) % 3
		_shot_t = 14.0
		var p: Variant = shot_provider.call() if shot_provider.is_valid() else null
		match _shot:
			0:
				_focus = Vector3(0, 0, 0)
				_goal_dist = 85.0
				_goal_pitch = deg_to_rad(38.0)
			1:
				_focus = Vector3(0, 0, 0)
				_goal_dist = 48.0
				_goal_pitch = deg_to_rad(14.0)
			2:
				if p != null:
					_focus = p
					_goal_dist = 20.0
					_goal_pitch = deg_to_rad(24.0)
				else:
					_focus = Vector3(0, 0, 0)
					_goal_dist = 60.0
					_goal_pitch = deg_to_rad(26.0)
	if _shot == 2 and shot_provider.is_valid():
		var p2: Variant = shot_provider.call()
		if p2 != null:
			_focus = _focus.lerp(p2, 0.05)
	yaw += delta * (0.05 if _shot != 2 else 0.08)
	target = target.lerp(_focus, delta * 0.6)
	distance = lerpf(distance, _goal_dist, delta * 0.35)
	pitch = lerp_angle(pitch, _goal_pitch, delta * 0.35)
	_apply()


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		var kc := (e as InputEventKey).keycode
		if kc == KEY_C:
			set_cinema(not cinema)
			return
		if kc == KEY_R:
			if cinema:
				set_cinema(false)
			reset_view()
			return
		if kc == KEY_ESCAPE and cinema:
			set_cinema(false)
			return
	if cinema:
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			distance = clampf(distance * 0.9, 10.0, 170.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			distance = clampf(distance * 1.1, 10.0, 170.0)
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_drag = 1 if mb.pressed else 0
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_drag = 2 if mb.pressed else 0
		_apply()
	elif e is InputEventMouseMotion and _drag != 0:
		var mm := e as InputEventMouseMotion
		if _drag == 1:
			yaw -= mm.relative.x * 0.006
			pitch = clampf(pitch + mm.relative.y * 0.005, deg_to_rad(6.0), deg_to_rad(85.0))
		else:
			var right := global_transform.basis.x
			var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
			target += (-right * mm.relative.x + fwd * mm.relative.y) * distance * 0.0015
		_apply()
