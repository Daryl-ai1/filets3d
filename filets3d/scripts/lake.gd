class_name Lake
extends RefCounted
## Le lac de Vellmor : croissance logistique continue avec effet Allee.
## En dessous du seuil (allee_fraction * capacité), le lac ne se repeuple plus : il décline.

var capacity: float = 10000.0        ## kg de poisson quand le lac est plein
var stock: float = 8000.0            ## kg actuellement dans le lac
var regen_rate: float = 0.30         ## taux de repeuplement intrinsèque (par jour)
var allee_fraction: float = 0.08     ## seuil d'effondrement (fraction de la capacité)
var max_take_fraction: float = 0.06  ## une sortie ne peut ramener plus de 6 % du stock (densité)


func growth(s: float) -> float:
	var a: float = allee_fraction * capacity
	var f: float = clampf((s - a) / a, -1.0, 1.0)
	return regen_rate * s * (1.0 - s / capacity) * f


## Fait évoluer le lac de dt jours (intégration par petits pas).
func advance(dt_days: float, harvest_rate: float = 0.0) -> void:
	var steps: int = maxi(1, int(ceil(dt_days / 0.01)))
	var h: float = dt_days / float(steps)
	for i in steps:
		stock = clampf(stock + (growth(stock) - harvest_rate) * h, 0.0, capacity)


## Prélève une quantité ; renvoie ce qui a réellement été pris.
func take(amount: float) -> float:
	var got: float = clampf(amount, 0.0, stock * max_take_fraction)
	stock -= got
	return got


## Rendement maximal durable (atteint à mi-capacité).
func msy() -> float:
	return regen_rate * capacity / 4.0


func threshold() -> float:
	return allee_fraction * capacity


func ratio() -> float:
	return stock / capacity
