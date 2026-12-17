# FILETS — Le lac de Vellmor (simulation 3D, Godot 4)

**Question étudiée :** une norme collective de prélèvement peut-elle émerger avant l'effondrement d'une ressource commune renouvelable ?

## Mettre à jour une version déjà installée

1. Fermez Godot.
2. Ouvrez le ZIP et copiez le dossier `filets3d` par-dessus votre dossier `filets3d` existant. Choisissez **Remplacer** pour tous les fichiers.
3. Le ZIP de mise à jour ne contient **pas** de fichier `.env`, donc vos clés API sont conservées.
4. Rouvrez le projet dans Godot, puis appuyez sur F5.

## Lancer le projet

1. Décompressez `FILETS_Godot3D.zip`.
2. Ouvrez Godot 4.3 ou plus récent, cliquez **Importer**, puis choisissez `filets3d/project.godot`.
3. Cliquez **Importer et éditer**, puis **Exécuter le projet** (F5).
4. Dans la simulation, choisissez un scénario en haut à gauche, puis cliquez **▶ Démarrer**.

Aucun plugin ni modèle externe n'est nécessaire. Toute la 3D (terrain, lac, maisons, pontons, barques, pêcheurs, poissons, arbres) est générée par le code au lancement.
Dans l'éditeur, la scène `main.tscn` ne montre que le ciel, le soleil et la caméra. La vallée apparaît quand le projet est exécuté.

## Commandes

| Action | Comment |
|---|---|
| Démarrer / Pause / Reprendre | boutons du haut, ou **Espace** |
| Réinitialiser | bouton **↺ Réinitialiser** (repart au jour 0 avec les paramètres choisis) |
| Vitesse | curseur (jours simulés par seconde) |
| Changer de scénario | liste déroulante A / B / C (réinitialise la partie) |
| Choc | bouton **☀ Sécheresse** : le stock est divisé par deux |
| Comparer les scénarios | **Comparer A · B · C** : les trois scénarios en accéléré, mêmes paramètres et même graine |
| Caméra | glisser avec le clic gauche ou droit pour tourner, molette pour zoomer, clic du milieu pour déplacer, **R** ou **Vue** pour revenir à la vue d'ensemble |
| Plein écran 3D | **H** ou **Masquer l'interface** |
| Mode cinéma | **C** ou bouton **Cinéma** : la caméra tourne seule et suit les barques ou le conseil. **C** ou **Échap** pour revenir. |

## Ce que l'on voit

