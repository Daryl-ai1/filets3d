# FILETS — Le lac de Vellmor

> 🎬 **Vidéo du scénario :** https://youtu.be/s76K_rT3OmE

**Question étudiée :** une norme de prélèvement partagée apparaît-elle avant l'effondrement du stock, et résiste-t-elle à la tentation ?

Quatre hameaux (Ostrel, Bramois, Tilque, Hennad) se partagent le seul lac d'une vallée fermée. Chaque pêcheur décide chaque jour combien il pêche et ce qu'il annonce ; chaque soir, la vallée se réunit chez l'ancien pour proposer, voter, contester ou abandonner une règle commune. Les pêcheurs peuvent être pilotés par des modèles de langage (Groq, Gemini, Mistral, OpenRouter, Ollama), un modèle par hameau, ou par des règles fixes servant de témoin. Toute la vallée est en 3D dans Godot.

| Document | Contenu |
|---|---|
| [docs/rapport_technique.md](docs/rapport_technique.md) | rapport technique |
| [docs/architecture.md](docs/architecture.md) | schéma d'architecture : composants, flux d'événements, stockage |
| [docs/choix_techniques.md](docs/choix_techniques.md) | choix techniques : options, décision, mesures |
| [docs/contrat_evenements.md](docs/contrat_evenements.md) | contrat d'événements : signaux, types d'événements, schémas des messages |
| [docs/corpus.md](docs/corpus.md) et [filets3d/data/lore.json](filets3d/data/lore.json) | corpus fictif du monde |
| [filets3d/runs/](filets3d/runs/) | run enregistré, rejouable sans LLM |
| [filets3d/LISEZMOI.md](filets3d/LISEZMOI.md) | guide d'utilisation détaillé (commandes, écrans, monitoring) |

## 1. Prérequis

