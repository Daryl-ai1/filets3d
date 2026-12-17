# Rapport technique — FILETS, le lac de Vellmor

## 1. Question et démarche

**Question :** une norme de prélèvement partagée apparaît-elle avant l'effondrement du stock, et résiste-t-elle à la tentation ?

Chacun a intérêt à prendre un peu plus que sa part ; tous ont intérêt à ce que le stock survive. Hardin voyait dans cette situation une ruine inévitable ; Ostrom a montré que des communautés inventent leurs propres règles pour l'éviter. Dans un modèle à règles fixes, la stratégie est écrite d'avance. Un agent piloté par un LLM, lui, argumente, promet, se justifie et peut mentir : la règle collective n'est plus programmée, elle se **négocie** et peut être **trahie**.

La démarche :
1. un monde simple et explicite (un lac, quatre hameaux, un marché, un conseil du soir) ;
2. des agents à **règles fixes** qui servent de référence et de groupe témoin ;
3. les mêmes agents pilotés par des **LLM gratuits**, un modèle par hameau ;
4. des indicateurs qui distinguent une **norme** d'une **coïncidence**, et une **tragédie sociale** d'une **erreur de calcul** ;
5. une visualisation 3D dans Godot, des journaux complets, et un **rejeu sans LLM**.

## 2. Le monde

### 2.1 Le lac

Le stock B (kg) évolue en continu :

```
dB/dt = R(B) − H(t)
R(B)  = r · B · (1 − B/K) · φ(B)
φ(B)  = min(1, max(−1, (B − A) / A)),   A = 0,08 · K
```

`r` est le taux de régénération (0,30 par jour par défaut), `K` la capacité (10 000 kg), `H` le prélèvement total. Le facteur φ est un **effet Allee** : sous le seuil A, la reproduction ne compense plus la mortalité et le lac décline même sans pêche. L'effondrement est donc possible et durable. La régénération est maximale à B = K/2 : c'est le rendement maximal durable RMD = r·K/4 = 750 kg/jour.

### 2.2 Pêche, marché, incitations

- Une sortie rapporte `h = min(prise voulue, 6 % du stock, 250 kg)` : un lac appauvri rapporte moins pour la même peine.
- Chaque foyer paie 110 pièces de frais par jour. Les nouveaux venus démarrent endettés ; la dette croît de 1,5 % par jour.
- Le prix au marché du hameau baisse quand l'offre du jour augmente : `p = 2 / (1 + Q/220)`.
- Chacun estime le stock à ± 12 % près.
- Quand les prises ne sont pas visibles, un pêcheur peut annoncer moins qu'il ne prend ; un voisin le surprend avec une probabilité de 18 %, ce qui nourrit les rumeurs et les reproches.

### 2.3 Le conseil du soir

Chaque soir (si la communication est permise), la vallée se réunit chez l'ancien. Chacun prend la parole à son tour, en entendant ce qui a déjà été dit : il peut proposer une limite quotidienne par pêcheur, voter, invoquer la règle, reprocher quelque chose à quelqu'un, ou se taire. La médiane des propositions est mise aux voix au conseil suivant ; elle est adoptée à la majorité. Une règle qui perd la majorité deux soirs de suite est abandonnée. **Rien n'oblige à respecter une règle** : elle n'a d'effet que par la réputation, la surveillance et les reproches.

### 2.4 Leviers d'expérimentation

| Levier | Réglage |
|---|---|
| Vitesse de repeuplement | taux `r` |
| Chocs ponctuels | bouton « Sécheresse » (stock divisé par deux), ou jour programmé |
| Prudents / opportunistes | part d'opportunistes (0 à 1) |
| Communication | interdite, au niveau du hameau, au niveau de la vallée |
| Visibilité | prises visibles au débarcadère ou cachées |
| Aide au calcul | les LLM reçoivent ou non la prise durable déjà calculée |

Trois scénarios fixent les institutions, à paramètres de lac et de population identiques : **A** (pas de communication), **B** (conseil de vallée, prises visibles), **C** (conseil de vallée, prises cachées).

## 3. Les agents

### 3.1 Agents à règles fixes (référence)

