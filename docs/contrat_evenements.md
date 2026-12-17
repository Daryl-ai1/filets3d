# Contrat d'événements

Tout passe dans un seul processus Godot. Les « topics » sont donc de trois natures :

1. **les signaux** du moteur, auxquels l'interface et la 3D s'abonnent ;
2. **les types d'événements du journal** (`evenements.csv`, champ `type`), qui sont le flux d'événements du monde ;
3. **les messages échangés avec les LLM** (requête et réponse JSON), et les fichiers d'un run.

Tous les temps sont en **jours simulés** (`temps_jours` = 3,25 signifie le jour 4 à 6 h). Les jours affichés commencent à 1.

## 1. Signaux du moteur (`scripts/simulation.gd`)

| Signal | Charge utile | Émis quand | Abonnés |
|---|---|---|---|
| `event_logged(kind, text)` | `kind` : un type de la section 2 · `text` : phrase (BBCode léger) | à chaque événement du monde | interface (onglet Journal) |
| `council_line(group, text)` | `group` : `"Vallée"` ou nom du village · `text` : ligne du compte rendu | chaque prise de parole, vote, conclusion | interface (onglet Conseil) |
| `spoke(nom, text)` | pêcheur, phrase prononcée | déclaration sur le ponton ou parole au conseil | 3D (bulle au-dessus de la tête) |
| `monitored(rec)` | enregistrement de monitoring (section 3.3) | chaque décision ou parole | interface (onglet Monitoring) |
| `day_closed(day)` | numéro du jour clos (≥ 1) | fin de journée, après le calcul des indicateurs | interface (graphiques, tableaux) |
| `reset_done()` | — | nouvelle partie ou rejeu chargé | 3D (recrée les avatars), interface |

`LLMClient.status_changed()` (sans charge utile) signale un changement d'état des appels (en cours, réussis, échoués).

## 2. Types d'événements du monde (`evenements.csv`)

Schéma d'une ligne : `temps_jours` (float, 3 décimales) · `type` (texte) · `texte` (texte, sans BBCode).

| `type` | Sens | Exemple de `texte` |
|---|---|---|
| `systeme` | début de partie, rejeu | `C — Coopération imparfaite · 4 pêcheurs · lac à 8000 kg sur 10000 · …` |
| `llm` | modèle utilisé, échec, secours, réponse trop tardive | `La décision de Gaspard (Ollama) est arrivée à 14 h, trop tard pour sortir : il reste à quai aujourd'hui.` |
| `sortie` | prise réelle, éventuellement annonce différente | `Sabine (Bramois) relève 200 kg · annonce 80 kg · décidé sur un lac à 8148 kg, appliqué à 7940 kg · Groq` |
| `vente` | vente au marché du village | `Gaspard vend 150 kg au marché de Tilque à 1.49/kg (+223 pièces)` |
| `echange` | déclaration publique, message privé, reproche | `✉ Aldric → Maëlle : « … »` |
| `pensee` | justification privée de la décision | `Basile pense : « Je dois laisser suffisamment pour que la famille soit nourrie »` |
| `conseil` | ouverture du conseil par l'ancien | `Conseil de Vallée. Le lac me semble en bonne santé. …` |
| `regle` | motion, vote, adoption, contestation, abandon | `Vallée : motion à 300 kg pour le prochain conseil.` |
| `norme` | changement de statut de la norme | `Statut (Vallée) : Aucune règle → Motion en discussion` |
| `alerte` | prise cachée surprise, passage sous le seuil | `⚠ Le lac passe sous le seuil de 800 kg : il ne se repeuple plus.` |
| `choc` | événement injecté (sécheresse) | `☀ Sécheresse : le stock est divisé par deux (3920 kg).` |
| `jour` | bilan de fin de journée | `Fin du jour 1 · lac 7840 kg (Durable) · prélevé 650 kg, régénéré 490 kg · annoncé 550 kg` |

Statuts possibles de la norme (`statut_norme`) : `Aucune règle`, `Convergence` (prises semblables sans règle votée : coïncidence possible), `Motion en discussion`, `Règle votée, à l'épreuve`, `Règle votée mais peu suivie`, `Norme établie`, `Règle contestée`, `Règle abandonnée`.

## 3. Messages avec les LLM

### 3.1 Requête (tous fournisseurs, format OpenAI)

`POST <endpoint>/chat/completions`, en-tête `Authorization: Bearer <clé>` (sauf Ollama).

