# Choix techniques

Chaque choix est présenté avec les options envisagées, la décision retenue et les mesures qui l'appuient. Les mesures ont été faites sur la machine de développement (Windows 11, Intel Core i5-12450HX 8 cœurs / 12 fils, NVIDIA GeForce RTX 2050 4 Go), avec Godot 4.7.2 et Ollama 0.40.22.

## 1. Un seul processus Godot, moteur séparé de l'affichage

- **Options :** (a) simulation en Python + visualisation Godot reliées par un bus de messages ; (b) tout en Godot, moteur découplé de l'affichage par des signaux.
- **Décision :** (b). `simulation.gd` ne connaît ni la 3D ni l'interface ; il émet des signaux ([contrat d'événements](contrat_evenements.md)).
- **Pourquoi :** une seule installation pour le jury (Godot, sans Python ni broker), aucun décalage entre deux processus, et le moteur reste testable sans fenêtre.
- **Mesure :** les scripts `tests/run_headless.gd`, `tests/record_run.gd` et `tests/replay_run.gd` font tourner le moteur sans aucun affichage ; le rejeu d'un run de 10 jours prend quelques secondes (voir § 7).

## 2. Agents à règles fixes comme référence, LLM en option par village

- **Options :** (a) tous les agents en LLM ; (b) règles fixes seulement ; (c) un cerveau par village, LLM ou règles.
- **Décision :** (c). Chaque village reçoit un fournisseur dans le `.env` (`VILLAGE_TILQUE=ollama`, `heuristique`…). Quand un LLM décide, le moteur calcule aussi en parallèle ce que les règles fixes auraient décidé, avec un générateur aléatoire séparé (`prise_si_regles_kg`).
- **Pourquoi :** répondre à « le LLM raisonne-t-il ou imite-t-il ? » exige un témoin. Un village `heuristique` sert de groupe de contrôle, et le lac témoin (prélèvement fixe à 80 % du RMD) sépare l'effet des comportements de celui des paramètres.
- **Mesure :** avec les seules règles fixes (12 pêcheurs, 80 jours, graines 42 à 44), A s'effondre (0 %), B reste durable (62 à 68 %), C reste fragile (33 à 45 %). Les paramètres du lac ne suffisent donc pas à expliquer l'issue : l'institution la change.

## 3. Une API unique au format OpenAI, plusieurs fournisseurs gratuits

