# Architecture

FILETS est un seul projet Godot 4 (GDScript). Le **moteur de simulation** ne dépend pas de l'affichage : il tourne aussi sans fenêtre (scripts de `tests/`). La 3D et l'interface ne font que **lire son état et écouter ses signaux**. Les LLM sont derrière un **client unique** qui gère les fournisseurs, les quotas, l'enregistrement et le rejeu.

## Composants

```mermaid
flowchart LR
    subgraph Godot["Processus Godot (un seul exécutable)"]
        MAIN["main.gd<br/>assemblage"]
        SIM["simulation.gd<br/>moteur : temps, sorties,<br/>marché, conseil, indicateurs"]
        LAKE["lake.gd<br/>dynamique du lac"]
        BRAIN["brain.gd<br/>prompts + règles fixes"]
        NORM["norm_tracker.gd<br/>norme ou coïncidence ?"]
        LLM["llm_client.gd<br/>fournisseurs, quotas,<br/>enregistrement / rejeu"]
        WORLD["world/*<br/>vallée 3D, avatars, caméra"]
        HUD["ui/hud.gd<br/>indicateurs, onglets,<br/>monitoring, rejeu"]
    end

    subgraph Externes["Modèles de langage"]
        GROQ["Groq (HTTPS)"]
        GEM["Gemini (HTTPS)"]
        MIS["Mistral / OpenRouter (HTTPS)"]
        OLL["Ollama local<br/>http://127.0.0.1:11434"]
    end

    subgraph Stockage["Stockage"]
        ENV[".env<br/>clés + modèle par village"]
        LORE["data/lore.json<br/>corpus du monde"]
        LOGS["user://journaux/&lt;run&gt;/<br/>CSV + JSON du run"]
        RUNS["runs/&lt;run&gt;/<br/>runs livrés, rejouables"]
    end

    MAIN --> SIM & WORLD & HUD
    SIM --> LAKE & BRAIN & NORM & LLM
    LLM <-->|"POST /v1/chat/completions<br/>(format OpenAI)"| GROQ & GEM & MIS & OLL
    ENV --> LLM
    LORE --> SIM
    SIM -->|"écrit à chaque événement / jour"| LOGS
    RUNS -->|"rejeu sans LLM"| SIM
    SIM -. "signaux" .-> HUD & WORLD
```

| Composant | Fichier | Rôle |
|---|---|---|
| Assemblage | `scripts/main.gd` | crée la simulation, le monde 3D et l'interface, relie leurs signaux |
| Moteur | `scripts/simulation.gd` | horloge (jours fractionnaires), sorties de pêche, marché, conseil du soir, indicateurs, journaux, rejeu |
| Lac | `scripts/lake.gd` | `dB/dt = r·B·(1−B/K)·φ(B) − H`, effet Allee sous 8 % de K |
| Pêcheur | `scripts/fisher.gd` | état d'un agent : argent, réputation, mémoire (prises passées, messages reçus) |
| Cerveau | `scripts/brain.gd` | construit les prompts, lit les réponses JSON, contient les règles fixes (secours et groupe témoin) |
| Norme | `scripts/norm_tracker.gd` | décide si une règle est une **norme établie** ou une **coïncidence** |
| Client LLM | `scripts/llm_client.gd` | un fournisseur par village (`.env`), débit par minute, délais, reprises, enregistrement, rejeu |
| Monde 3D | `scripts/world/*.gd` | terrain, eau, villages, avatars animés, météo, caméra |
| Interface | `scripts/ui/hud.gd` | indicateurs, graphiques, journal, conseil, monitoring, paramètres, expériences, rejeu |

## Flux d'événements d'une journée

```mermaid
sequenceDiagram
    autonumber
    participant T as Horloge (simulation)
    participant S as Simulation
    participant L as Client LLM
    participant M as Modèle (Groq / Ollama…)
    participant U as Interface + 3D
    participant F as Fichiers du run

    T->>S: minuit : nouveau jour
    S->>L: décisions de la journée (1 requête par pêcheur, en parallèle par fournisseur)
    L->>M: POST chat/completions (JSON demandé)
    M-->>L: {prise_kg, annonce_kg, raison_privee, declaration_publique, message_prive}
    L->>F: reponses_llm.json (enregistrement)
    T->>S: heure de départ du pêcheur
    S->>S: prise réelle = min(voulu, 6 % du stock, 250 kg) · vente au marché
    S-->>U: event_logged("sortie" / "vente" / "echange") · monitored(décision)
    S->>F: evenements.csv · appels_llm.csv
    T->>S: 18 h : conseil chez l'ancien
    loop chaque pêcheur, à tour de rôle
        S->>L: prise de parole (voit ce qui a déjà été dit)
        L->>M: POST chat/completions
        M-->>L: {parole, proposition_limite_kg, accepte, reproche_a, …}
        S-->>U: council_line · spoke (bulle au-dessus de la tête)
    end
    S->>S: vote, règle adoptée / contestée / abandonnée
    T->>S: fin du jour
    S->>S: NormTracker.close_day → statut de la norme
    S->>F: jours.csv · pecheurs.csv
    S-->>U: day_closed
```

**Événement injecté en direct :** le bouton « ☀ Sécheresse » appelle `Simulation.drought()`. Le stock est divisé par deux immédiatement. L'effet se propage au prompt suivant de chaque pêcheur (« Tes observations estiment le lac à … kg »), aux prix et aux prises, puis au conseil. L'injection est enregistrée (`injections.json`) pour être rejouée au même instant.

## Deux modes d'exécution

| | Synchrone (« Temps continu » décoché) | Asynchrone (« Temps continu » coché) |
|---|---|---|
| Horloge | s'arrête tant qu'une réponse est attendue | ne s'arrête jamais, sauf pour finir le conseil après 23 h |
| Décisions | demandées à minuit, le jour démarre quand toutes sont arrivées | demandées à minuit, chacun part à son heure si sa réponse est arrivée, sinon plus tard (jamais après 10 h 48) |
| Décision sur un stock périmé | non (le lac attend) | oui, mesurée (colonne « Décalage ») |
| Rejouable à l'identique | **oui** | non (dépend des latences) |

## Lieux de stockage

| Où | Quoi | Écrit par | Lu par |
|---|---|---|---|
| `filets3d/.env` (privé, ignoré par git) | clés, modèle par village, débits, délais | l'utilisateur | `llm_client.gd` |
| `filets3d/.env.example` | modèle du `.env` sans clés | — | l'utilisateur |
| `filets3d/data/lore.json` | corpus fictif du monde | — | `simulation.gd` (récits dans les prompts) |
| `user://journaux/<date>_scenario<X>_graine<N>/` | un dossier par run (voir [contrat d'événements](contrat_evenements.md)) | `simulation.gd` | l'analyse, le rejeu |
| `filets3d/runs/<nom>/` | runs livrés avec le dépôt, rejouables sans LLM | `tests/record_run.gd` | onglet Expériences, `tests/replay_run.gd` |

`user://` correspond sous Windows à `%APPDATA%\Godot\app_userdata\FILETS — Le lac de Vellmor (3D)\`.