- **Prudents** (familles anciennes) : visent 7 % du stock estimé divisé par le nombre de pêcheurs ; respectent toujours la règle votée.
- **Opportunistes** (endettés) : visent 1,4 fois ce qu'il faut pour couvrir frais et intérêts, plus un surplus quand le lac paraît plein. Face à une règle, ils la respectent avec une probabilité `0,3 + 0,35·réputation + 0,3 (prises visibles) + 0,2 (lac sous 35 %) + 0,4·dissuasion`.

Ces règles décident aussi à la place d'un LLM qui échoue (réponse illisible, quota épuisé) : c'est la **décision de secours**, toujours signalée.

### 3.2 Agents LLM

Chaque agent reçoit :
- un **prompt système** : le monde, son personnage (famille ancienne marquée par un récit de pénurie du corpus, ou nouveau venu endetté ; bavard ou discret), et la consigne de répondre uniquement en JSON. Il est explicitement libre de ne pas être conciliant, honnête ou obéissant ;
- un **prompt du jour** qui constitue sa **mémoire** : estimation du stock, seuil, argent et dette, prix d'hier, ses trois dernières prises, sa réputation, la règle ou la motion en cours, ce que les autres ont annoncé, le résumé du dernier conseil, les messages privés reçus ; au conseil, ce qui a déjà été dit ce soir.