| Logiciel | Version | Obligatoire ? |
|---|---|---|
| [Godot Engine](https://godotengine.org/download) (version standard, pas .NET) | **4.7** ou plus récente | oui |
| Clés gratuites [Groq](https://console.groq.com/keys), [Gemini](https://aistudio.google.com/apikey), [Mistral](https://console.mistral.ai/) | — | seulement pour piloter les pêcheurs par des LLM |
| [Ollama](https://ollama.com/download) + modèle `llama3.2:3b` | 0.4 ou plus récente | seulement pour un hameau en LLM local |

Aucun plugin ni asset externe : toute la 3D est générée par le code au lancement. **Sans clé ni Ollama, la simulation fonctionne entièrement** (règles fixes), et le run livré se rejoue sans aucun LLM.

## 2. Lancer la simulation

```bash
git clone https://github.com/Daryl-ai1/filets3d.git
cd filets3d/filets3d
godot --path .                 # ouvre la simulation 3D
```

Ou, dans Godot : **Importer** → `filets3d/project.godot` → **Importer et éditer** → **F5**.

Dans la simulation : choisissez un scénario en haut à gauche (A, B ou C), puis **▶ Démarrer**. **Espace** met en pause, **H** masque l'interface, **C** active le mode cinéma.

## 3. Choisir les paramètres d'un run

Tout se règle dans l'onglet **Paramètres** (panneau de droite), puis **Appliquer et réinitialiser**.

| Réglage | Où | Valeurs |
|---|---|---|
| **Nombre d'agents** | « Pêcheurs par village (×4 villages) » | 1 à 4 par village, soit **4 à 16 pêcheurs** |
| Part d'opportunistes | « Part de pêcheurs opportunistes » | 0 à 1 |
| Scénario / institutions | liste du haut, « Communication », « Prises visibles » | A : pas de communication · B : conseil + prises visibles · C : conseil + prises cachées |
| **Mode d'exécution** | case « Temps continu » | **décochée = synchrone** : l'horloge attend chaque réponse (exact, rejouable) · **cochée = asynchrone** : l'horloge n'attend pas, une décision peut porter sur un lac qui a changé (décalage mesuré) |
| **Modèles** | case « Pêcheurs pilotés par des LLM » + fichier `.env` | un fournisseur par village (ci-dessous) |
| Fréquence du conseil | « Conseil tous les N jours » | 1 à 10 |
| Aide au calcul | case « Aide au calcul » | donne aux LLM la prise durable calculée (tragédie ou erreur de calcul ?) |
| Graine | « Graine aléatoire » | même graine = même partie |
| Choc en direct | bouton **☀ Sécheresse** | divise le stock par deux |

### Choisir les modèles (`.env`)

```bash
cd filets3d
cp .env.example .env           # puis ouvrez .env et collez vos clés
```

```ini
GROQ_API_KEY=gsk_...
VILLAGE_OSTREL=groq            # groq, gemini, openrouter, mistral, ollama ou heuristique
VILLAGE_BRAMOIS=groq
VILLAGE_TILQUE=ollama
VILLAGE_HENNAD=heuristique     # règles fixes : groupe témoin, aucun quota
GROQ_MODEL=openai/gpt-oss-20b
OLLAMA_MODEL=llama3.2-cpu
```

Dans le jeu : **Recharger le .env**, puis **Tester les connexions** (✔ ou ✘ par fournisseur). Le fichier `.env` est ignoré par git.

**Quotas gratuits :** Groq accorde 100 requêtes par jour **et par modèle**. Une journée coûte 2 appels par pêcheur (décision + conseil) : avec 1 pêcheur par village, comptez environ 6 appels par jour pour trois villages sur Groq.

### Ollama (LLM local, facultatif)

```bash
ollama pull llama3.2:3b
# variante qui tourne sur le processeur et laisse la carte graphique au rendu 3D :
printf 'FROM llama3.2:3b\nPARAMETER num_gpu 0\n' > Modelfile.cpu
ollama create llama3.2-cpu -f Modelfile.cpu
```

Sur une machine dont la carte graphique est puissante, `OLLAMA_MODEL=llama3.2:3b` suffit. Sur un portable, le rendu 3D occupe la carte graphique : la variante `llama3.2-cpu` répond en 6 à 20 s au lieu de ne plus répondre (mesures dans [docs/choix_techniques.md](docs/choix_techniques.md)).

## 4. Rejouer le run enregistré (sans LLM)

**Dans la simulation :** onglet **Expériences** → « Rejouer un run enregistré » → choisir `[livré] rendu-final-c42` → **▶ Rejouer** → **▶ Démarrer**. Le bandeau du haut affiche « ▶ REJEU (sans LLM) ». Aucune clé n'est nécessaire.

**Sans affichage**, avec comparaison jour par jour au run enregistré :

```bash
cd filets3d
godot --headless --path . --script res://tests/replay_run.gd -- res://runs/rendu-final-c42
```

**Enregistrer un nouveau run** (appels réels, mode synchrone) :

```bash
godot --headless --path . --script res://tests/record_run.gd -- 10 mon-run 6 qwen/qwen3.8-27b max_tokens=250 rpm=4 reasoning=none
#   10 jours · nom du run · sécheresse injectée au jour 6 · modèle Groq et réglages (facultatifs, le .env n'est pas modifié)
```

Le run est copié dans `filets3d/runs/mon-run/`. Chaque partie jouée dans l'interface est aussi enregistrée dans `user://journaux/` et apparaît dans la liste de rejeu.

## 5. Autres commandes

```bash
cd filets3d
godot --headless --path . --script res://tests/run_headless.gd -- 80 3   # compare A, B, C (règles fixes, 3 graines)
godot --path . --script res://tests/test_interface.gd                   # test de l'interface
```

## 6. Organisation du dépôt

```
README.md                    ce fichier
docs/                        rapport, architecture, choix techniques, contrat d'événements, corpus
filets3d/                    projet Godot
  project.godot
  .env.example               modèle de configuration des LLM (sans clés)
  data/lore.json             corpus fictif
  runs/                      runs enregistrés, rejouables sans LLM
  scenes/main.tscn
  scripts/simulation.gd      moteur : temps, sorties, marché, conseil, indicateurs, journaux, rejeu
  scripts/lake.gd            dynamique du lac (logistique + effet Allee)
  scripts/brain.gd           prompts des LLM et règles fixes
  scripts/norm_tracker.gd    norme établie ou simple coïncidence
  scripts/llm_client.gd      fournisseurs LLM, quotas, enregistrement, rejeu
  scripts/world/             vallée 3D, avatars, caméra
  scripts/ui/                interface et graphiques
  tests/                     scripts sans affichage : comparaison, enregistrement, rejeu, interface
```
