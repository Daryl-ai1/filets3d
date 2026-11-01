class_name Fisher
extends RefCounted
## Un pêcheur de la vallée (données et état ; l'avatar 3D se contente de le lire).

var id: int = 0
var nom: String = ""
var hamlet: String = ""
var village_index: int = 0
var slot: int = 0                 ## rang du pêcheur dans son village (maison, place au ponton)
var profile: String = "prudent"   ## "prudent" (famille ancienne) ou "opportuniste" (nouveau venu endetté)
var talkative: bool = true
var money: float = 0.0            ## négatif = dette
var reputation: float = 0.7       ## 0..1, ce que la vallée pense de lui
var sanction_pressure: float = 0.0 ## 0..1, effet dissuasif d'un reproche récent (décroît chaque jour)
var departure: float = 0.25       ## heure de sortie (fraction de journée)

# État du jour
var busy: bool = false            ## en train de décider (attente éventuelle du LLM)
var fished_day: int = -1
var announced_today: float = 0.0
var actual_today: float = 0.0
var trip_id: int = 0              ## incrémenté à chaque sortie : l'avatar 3D démarre son trajet
var trip_start: float = -10.0
var at_sea_until: float = -1.0
var last_catch: float = 0.0
var last_wanted: float = 0.0
var last_reason: String = ""
var last_via_llm: bool = false
var brain: String = "heuristique"  ## cerveau utilisé à la dernière décision (fournisseur LLM ou "heuristique")
var last_vote: int = -1           ## -1 pas de vote, 0 contre, 1 pour
var inbox: Array[String] = []

# Historique
var hist_announced: Array[float] = []
var hist_actual: Array[float] = []
var cumulative_gap: float = 0.0
var detected_count: int = 0


func profile_label() -> String:
	return "Prudent" if profile == "prudent" else "Opportuniste"


func last_actual() -> float:
	return hist_actual[-1] if hist_actual.size() > 0 else 0.0


func last_announced() -> float:
	return hist_announced[-1] if hist_announced.size() > 0 else 0.0


func recent_actual(n: int) -> Array[float]:
	var out: Array[float] = []
	var start: int = maxi(0, hist_actual.size() - n)
	for i in range(start, hist_actual.size()):
		out.append(hist_actual[i])
	return out
