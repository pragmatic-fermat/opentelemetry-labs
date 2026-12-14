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
| 7. Un second incident | 15 min |
| 8. Synthèse et Cleanup | 10 min |

Total indicatif : environ 2 h 25. Les parties 5 à 7 sont des cas libres : en cas de retard, retirer la partie 5 en premier, puis la partie 6.

## Les deux énigmes (parties 6 et 7)

Seuls deux scénarios ont été rejoués sur `clt-0` et sont proposés en exercice. Le script `config/lab11/injecter-incident.sh` est à copier dans `~/lab11` et à lancer sans argument (tirage), avec `1` ou `2` (scénario imposé), ou avec `--afficher` / `--reset`. Chaque lancement remet tous les flags à `off`, attend que `flagd` confirme ce retour, active le scénario choisi, attend sa propagation au plus deux minutes, puis affiche seulement le symptôme.

| Scénario | Symptôme affiché | Cause racine et preuves |
|---|---|---|
| `paymentServiceFailure` (argument `1`) | La validation d'une commande échoue au paiement. | `paymentservice` refuse `Charge`. Dans Tempo, `checkoutservice` / `oteldemo.CheckoutService/PlaceOrder` porte `Status Message: failed to charge card: could not charge the card: rpc error: code = Unknown desc = PaymentService Fail Feature Flag Enabled`, le span `oteldemo.PaymentService/Charge` porte `PaymentService Fail Feature Flag Enabled`, et `frontend` montre `/api/checkout` en `500`. Trace relevée : `5db73693a3112a0525b836f53db28471`. |
| `imageSlowLoad=10sec` (argument `2`) | Les images des produits mettent plusieurs secondes à apparaître. | Le frontend envoie `x-envoy-fault-delay-request: 10000` sur `/images/products/<fichier>` et Envoy retarde la réponse. Mesuré : `200` en 10,005 s contre 0,014 s sans l'en-tête. `ResolveInt` donne `value: "10000"`, `variant: "10sec"`. Aucun span en erreur ni code 500 : le diagnostic passe par les durées, les attributs du span long et les logs du même `trace_id`. |

La variante `5sec` a été retirée : `10sec` suffit et rend l'écart de durée plus lisible.

Le tirage est déterministe : premier scénario choisi par l'empreinte SHA-256 de `incident-$LAB_ID` (modulo 2), puis alternance à chaque relance. Le dernier scénario activé est mémorisé dans `~/lab11/.incident-dernier` (un simple `0` ou `1`, sans nom de flag) : relancer le script désactive donc l'incident précédent et active l'autre. Les parties 6 et 7 lancent toutes les deux le script sans argument, ce qui garantit deux incidents distincts quel que soit le premier tirage. Avec `LAB_ID` de 0 à 6, le premier tirage donne `images` pour 3 et 5, et `paiement` pour 0, 1, 2, 4, 6.

Options réservées à l'animateur :

- `./injecter-incident.sh --afficher` annonce le prochain tirage sans rien activer ;
- `./injecter-incident.sh --reset` remet tous les flags à `off` entre deux incidents ou en fin de séance ;
- `./injecter-incident.sh 1` et `./injecter-incident.sh 2` imposent un scénario, pour préparer ou rejouer une énigme précise.

Scénarios écartés faute de rejeu concluant : `cartServiceFailure` (ne touche que `EmptyCart` via un store Redis `badhost:1234`, aucune erreur observée sur trente appels `/api/cart` et un checkout en `200`), `recommendationServiceCacheFailure` (active une fuite de cache, donc une dérive de durée et de mémoire, sans span en erreur), et `adServiceFailure` (`targeting.fractional` à 10 % / 90 %). La partie 5 ne propose plus que `paymentServiceFailure`.

## Points d'attention

- Le lab ne donne ni le nom du flag ni la variante : les deux parties demandent un compte rendu fondé sur les traces et les logs. Le script contient la correspondance, donc il ne doit pas être commenté en séance, et la consigne demande de ne pas lire le ConfigMap avant d'avoir une hypothèse.
- Le script se trouve dans le clone du dépôt et reste lisible par les participants : la consigne est pédagogique, pas une protection technique.
- Les autres flags du ConfigMap (`adServiceHighCpu`, `adServiceManualGc`, `kafkaQueueProblems`, `loadgeneratorFloodHomepage`) produisent des charges ou des rafales de requêtes, et `kafkaQueueProblems` joue sur des services désactivés dans `otel-values.yaml` : ils ne conviennent pas à un diagnostic en séance.
- `loadgeneratorFloodHomepage` vaut 100 activé : avec le `loadgenerator` à un utilisateur, cette rafale reste visible dans le quota Grafana Cloud. Le garder à `off`.
- Avant la séance, ouvrir l'URL de l'instance Grafana Cloud dans un navigateur : une instance de plan gratuit non sollicitée se met en veille et répond `503` avec « Your instance is loading ». L'ingestion OTLP continue de fonctionner pendant la veille, donc un échec d'affichage dans Grafana ne veut pas dire que la collecte est en panne. Réveiller l'instance quelques minutes avant de faire ouvrir Explore aux participants.
- Le fichier `.incident-dernier` ne contient qu'un chiffre : pour repartir du premier tirage d'un groupe, le supprimer puis relancer le script. Le cleanup du lab supprime `~/lab11` entier, donc ce fichier avec.
