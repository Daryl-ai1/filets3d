class_name SeriesChart
extends Control
## Petit graphique générique : courbes, barres, lignes horizontales de référence, marqueurs verticaux.
## Les données sont fournies par l'interface à partir des vraies variables de la simulation.

var title: String = ""
var y_min: float = 0.0
var y_max: float = 1.0
var y_suffix: String = ""
var x_max: float = 10.0
var series: Array = []    ## {name, color, pts: PackedVector2Array, width, bars:bool, bar_w}
var hlines: Array = []    ## {y, color, label}
var vmarks: Array = []    ## {x, color, label}

const C_BG := Color(0.07, 0.10, 0.13, 0.95)
const C_GRID := Color(1, 1, 1, 0.07)
const C_TEXT := Color("dbe4ea")
const C_MUTED := Color("93a4af")


func _ready() -> void:
	custom_minimum_size = Vector2(200, 150)
	mouse_filter = Control.MOUSE_FILTER_PASS


func _xp(x: float, x0: float, w: float) -> float:
	return x0 + clampf(x / maxf(x_max, 0.001), 0.0, 1.0) * w


func _yp(y: float, y0: float, h: float) -> float:
	return y0 + h - clampf((y - y_min) / maxf(y_max - y_min, 0.0001), 0.0, 1.0) * h


func _draw() -> void:
	var font := ThemeDB.fallback_font
	draw_style_box(_bg(), Rect2(Vector2.ZERO, size))
	draw_string(font, Vector2(10, 18), title, HORIZONTAL_ALIGNMENT_LEFT, size.x - 20, 13, C_TEXT)
	var x0 := 46.0
	var y0 := 44.0
	var w: float = size.x - x0 - 12.0
	var h: float = size.y - y0 - 22.0
	if w < 20 or h < 20:
		return
	# Grille et graduations
	for i in 5:
		var v: float = y_min + (y_max - y_min) * i / 4.0
		var y: float = _yp(v, y0, h)
		draw_line(Vector2(x0, y), Vector2(x0 + w, y), C_GRID, 1)
		draw_string(font, Vector2(4, y + 4), _fmt(v), HORIZONTAL_ALIGNMENT_RIGHT, x0 - 8, 10, C_MUTED)
	var step: int = maxi(1, int(ceil(x_max / 8.0)))
	var d := 0
	while d <= int(x_max):
		draw_string(font, Vector2(_xp(d, x0, w) - 8, size.y - 6), "J%d" % d, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, C_MUTED)
		d += step
	# Références
	for hl in hlines:
		var y: float = _yp(float(hl["y"]), y0, h)
		draw_dashed_line(Vector2(x0, y), Vector2(x0 + w, y), Color(hl["color"], 0.8), 1.0, 5.0)
		draw_string(font, Vector2(x0 + w - 150, y - 3), str(hl["label"]), HORIZONTAL_ALIGNMENT_RIGHT, 148, 10, hl["color"])
	var row := 0
	for vm in vmarks:
		var x: float = _xp(float(vm["x"]), x0, w)
		draw_line(Vector2(x, y0), Vector2(x, y0 + h), Color(vm["color"], 0.6), 1.0)
		draw_string(font, Vector2(x + 2, y0 + 10 + (row % 3) * 11), str(vm["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, vm["color"])
		row += 1
	# Séries
	for s in series:
		var pts: PackedVector2Array = s["pts"]
		var col: Color = s["color"]
		if s.get("bars", false):
			var bw: float = maxf(1.0, w / maxf(x_max, 1.0) * float(s.get("bar_w", 0.7)))
			for p in pts:
				var x: float = _xp(p.x, x0, w)
				var top: float = _yp(p.y, y0, h)
				draw_rect(Rect2(x - bw * 0.5, top, bw, y0 + h - top), Color(col, 0.8))
		else:
			if pts.size() >= 2:
				var out := PackedVector2Array()
				var stride: int = maxi(1, pts.size() / int(maxf(w, 1.0)))
				for i in range(0, pts.size(), stride):
					out.append(Vector2(_xp(pts[i].x, x0, w), _yp(pts[i].y, y0, h)))
				out.append(Vector2(_xp(pts[-1].x, x0, w), _yp(pts[-1].y, y0, h)))
				draw_polyline(out, col, float(s.get("width", 2.0)), true)
			if pts.size() >= 1:
				draw_circle(Vector2(_xp(pts[-1].x, x0, w), _yp(pts[-1].y, y0, h)), 3.0, col)
	# Légende
	var lx: float = 10.0
	for s in series:
		var nm: String = str(s["name"])
		if nm == "":
			continue
		draw_rect(Rect2(lx, 27, 10, 6), s["color"])
		draw_string(font, Vector2(lx + 14, 34), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, C_TEXT)
		lx += 22 + font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	if series.is_empty() or (series[0]["pts"] as PackedVector2Array).is_empty():
		draw_string(font, Vector2(x0 + 10, y0 + h * 0.5), "En attente des premières journées…", HORIZONTAL_ALIGNMENT_LEFT, w - 20, 11, C_MUTED)


func _fmt(v: float) -> String:
	if absf(y_max) >= 1000:
		return "%.1fk%s" % [v / 1000.0, y_suffix]
	return "%d%s" % [int(round(v)), y_suffix]


func _bg() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_BG
	sb.set_corner_radius_all(6)
	return sb