- **Options :** un client par fournisseur, ou le format commun `chat/completions` que Groq, Gemini (point d'accès compatible), Mistral, OpenRouter et Ollama acceptent tous.
- **Décision :** format commun, avec `response_format: json_object`. Les options refusées par un modèle (`response_format`, `reasoning_effort`) sont retirées automatiquement après une erreur 400.
- **Mesures (quotas gratuits constatés) :**

| Fournisseur | Constat | Conséquence |
|---|---|---|
| Groq | **100 requêtes par jour et par modèle** (en-tête `x-ratelimit-limit-requests: 100`) | budget par partie (`LLM_MAX_CALLS`), 1 pêcheur par village pour une démonstration, changer de modèle Groq quand un quota est épuisé |
| Groq `qwen/qwen3.8-27b` | **1 000 tokens de sortie par minute**, et la valeur `max_tokens` demandée est comptée d'avance : avec `max_tokens = 1200`, chaque requête était refusée (« Requested 1050 ») et le fournisseur se mettait en pause après 3 échecs | pour ce modèle : `max_tokens = 250`, 4 requêtes par minute, réflexion désactivée (`reasoning_effort: none`) ; une décision JSON fait ~80 tokens et arrive en 0,8 s |
| Gemini | quota gratuit épuisé (« You exceeded your current quota ») sur la période de test | le village bascule sur les règles de secours, signalé dans le journal |
| Mistral | 402 « You need a subscription » tant que l'offre gratuite n'est pas activée | documenté dans le README |
| Ollama (local) | aucun quota, mais dépend du matériel (§ 5) | utilisé pour un village |

- **Budget :** une journée coûte 2 appels par pêcheur (décision + conseil). Avec 4 pêcheurs (1 par village), 3 villages sur Groq consomment 6 appels par jour : 100 requêtes ≈ 16 jours simulés par modèle Groq.

## 4. Adresse d'Ollama : `127.0.0.1` plutôt que `localhost`

- **Constat :** sous Windows, `localhost` se résout d'abord en IPv6 `::1`, alors qu'Ollama n'écoute qu'en IPv4.
- **Mesures :** `http://[::1]:11434` → échec après 2,05 s ; `http://127.0.0.1:11434` → réponse en 0,008 s. Le test de connexion du jeu passait de **31,7 s** à **0,7 s** après correction.
- **Décision :** point d'accès par défaut `http://127.0.0.1:11434/v1/chat/completions`.

## 5. Ollama et le rendu 3D se partagent la carte graphique

- **Constat :** pendant le rendu, Godot occupait la carte graphique à **100 %** (`nvidia-smi`). Le modèle `llama3.2:3b` chargé sur la carte graphique ne répondait plus (aucune réponse en 120 s).
- **Mesures :**

| Configuration | Temps de réponse mesuré |
|---|---|
| `llama3.2:3b` sur carte graphique, sans le jeu | 0,8 s (14 s au premier chargement) |
| `llama3.2:3b` sur carte graphique, jeu ouvert | > 120 s (abandon) |
| `llama3.2-cpu` (même modèle, `num_gpu 0`), jeu ouvert | 6,7 s au premier appel, 8,3 s pour une vraie décision |
| `llama3.2-cpu` en partie, décisions / paroles au conseil | 6 à 17 s / 17 à 24 s |

- **Décisions :**
  1. une variante `llama3.2-cpu` (Modelfile : `FROM llama3.2:3b` + `PARAMETER num_gpu 0`) qui laisse la carte graphique au rendu ;
  2. `keep_alive: 30m` et un préchargement du modèle au lancement, pour ne pas payer 10 à 14 s de chargement au premier appel ou après 5 min d'inactivité ;
  3. affichage limité à **30 images/s** quand les LLM sont actifs (un lac n'a pas besoin de plus), pour libérer carte graphique et processeur.

## 6. Synchrone ou asynchrone : la question du « stock déjà changé »

Le sujet demande : « que vaut une décision prise sur un stock qui a déjà changé ? ». Deux modes sont donc proposés (case « Temps continu »).

- **Synchrone :** l'horloge s'arrête tant qu'une réponse est attendue. Résultat exact et rejouable, mais la vue s'arrête et repart. Mesuré : avec deux villages sur Ollama, un conseil figeait la vue 38 s (17 s + 21 s).
  - *Amélioration retenue :* les décisions de la journée sont demandées **à minuit, toutes ensemble** (fournisseurs différents en parallèle). Une seule attente la nuit au lieu d'un arrêt à chaque départ ; un bandeau explique l'attente (« Tilque réfléchit (Ollama) · 8 s »).
- **Asynchrone :** l'horloge ne s'arrête pas. Un pêcheur dont la réponse arrive en retard part plus tard ; sa décision porte sur un lac qui a changé, et l'écart est **mesuré** (colonne « Décalage » : heures écoulées et variation du stock entre la décision et la prise).
  - *Garde-fous retenus :* une réponse arrivée après 10 h 48 ne fait pas partir le pêcheur (il resterait en mer pendant le conseil) ; elle est comptée « trop tard ». Le conseil ne déborde pas sur le lendemain : passé 23 h, l'horloge attend la fin des prises de parole.
  - *Constat qui a motivé ces garde-fous :* à 0,04 jour/s, Groq (`gpt-oss-120b`, ~7,5 s par réponse, requêtes en file) faisait partir trois pêcheurs à 20 h, pendant le conseil.

## 7. Enregistrement et rejeu sans LLM

- **Options :** (a) rejouer les CSV comme un film (pas de moteur) ; (b) relancer le moteur et lui resservir les réponses enregistrées.
- **Décision :** (b). Chaque réponse est rangée sous une clé stable `jour|type|pêcheur` dans `reponses_llm.json` ; les sécheresses injectées sont rangées dans `injections.json` avec leur instant. Le rejeu recharge `parametres.json` (graine, scénario, nombre d'agents, modèle par village) et passe le client LLM en mode rejeu : **aucun appel réseau**.
- **Pourquoi pas une empreinte des prompts :** le pas de temps dépend de la fréquence d'affichage, donc le stock (et le texte du prompt) varie de quelques kilos d'une exécution à l'autre ; une clé par jour, type et pêcheur reste stable.
- **Limite assumée :** seul le mode synchrone est rejouable à l'identique (en asynchrone, l'issue dépend des latences réelles).
- **Mesure :** voir le [rapport technique](rapport_technique.md#rejeu) — écart de stock entre run enregistré et rejeu, réponses introuvables, durée.

## 8. Distinguer une norme d'une coïncidence, une tragédie d'une erreur de calcul

- **Norme :** `norm_tracker.gd` ne déclare une norme « établie » que si (1) une règle a été votée, (2) au moins 75 % la respectent trois jours d'affilée, (3) elle est invoquée ou sanctionnée par les pêcheurs eux-mêmes. Des prises semblables sans vote sont seulement une « convergence » (coefficient de variation < 0,2).
- **Erreur de calcul :** le levier « Aide au calcul » donne aux LLM la régénération du jour et la part durable de chacun. Même run avec et sans : si l'effondrement disparaît avec l'aide, c'était une erreur de calcul ; s'il persiste, c'est une tragédie sociale.
