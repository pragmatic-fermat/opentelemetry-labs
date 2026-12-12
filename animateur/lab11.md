# Lab 11 - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| 1. Configurer la connexion OpenTelemetry dans Grafana Cloud | 10 min |
| 2. Déployer la Demo avec Helm et la Gateway API | 30 min |
| 3. Corréler les logs et les traces | 20 min |
| 4. Premier incident : panne sur le catalogue produits | 25 min |
| 5. Deuxième incident : cas libre | 20 min |
| 6. Un incident tiré au sort | 15 min |
| 7. Des images qui tardent à s'afficher | 15 min |
| 8. Synthèse et Cleanup | 10 min |

Total indicatif : environ 2 h 25. Les parties 5 à 7 sont des cas libres : en cas de retard, retirer la partie 5 en premier, puis la partie 6.

## Tirage des incidents (parties 6 et 7)

Le script `config/lab11/injecter-incident.sh` est à copier dans `~/lab11` et à lancer avec `1` ou `2`. Il remet d'abord tous les flags à `off` et attend que `flagd` ait confirmé ce retour à `off`, active le tirage, attend sa propagation au plus deux minutes, puis affiche seulement le symptôme. Le tirage est déterministe : empreinte SHA-256 de `incident-$LAB_ID` (modulo 3) ou de `images-$LAB_ID` (modulo 2). Un groupe rejoue donc toujours le même incident, et deux groupes ont en général des tirages différents.

Partie 6, correspondance entre le tirage et le symptôme :

| Flag activé | Symptôme affiché |
|---|---|
| `paymentServiceFailure` | La validation d'une commande échoue au paiement. |
| `cartServiceFailure` | Le panier ne répond plus. |
| `recommendationServiceCacheFailure` | Les recommandations de produits sont absentes ou incohérentes. |

`adServiceFailure` est écarté du tirage et de la liste de la partie 5 : son `targeting.fractional` (10 % `on`, 90 % `off`) rend la panne intermittente sur le trafic réel de la Demo, ce qui ne convient pas à un exercice de diagnostic.

Partie 7 : le script active `imageSlowLoad` avec la variante `5sec` (5 000 ms) ou `10sec` (10 000 ms), et affiche le symptôme sur les images des produits. Ce défaut ne produit ni span en erreur ni code HTTP 500 : le diagnostic passe par les durées dans Tempo, les attributs du span long et les logs du même `trace_id`. La valeur `imageSlowLoad` se lit avec `ResolveInt` sur l'API de `flagd` (`variant` et `value` en chaîne).

Deux options réservées à l'animateur :

- `./injecter-incident.sh 1 --afficher` ou `./injecter-incident.sh 2 --afficher` donne le tirage d'un `LAB_ID` sans rien activer, pour connaître la réponse attendue d'un groupe ;
- `./injecter-incident.sh --reset` remet tous les flags à `off` entre deux incidents ou en fin de séance.

## Points d'attention

- Le lab ne donne ni le nom du flag ni la variante : les deux parties demandent un compte rendu fondé sur les traces et les logs. Le script contient la correspondance, donc il ne doit pas être commenté en séance, et la consigne demande de ne pas lire le ConfigMap avant d'avoir une hypothèse.
- Le script se trouve dans le clone du dépôt et reste lisible par les participants : la consigne est pédagogique, pas une protection technique.
- Le tirage de la partie 6 porte sur les trois flags booléens dont l'effet est déterministe. Les autres flags du ConfigMap (`adServiceFailure`, `adServiceHighCpu`, `adServiceManualGc`, `kafkaQueueProblems`, `loadgeneratorFloodHomepage`) sont intermittents, produisent des charges ou des rafales de requêtes, et `kafkaQueueProblems` joue sur des services désactivés dans `otel-values.yaml` : ils ne conviennent pas à un diagnostic en séance.
- `loadgeneratorFloodHomepage` vaut 100 activé : avec le `loadgenerator` à un utilisateur, cette rafale reste visible dans le quota Grafana Cloud. Le garder à `off`.
- Les incidents des parties 6 et 7 ne laissent pas de fichier local indiquant le tirage : pour rejouer, relancer le script, qui remet les flags à `off` avant d'activer le nouveau tirage.