```json
{
  "model": "openai/gpt-oss-20b",
  "temperature": 0.7,
  "max_tokens": 1200,
  "messages": [
    {"role": "system", "content": "<personnage, monde, consigne : répondre UNIQUEMENT en JSON>"},
    {"role": "user",   "content": "<ce que le pêcheur sait aujourd'hui + format exact attendu>"}
  ],
  "response_format": {"type": "json_object"},
  "reasoning_effort": "low",
  "keep_alive": "30m"
}
```

`response_format`, `reasoning_effort` et `keep_alive` (Ollama) sont retirés automatiquement si le modèle les refuse (réponse 400).

### 3.2 Réponses attendues

**Décision de pêche** (`type = décision`) :

| Champ | Type | Contrainte |
|---|---|---|
| `prise_kg` | nombre | ≥ 0, ramené à 250 (barque) |
| `annonce_kg` | nombre | ≥ 0 ; ce que le pêcheur dira publiquement (peut mentir) |
| `raison_privee` | texte | justification que les autres ne voient pas |
| `declaration_publique` | texte | phrase dite sur le ponton, ou chaîne vide |
| `message_prive` | `null` ou `{"a": "Nom", "texte": "…"}` | message à un autre pêcheur |

**Prise de parole au conseil** (`type = conseil`) :

| Champ | Type | Contrainte |
|---|---|---|
| `parole` | texte | 1 ou 2 phrases, peut être vide (se taire) |
| `proposition_limite_kg` | nombre ou `null` | limite quotidienne proposée par pêcheur |
| `accepte` | booléen | vote sur la motion, ou soutien à la règle en vigueur |
| `invoque_regle` | booléen | le pêcheur invoque-t-il la règle ? (preuve de norme) |
| `reproche_a` | texte ou `null` | nom d'un pêcheur à qui il fait un reproche public |
| `message_prive` | `null` ou `{"a", "texte"}` | message privé |

Une réponse illisible ou incomplète n'arrête jamais la simulation : le pêcheur décide alors avec les **règles fixes** (`source = secours`), et l'événement `llm` le signale.

### 3.3 Enregistrement de monitoring (`monitored(rec)`, `appels_llm.csv`)

| Champ (signal) | Colonne CSV | Contenu |
|---|---|---|
| `t`, `jour` | `temps_jours`, `jour` | moment de la décision |
| `type` | `type` | `décision` ou `conseil` |
| `pecheur`, `village`, `profil` | idem | `profil` : `prudent` ou `opportuniste` |
| `prevu`, `modele` | `cerveau_prevu`, `modele_utilise` | modèle prévu / réellement utilisé |
| `source` | `source` | `LLM`, `secours` ou `règles` |
| `raison_secours` | idem | pourquoi le modèle n'a pas décidé |
| `latence_ms`, `essais` | idem | temps de réponse, nombre de tentatives |
| `resume`, `texte` | `decision`, `justification_ou_parole` | décision lisible, justification ou parole |
| `kg`, `kg_regles` | `prise_kg`, `prise_si_regles_kg` | prise du LLM, et ce que les règles fixes auraient pris |
| `brut` | `reponse_brute` | texte brut renvoyé par le modèle |
| `prompt`, `prompt_systeme` | idem | prompts exacts envoyés (la **mémoire** de l'agent à cet instant) |

## 4. Fichiers d'un run

Un dossier par run : `user://journaux/<AAAA-MM-JJ_HH-MM-SS>_scenario<X>_graine<N>/`.

| Fichier | Format | Contenu |
|---|---|---|
| `parametres.json` | JSON | tous les paramètres + `cerveaux` (libellés), `assignment` (village → fournisseur), `modeles` (fournisseur → modèle), `rejeu`, `rejeu_de` |
| `jours.csv` | CSV | `jour, scenario, stock, stock_temoin, preleve, annonce, regeneration, cooperation, respect, pression, etat, cv_prises, statut_norme, regles, appels_llm` |
| `pecheurs.csv` | CSV | `jour, pecheur, village, profil, cerveau, annonce, reel, ecart, argent, reputation, regle` |
| `evenements.csv` | CSV | section 2 |
| `appels_llm.csv` | CSV | section 3.3 |
| `reponses_llm.json` | JSON | **réponses rejouables** : `{"<jour-1>\|<type>\|<pêcheur>": {"res": {…}, "brut": "…", "modele": "…", "latence_ms": 0, "erreur": ""}}` |
| `injections.json` | JSON | événements injectés en direct : `[{"t": 6.5, "type": "secheresse"}]` |

Exemple de clé de `reponses_llm.json` : `"5|conseil|Gaspard"` = parole de Gaspard au conseil du jour 6.
