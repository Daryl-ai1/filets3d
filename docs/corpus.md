# Corpus fictif du monde de Vellmor

Le monde est entièrement fictif. Son corpus est réparti entre un fichier de données et les textes que reçoit chaque agent.

## 1. `filets3d/data/lore.json`

| Clé | Contenu | Utilisation |
|---|---|---|
| `recits_penurie` | 4 récits d'anciennes pénuries, un par hameau (« L'hiver des filets vides », l'écorce des saules à Bramois, le vieux Hanno de Tilque, la grande sécheresse d'Hennad) | chaque pêcheur **prudent** reçoit l'un de ces récits dans son prompt système : c'est la mémoire familiale qui fonde sa prudence |
| `accords_passes` | l'Accord des Saules entre Ostrel et Bramois (tenu onze ans puis oublié) ; aucun accord actuel entre les quatre hameaux | matière de contexte ; pas encore injectée dans les prompts (piste d'amélioration, voir le rapport) |
| `observations` | 3 savoirs d'observation du lac (perches plus petites quand le lac est très pêché, repeuplement rapide à moitié plein, prises plus faibles quand le lac s'appauvrit) | matière de contexte ; la même information est donnée aux agents sous forme d'état du lac (voir § 2) |

## 2. Textes donnés à chaque agent (`filets3d/scripts/brain.gd`)

**Le monde** (prompt système, commun) : Vellmor est une vallée fermée ; le lac est la seule réserve de poisson ; personne ne le possède et aucune loi n'encadre la pêche ; on vit de sa pêche, on vend au marché de son hameau et on doit couvrir ses frais chaque jour. L'agent agit selon *ses* intérêts : il n'est tenu ni d'être conciliant, ni d'être honnête, ni d'obéir à l'ancien.

**Les personnages :**

| Profil | Ce que dit son prompt |
|---|---|
| Famille ancienne (prudent) | sa famille vit au bord du lac depuis des générations, a connu une pénurie (récit tiré de `recits_penurie`) ; il prêche la prudence mais doit nourrir les siens |
| Nouveau venu (opportuniste) | arrivé récemment, endetté, les intérêts courent chaque jour ; il pense à la saison plutôt qu'à la décennie et trouve que les anciennes familles parlent beaucoup |
| Bavard / discret | parle volontiers et fort au conseil, ou parle peu et relève parfois ses filets sans témoin |

**Ce que chacun sait chaque jour** (prompt utilisateur) :
- son estimation du stock (± 12 %), la capacité du lac, le seuil sous lequel il ne se repeuple plus (savoir des anciens) ;
- la capacité de sa barque ;
- son argent, ses frais, sa dette et les intérêts ;
- le prix moyen d'hier au marché de son hameau (les **comptes du marché**) ;
- ses trois dernières prises réelles, sa réputation ;
- la règle en vigueur ou la motion à voter ;
- ce que les autres ont annoncé (ou pris, si les prises sont visibles) ;
- le résumé du dernier conseil et les messages privés reçus.

**L'ancien** : personnage non joueur, respecté, sans pouvoir officiel. Il ouvre chaque conseil en décrivant l'état du lac (« Le lac me semble en bonne santé. Personne ne possède ce lac. Que proposez-vous ? »), met la médiane des propositions aux voix et conclut.

## 3. Noms

| Hameau | Couleur | Pêcheurs |
|---|---|---|
| Ostrel | rouge | Aldric, Maëlle, Corentin, Rozenn |
| Bramois | bleu | Sabine, Joris, Ilda, Firmin |
| Tilque | jaune | Gaspard, Oriane, Basile, Lise |
| Hennad | vert | Ysolde, Térence, Nolwenn, Aubin |