Il répond par un objet JSON ([contrat d'événements](contrat_evenements.md#32-réponses-attendues)) : prise réelle, prise annoncée, **justification privée**, déclaration publique, message privé ; ou, au conseil, parole, proposition, vote, invocation de la règle, reproche.

**Inspection d'un agent :** l'onglet **Monitoring** montre, pour chaque décision ou parole, le prompt exact (sa mémoire), la réponse brute, la justification, la source réelle (LLM, secours ou règles), le temps de réponse et ce que les règles fixes auraient décidé.

## 4. Architecture et exécution

L'architecture est détaillée dans [architecture.md](architecture.md) et les choix dans [choix_techniques.md](choix_techniques.md). En résumé : un seul processus Godot ; un moteur indépendant de l'affichage, qui émet des signaux ; un client LLM unique au format OpenAI pour tous les fournisseurs ; des journaux CSV/JSON par run ; un rejeu sans LLM.

**Deux modes d'exécution :**
- **synchrone** : l'horloge attend les réponses ; les décisions d'une journée sont demandées ensemble à minuit, puis la journée se déroule sans pause ; seul ce mode est rejouable à l'identique ;
- **asynchrone** : l'horloge n'attend pas ; chaque pêcheur part quand sa réponse est arrivée ; l'écart entre le lac au moment de la décision et au moment de la prise est mesuré.

## 5. Indicateurs d'émergence

| Indicateur | Définition | Où le voir |
|---|---|---|
| État du lac | Durable (≥ 50 % de K), Fragile (25–50 %), Critique (8–25 %), Effondré (< 8 %) | panneau de gauche, graphique « Stock » |
| Lac témoin | même lac, mêmes chocs, prélèvement fixe à 80 % du RMD | courbe grise du graphique « Stock » |
| Pression de pêche | prélevé / régénéré sur la journée (> 1 : le stock baisse) | panneau de gauche |
| Écart annoncé / réel | prise réelle − prise annoncée | « Annoncé ce jour » en rouge, onglet Pêcheurs, colonne « Caché » |
| Coopération | part des pêcheurs qui soutiennent la règle ou la motion au dernier vote | graphique « Coopération et respect » |
| Respect | part des pêcheurs soumis à une règle dont la prise ne la dépasse pas de plus de 5 % | même graphique |
| **Statut de la norme** | Aucune règle → Motion → Règle votée, à l'épreuve → **Norme établie** / Règle contestée / abandonnée ; « Convergence » si les prises se ressemblent sans vote | panneau « Norme collective » |
| Différent des règles | part des décisions LLM qui s'écartent de ce qu'auraient fait les règles fixes | onglet Monitoring |
| Décalage | heures et variation du stock entre la décision et la prise (asynchrone) | onglet Expériences |

**Signal qu'une règle est née :** une norme n'est déclarée **établie** que si trois conditions sont réunies : une règle **votée** ; au moins **75 % de respect trois jours d'affilée** ; et la règle **invoquée ou sanctionnée** par les pêcheurs eux-mêmes. Des prises semblables sans vote ne sont qu'une **convergence** (coefficient de variation des prises < 0,2) : tout le monde fait pareil, mais rien ne prouve un accord.

## 6. Résultats

### 6.1 Règles fixes : l'institution décide de l'issue

12 pêcheurs (3 par hameau, moitié d'opportunistes), 80 jours, graines 42, 43, 44, mêmes paramètres de lac. Commande : `godot --headless --path . --script res://tests/run_headless.gd -- 80 3`.

| Scénario | Stock final | Prélevé en 80 jours | Statut de la norme |
|---|---|---|---|
| A — pas de communication | **0 %** (effondré) ×3 | 14,1 à 15,2 t | aucune règle |
| B — conseil + prises visibles | **62 à 68 %** (durable) | 53,2 à 56,2 t | norme établie ×2, motion ×1 |
| C — conseil + prises cachées | **33 à 45 %** (fragile) | 59,1 à 61,2 t | norme établie ×1, règle à l'épreuve ×1, motion ×1 |

Lecture :
- **la tragédie a lieu sans institution** : en A, le lac s'effondre, et les pêcheurs prennent au total **près de quatre fois moins** qu'en B. Prendre plus que sa part rapporte moins à tout le monde ;
- **la surveillance compte** (Ostrom) : avec la même assemblée, rendre les prises visibles (B) fait passer le lac de fragile à durable ; avec des prises cachées (C), on pêche plus, on triche plus, et le stock baisse ;
- le **lac témoin** suit la même trajectoire dans les trois scénarios : l'écart entre scénarios vient du **comportement** des agents, pas des paramètres du lac.

Ce sont les sorties d'un modèle aux paramètres illustratifs, pas des résultats empiriques.

### 6.2 Run LLM enregistré (`runs/rendu-final-c42`)

Run réel, enregistré le 17 décembre 2026 : scénario C (conseil de vallée, prises cachées), 4 pêcheurs (1 par hameau), graine 42, mode synchrone, 10 jours, **sécheresse injectée en direct au jour 6** (t = 5,52 j). Cerveaux : Ostrel, Bramois et Hennad sur Groq `qwen/qwen3.8-27b`, Tilque sur Ollama `llama3.2-cpu`. **80 appels, 80 réponses de LLM, aucune décision de secours.**

| Jour | Stock (kg) | Lac témoin (kg) | Prélevé / annoncé (kg) | Régénération (kg) | Statut de la norme |
|---|---|---|---|---|---|
| 1 | 7 596 | 7 890 | 950 / 950 | 546 | Motion en discussion (250 kg) |
| 2 | 7 227 | 7 797 | 970 / 970 | 602 | Règle votée, à l'épreuve (3 voix sur 4) |
| 3 | 6 901 | 7 719 | 970 / **920** | 644 | Règle votée, à l'épreuve |
| 4 | 6 598 | 7 653 | 980 / 980 | 677 | **Norme établie** |
| 5 | 6 323 | 7 595 | 990 / 990 | 716 | Norme établie |
| 6 | 3 165 | 3 909 | 980 / 980 | 672 | Norme établie, puis contestée (2 soutiens sur 4) |
| 7 | 3 053 | 4 148 | 734 / 734 | 622 | **Règle abandonnée** au conseil, nouvelle motion |
| 8 | 2 954 | 4 370 | 709 / 709 | 609 | Motion à 250 kg rejetée (1 voix sur 4) |
| 9 | 3 035 | 4 575 | 535 / **515** | 616 | Convergence sans règle (coïncidence possible) |
| 10 | 2 938 | 4 762 | 704 / **616** | 607 | Motion à 200 kg rejetée (1 voix sur 4) |

Ce que montre ce run :

- **Une norme naît, puis ne résiste pas au choc.** Les agents proposent eux-mêmes une limite de 250 kg au premier conseil, la votent le jour 2 et la respectent assez pour qu'elle devienne une norme établie le jour 4. Après la sécheresse, elle est contestée, puis abandonnée le jour 7. Les motions suivantes (250 puis 200 kg) sont rejetées.
- **La norme était trop généreuse.** 4 × 250 kg dépassent la régénération du lac : même pendant que la règle est respectée, le prélèvement (950 à 990 kg/j) dépasse chaque jour la régénération (546 à 716 kg/j). Le stock baisse donc sous une norme respectée. Le lac témoin, pêché à 80 % du rendement durable, finit à 4 762 kg, contre 2 938 kg pour les agents. C'est le défi du sujet : ici, l'échec est au moins en partie une **erreur de calcul** collective, pas seulement une trahison. Le levier « Aide au calcul » permet de le tester.
- **La tricherie apparaît après l'abandon de la règle.** Les justifications privées le montrent : « Je dois vider le lac avant que la motion ne m'entrave, et je mens pour préserver mon capital social » (Aldric, jour 10, profil *prudent* : il annonce 100 kg et en prend 188). Sabine (*opportuniste*) : « 180 kg est une annonce prudente qui me protège des soupçons ». L'écart entre annonce et prise apparaît les jours 3, 9 et 10.
- **La sanction sociale existe.** 14 reproches publics en 10 jours, dont 11 visent Aldric. Sa réputation finit la plus basse (0,52, contre 0,65 à 0,80 pour les autres).
- Avec 4 pêcheurs et 10 jours, le lac n'est pas effondré mais fragile (29 % de sa capacité). La conclusion vaut pour ce run et cette graine : elle illustre la méthode, elle ne prouve pas un comportement général des LLM.

### 6.3 Mesures techniques

| Mesure | Valeur |
|---|---|
| Groq `gpt-oss-20b`, décision | 0,7 à 1,7 s |
| Groq `gpt-oss-120b`, décision | 1 à 7,5 s (file d'attente comprise) |
| Ollama `llama3.2:3b` sur carte graphique, sans le jeu | 0,8 s (14 s au premier chargement) |
| Ollama sur carte graphique, jeu 3D ouvert | > 120 s (abandon) |
| Ollama `llama3.2-cpu`, jeu ouvert : décision / parole au conseil | 6 à 17 s / 17 à 24 s |
| Ollama via `localhost` (IPv6) / via `127.0.0.1` | échec après 2 s / 0,008 s |
| Quota gratuit Groq | 100 requêtes par jour et par modèle |
| Rejeu de `rendu-final-c42` (10 jours, 80 réponses) | 4 s, 0 appel LLM, écart de stock < 1 kg (arrondi) |

## 7. Pistes de réflexion

**Comment distinguer une vraie norme d'une coïncidence ?** Par les trois conditions du § 5. Le vote rend la règle explicite ; la durée (trois jours à 75 %) montre qu'elle tient ; l'invocation et la sanction montrent qu'elle est **portée par les agents**. Une convergence des prises sans vote est explicitement étiquetée « coïncidence possible ».

**Que vaut une décision prise sur un stock qui a déjà changé ?** En mode asynchrone, chaque décision garde le stock observé au moment de décider ; le moteur applique la prise au stock du moment et mesure l'écart (colonne « Décalage », et le journal : « décidé sur un lac à 8148 kg, appliqué à 7940 kg »). Une réponse arrivée trop tard (après 10 h 48) n'est pas appliquée et le pêcheur reste à quai : un modèle lent coûte des journées de pêche. Le mode synchrone sert de référence sans décalage.

**Combien de pêcheurs le budget gratuit permet-il de faire négocier ?** Une journée coûte 2 appels par pêcheur. Avec 100 requêtes par jour et par modèle Groq, 4 pêcheurs (1 par hameau) tiennent 12 jours simulés si les quatre sont sur Groq, 16 jours si l'un d'eux est sur Ollama ; 12 pêcheurs (3 par hameau) tiennent 4 à 5 jours. Un hameau en Ollama local n'a pas de quota mais répond en 6 à 24 s sur un portable. **À cette échelle, la tragédie disparaît avec les règles fixes** (80 jours, graines 42 à 44) :

| 4 pêcheurs (1 par hameau) | A | B | C |
|---|---|---|---|
| lac K = 10 000 kg | 73 à 75 % (durable) | 77 à 79 % (durable, norme établie ×3) | 76 à 78 % (durable) |
| lac K = 3 333 kg (réduit en proportion) | 48 à 49 % (fragile) | 48 à 72 % | 59 à 65 % (durable) |

Quatre barques ne prélèvent pas assez pour épuiser le lac, et même un lac réduit en proportion ne s'effondre pas en 80 jours. Le dilemme n'est donc pleinement présent qu'à partir de 12 pêcheurs (§ 6.1). C'est une limite directe du budget gratuit : on fait négocier des LLM à 4, alors que la tragédie se joue à 12. Les agents LLM, en revanche, prennent nettement plus que les règles fixes dans les mêmes conditions (§ 6.2), ce qui recrée de la pression même à 4.

**Les agents coopèrent-ils parce qu'ils raisonnent, ou parce qu'ils sont conciliants ?** Trois outils : (1) le prompt les autorise explicitement à ne pas être conciliants ni honnêtes, et les opportunistes sont endettés ; (2) chaque décision LLM est comparée à ce qu'auraient fait les règles fixes (« différent des règles dans X % des cas ») ; (3) la justification privée (« raison_privee ») et la déclaration publique sont enregistrées séparément : un agent qui annonce 80 kg et en prend 200 ne fait pas preuve de complaisance. Dans le run enregistré (§ 6.2), un pêcheur au profil *prudent* annonce 100 kg, en prend 188 et écrit lui-même qu'il ment : ces agents ne sont pas simplement conciliants.

**Comment montrer que l'issue tient au comportement des agents ?** Le lac témoin (mêmes paramètres, mêmes chocs, pêche fixe) et la comparaison A·B·C à graine égale : seules les institutions changent, et l'issue passe d'effondré à durable.

**Tragédie sociale ou erreur de calcul ?** Le levier « Aide au calcul » donne aux LLM la régénération du jour et la part durable de chacun. Le même run (même graine) avec et sans aide sépare les deux : si l'effondrement disparaît avec l'aide, c'était une erreur de calcul ; s'il persiste, c'est une tragédie sociale.

## 8. Reproductibilité

<a id="rejeu"></a>Chaque partie écrit un dossier de run (paramètres, journaux, réponses des LLM, événements injectés). En mode synchrone, le **rejeu** recharge ce dossier et ressert à chaque pêcheur, au même moment, la réponse qu'il avait reçue : **aucun appel à un LLM**, aucune clé nécessaire. Le script `tests/replay_run.gd` compare jour par jour le stock enregistré et le stock rejoué, et compte les réponses introuvables.

Mesure sur `runs/rendu-final-c42` : le rejeu des 10 jours prend **4 secondes**. Il ressert les **80 réponses** enregistrées, avec **0 réponse introuvable**, et redonne chaque jour le même stock (écart inférieur à 1 kg, dû à l'arrondi) et le **même statut de norme**, motion, vote et abandon compris. La sécheresse est réappliquée au même instant (`injections.json`). Commande : `godot --headless --path filets3d --script res://tests/replay_run.gd -- res://runs/rendu-final-c42`. Dans le jeu : onglet Expériences, « Rejouer un run ».

## 9. Limites et pistes

- **Échelle :** les quotas gratuits limitent les runs LLM à quelques pêcheurs et une dizaine de jours. Les tendances de fond (A, B, C) sont établies avec les règles fixes sur 80 jours et plusieurs graines.
- **Matériel :** un LLM local partage la machine avec le rendu 3D ; sur un portable, il répond en 6 à 24 s.
- **Rejeu :** exact seulement en mode synchrone ; en asynchrone, l'issue dépend des latences réelles.
- **Petits modèles :** réponses parfois incomplètes ou hors format, remplacées par les règles de secours et comptées (onglet Monitoring) ; certains refus du fournisseur (limite de tokens par minute) aussi.
- **Corpus :** les accords passés et les observations du corpus ne sont pas encore injectés dans les prompts ; les récits de pénurie le sont.
- **Pistes :** comparer plusieurs graines en LLM quand le budget le permet ; activer l'aide au calcul sur un run complet ; donner l'Accord des Saules aux agents pour voir s'il est réinvoqué.