- **En 3D :**
  - quatre villages colorés (Ostrel en rouge, Bramois en bleu, Tilque en jaune, Hennad en vert), chacun avec ses maisons, son ponton, son étal de marché et un panneau indiquant le nombre de pêcheurs ;
  - les pêcheurs marchent jusqu'au ponton, rament vers leur coin de pêche, relèvent leurs filets (« +120 kg »), puis rentrent vendre au marché ;
  - le soir, ils rejoignent le feu devant la maison de l'ancien pour le conseil, et leurs paroles s'affichent en bulles ;
  - le nombre de poissons visibles suit le stock, et l'eau se trouble quand le lac se vide ;
  - chapeau de paille = famille prudente, casquette = nouveau venu endetté ;
  - cycle jour et nuit : lever et coucher du soleil, étoiles, lune, fenêtres et lanternes allumées le soir, feu du conseil ;
  - météo et saisons (feuillage d'automne, neige en hiver, pluie, brume, canicule) ;
  - après une **sécheresse**, le niveau du lac baisse et une bande de vase apparaît sur les rives ;
  - poissons qui sautent, ronds dans l'eau, oiseaux, fumée des cheminées, sillage des barques.
- **Réglages d'affichage** (onglet Paramètres, section « Affichage ») :
  - qualité graphique Basse, Moyenne ou Haute (choisissez **Basse** si l'ordinateur rame) ;
  - météo automatique ou fixe, saisons activées ou non, durée d'une saison.
  - Ces réglages sont **purement visuels** : ils ne changent ni le lac ni les décisions des pêcheurs.
- **Indicateurs :**
  - jour, stock, état du lac (Durable, Fragile, Critique, Effondré) ;
  - taux r et régénération actuelle R(B) ;
  - prélèvement réel et prélèvement annoncé ;
  - pression de pêche, pêcheurs actifs, règle commune ;
  - coopération collective, respect des règles, statut de la norme, détail par village.
- **Graphiques :**
  - stock réel comparé à un lac témoin ;
  - coopération et respect au fil des jours ;
  - prélèvement par jour comparé à la régénération et au RMD.
- **Onglets :**
  - Journal (sorties, ventes, paroles, rumeurs) ;
  - Conseil (débats et votes) ;
  - Pêcheurs (annoncé et réel, réputation, argent) ;
  - Paramètres ;
  - Expériences (tableau comparatif de toutes les parties) ;
  - Modèle (équations et hypothèses).

## Le modèle, en bref

L'onglet **Modèle** de la simulation donne le détail.

- **Régénération :** `dB/dt = r·B·(1 − B/K)·φ(B) − H`. Le facteur φ est un effet Allee : sous 8 % de K, le stock décline même sans pêche, ce qui rend l'effondrement possible. Le stock ne devient jamais négatif.
- **Prélèvement par sortie :** `h = min(prise voulue, 0,06·B, 250 kg)`. Un lac appauvri rapporte moins pour la même peine.
- **Incitations :**
  - des frais quotidiens ;
  - les dettes des nouveaux venus, avec intérêts ;
  - un prix qui baisse quand le marché est saturé ;
  - une estimation imparfaite du stock.
- **Conseil du soir :** chacun propose une limite et vote. La médiane des propositions est mise aux voix le lendemain. Une règle qui perd la majorité deux fois est abandonnée.
- **La coopération n'est pas imposée :** elle dépend des besoins, de la peur de l'épuisement, de la surveillance et des reproches.
- **Une norme est déclarée établie** seulement si trois conditions sont réunies : une règle votée, un respect d'au moins 75 % pendant trois jours, et une règle invoquée ou sanctionnée par les pêcheurs eux-mêmes.

## Les trois scénarios

Les paramètres sont identiques dans les trois cas : même lac, mêmes pêcheurs, même graine. Seule l'institution change.

| | Communication | Prises des autres |
|---|---|---|
| **A — Absence de coopération** | interdite (pas de conseil) | cachées |
| **B — Coopération collective** | conseil de vallée | visibles (surveillance mutuelle) |
| **C — Coopération imparfaite** | conseil de vallée | cachées (on peut tricher) |

Résultats obtenus avec les réglages par défaut (12 pêcheurs, 80 jours, graines 42 à 44) :

| Scénario | Résultat sur les 3 graines | Stock final |
|---|---|---|
| A | le lac s'effondre à chaque fois | 0 % |
| B | le lac reste durable | 62 à 68 % |
| C | le lac reste fragile | 33 à 45 % |

Ce sont les sorties de ce modèle avec des paramètres illustratifs, pas des résultats empiriques sur un vrai lac.

## Pêcheurs pilotés par des LLM (facultatif)

Par défaut, les pêcheurs suivent des règles de comportement explicites (onglet Modèle). Vous pouvez confier leurs décisions à des modèles de langage gratuits, avec un modèle différent par village.

1. Ouvrez le fichier **`.env`**, à la racine du projet (à côté de `project.godot`), avec le Bloc-notes.
2. Collez vos clés après `GROQ_API_KEY=`, `GEMINI_API_KEY=` et `OPENROUTER_API_KEY=`, sans espace ni guillemets.
3. Choisissez le modèle de chaque village avec les lignes `VILLAGE_OSTREL=groq`, etc. Valeurs possibles : `groq`, `gemini`, `openrouter`, `mistral`, `ollama`, `heuristique`. `heuristique` signifie des règles fixes, sans IA, ce qui en fait un groupe témoin.
4. Enregistrez. Dans le jeu, ouvrez l'onglet **Paramètres**, puis la section « Modèles de langage » :
   - **Recharger le .env** relit le fichier sans relancer le jeu ;
   - **Tester les connexions** vérifie chaque clé et chaque nom de modèle ;
   - cochez **Pêcheurs pilotés par des LLM**, puis cliquez sur **Appliquer et réinitialiser**.

Le journal indique quel modèle a pris chaque décision (« · Groq », « · Gemini »…). Si un appel échoue (clé refusée, quota atteint), le pêcheur décide par règles et le journal l'indique. La simulation ne s'arrête jamais.

L'onglet **Expériences** compare le comportement de chaque modèle pendant la partie :
- la part des décisions prises par l'IA ;
- la prise moyenne ;
- la part des prises cachées ;
- les dépassements de la règle ;
- le soutien aux règles au conseil.

**Conseils pour les quotas gratuits :**
- mettez 1 ou 2 pêcheurs par village ;
- laissez « Temps continu » décoché : le lac attend alors les réponses ;
- baissez `GROQ_RPM`, `GEMINI_RPM` ou `OPENROUTER_RPM` si le journal affiche des erreurs 429.

« Comparer A · B · C » utilise toujours les règles, pour ne pas consommer de quota.

**Ne partagez pas le fichier `.env`** : il contient vos clés. Si vous envoyez le projet à quelqu'un, videz d'abord les lignes `..._API_KEY=`.

## Journaux pour l'analyse

Chaque partie écrit des fichiers CSV dans le dossier utilisateur de Godot (`user://journaux/`) :

- `jours.csv` : stock, prélèvement, régénération, coopération, respect, pression, état ;
- `pecheurs.csv` ;
- `evenements.csv` ;
- `appels_llm.csv` : le **monitoring** (voir plus bas).

## Monitoring : le LLM décide-t-il vraiment ?

L'onglet **Monitoring** (panneau de droite) répond à la question « ce comportement vient-il du LLM ? ».

- **Pour chaque village :**
  - la part des décisions et des paroles réellement produites par le LLM ;
  - la part prise par les **règles de secours** : le LLM était prévu mais a échoué (clé refusée, quota, réponse illisible, modèle en pause) ;
  - le temps de réponse moyen du modèle.
- **Comparaison avec les règles fixes :** chaque fois qu'un LLM décide, le jeu calcule aussi ce que les règles fixes auraient pris dans la même situation. « Différent des règles dans X % des sorties » montre que le LLM ne se contente pas d'imiter les règles.
- **Dernières décisions :** cliquez sur une ligne pour voir :
  - la source réelle (LLM, secours ou règles) ;
  - la décision et la justification ;
  - la **réponse brute** du modèle ;
  - le **prompt** exact qu'il a reçu.
- **Ouvrir le dossier des journaux** ouvre le dossier qui contient `appels_llm.csv`. Ce fichier se lit dans Excel et contient une ligne par décision ou parole, avec les colonnes suivantes :
  - cerveau prévu, modèle utilisé ;
  - source, raison du secours ;
  - durée, essais ;
  - décision, prise si règles ;
  - réponse brute, prompt.

**Pour une preuve solide :** gardez un village en `heuristique` comme groupe témoin. Relancez ensuite la même partie (même graine) avec tous les villages en `heuristique` et comparez. Le monitoring ne modifie pas le hasard de la partie : deux parties de même graine restent comparables.

## Tests fournis

- `godot --headless --path . --script res://tests/run_headless.gd -- 80 3` : compare A, B et C sur plusieurs graines, sans affichage.
- `godot --path . --script res://tests/test_interface.gd` : teste les boutons, les scénarios, les paramètres, la sécheresse et la comparaison.
- `godot --headless --path . --script res://tests/record_run.gd -- 10 mon-run 6` : enregistre un run réel avec les LLM du `.env` (mode synchrone, sécheresse injectée au jour 6) dans `runs/mon-run/`.
- `godot --headless --path . --script res://tests/replay_run.gd -- res://runs/rendu-final-c42` : rejoue un run enregistré **sans aucun appel à un LLM** et le compare jour par jour à l'original.

## Rejouer un run sans LLM

Onglet **Expériences** → « Rejouer un run enregistré » → choisissez un run → **▶ Rejouer** → **▶ Démarrer**. Chaque pêcheur reçoit exactement la réponse que son modèle avait donnée : aucune clé ni aucun quota n'est nécessaire. Le haut de l'écran affiche « ▶ REJEU (sans LLM) ». **Revenir aux vrais modèles** quitte le rejeu. Seuls les runs joués en mode synchrone (« Temps continu » décoché) sont rejouables à l'identique.

## Organisation du code

```
scenes/main.tscn              scène principale : ciel, soleil, caméra (le reste est créé par main.gd)
scripts/main.gd               relie la simulation, le monde 3D et l'interface
scripts/simulation.gd         moteur : temps, sorties, marché, conseil, indicateurs, scénarios, CSV
scripts/lake.gd               dynamique du lac (logistique + effet Allee)
scripts/fisher.gd             données d'un pêcheur
scripts/brain.gd              comportements (règles heuristiques, ou prompts LLM)
scripts/norm_tracker.gd       détection d'une norme (et non d'une simple coïncidence)
scripts/llm_client.gd         connexion aux LLM : lecture du .env, un fournisseur par village, tests
scripts/world/geo.gd          géographie : forme du lac, relief, chemins
scripts/world/world_builder.gd  construction 3D : terrain, eau, villages, arbres, poissons
scripts/world/fisher_avatar.gd  personnage et barque animés
scripts/world/orbit_camera.gd   caméra orbitale
scripts/ui/hud.gd             interface, indicateurs, onglets, comparaison
scripts/ui/series_chart.gd    graphiques
data/lore.json                récits des pénuries, anciens accords
.env                          vos clés d'API et le modèle de chaque village (fichier privé)
```
