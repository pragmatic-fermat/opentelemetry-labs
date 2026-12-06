# Lab 7 - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| 1. Démarrer sans instrumentation | 15 min |
| 2. SDK | 25 min |
| 3. Spans dans shop (avec pseudoanonymisation OTTL) | 35 min |
| 4. Propagation (client, serveur, panne) | 35 min |
| Cleanup + Extra | 15 min |

Total indicatif : environ 2 h.

## Architecture du lab

Le lab se déroule entièrement sur la machine cliente `clt-N` :
- `shop` (port 8080) et `inventory` (port 8081) forment l'application e-commerce en microservices Python ;
- Le **collector** local (port 4318) reçoit les traces en OTLP/HTTP et les achemine vers Jaeger ;
- Jaeger (port 16686) stocke les traces en mémoire vive et fournit l'interface de visualisation.

Les composants Loki et Grafana ont été retirés de la stack pour concentrer le lab 7 exclusivement sur le signal traces (spans, attributs, événements, erreurs, propagation de contexte W3C et pseudoanonymisation OTTL), conformément aux objectifs du cours.

## Rejeus du 22 et du 23 novembre 2026 (clt-0)

Le rejeu complet a été validé deux fois sur `clt-0` : le 22 novembre avec les chemins d'origine, puis le 23 novembre après la refonte terminologique (dossier `~/lab07`, dossier fourni `config/lab07/`, projet Compose `lab07`, attribut de ressource `deployment.environment.name=lab7`). Les captures d'écran ont été refaites lors du second passage pour refléter la nouvelle valeur.

- **Partie 1 (Démarrage)** : build de l'image Python et démarrage des conteneurs. Les commandes `./order.sh` retournent 201 (coffee), 409 (mug, stock insuffisant) et 404 (pizza, inconnu). Seul le service `jaeger` est enregistré dans Jaeger.
- **Partie 2 (SDK)** : écriture de `app/telemetry.py`. Le smoke test exécuté via `docker compose exec -T shop python -` produit un span dans Jaeger sous le service `smoke-test`. Les commandes applicatives fonctionnent sans émettre de traces.
- **Partie 3 (Spans dans shop)** : écriture de `app/shop_handler.py`. Les commandes génèrent des spans avec attributs HTTP et métier (`order.sku`, `order.qty`, `order.total`, `customer.id`, `enduser.id`). La commande `pizza` produit le statut d'erreur OTLP `code: 2`, et `mug` génère l'événement `stock.insufficient`.
- **Pseudoanonymisation OTTL** : ajout de `otelcol/anonymize.yaml` avec `Substring(SHA256(...), 0, 8)` sur `enduser.id`. Après recréation du **collector**, `enduser.id` vaut `2bd806c9` pour l'utilisateur `alice`, tandis que `customer.id` reste `alice`.
- **Partie 4 (Propagation)** :
  - Côté inventory (`app/inventory_handler.py`) : sans injection client, `shop` et `inventory` génèrent deux `traceId` distincts.
  - Côté shop (`app/inventory_client.py`) : l'appel `inject(headers)` insère l'en-tête W3C `traceparent`. La trace distribuée relie les deux services et totalise 4 spans (`POST /orders` -> `GET inventory` -> `GET /stock/{sku}` -> `load_stock`).
  - Test de panne (`docker compose stop inventory`) : la commande retourne 502, et le span client `GET inventory` passe en erreur avec l'événement `exception` capturé automatiquement par le bloc `with`.
- **Captures d'écran** : les trois captures d'écran réelles du lab ont été prises avec Playwright sur l'interface Jaeger (`img/lab07-jaeger-shop-attributes.png`, `img/lab07-jaeger-trace-complete.png`, `img/lab07-jaeger-panne-exception.png`).
- **Baggage** : la sous-section de la partie 4 a été rejouée. Le log d'`inventory` montre l'en-tête `baggage: customer.tier=gold`, et l'attribut `customer.tier` est présent sur le span `GET /stock/{sku}`. La trace reste à quatre spans et la panne d'`inventory` produit toujours le 502 et le span client en erreur.
- **Cleanup** : `docker compose down -v --rmi local` et suppression de `~/lab07`. Tous les ports sont vérifiés libres.

## Points d'attention sur le baggage

- Un baggage n'est pas un attribut de span : il faut le lire dans le contexte reçu et l'écrire explicitement sur le span. L'erreur classique est de croire qu'il apparaît seul dans le backend.
- Le baggage est transmis à tous les services en aval, y compris des services tiers. Ne pas y placer de donnée personnelle ni de secret.
- La valeur `customer.tier=gold` du lab est une valeur de démonstration, non personnelle. La pseudoanonymisation de `enduser.id` montre comment traiter une donnée personnelle avant export.

## Rejeu du 6 décembre 2026 (clt-0)

Troisième rejeu complet sur `clt-0`. Parcours intégral validé : démarrage de la stack Compose, écriture de `telemetry.py` et smoke test, instrumentation de `shop_handler.py` (attributs HTTP et métier, statut d'erreur `code: 2` sur `pizza`, événement `stock.insufficient` sur `mug`), pseudoanonymisation de `enduser.id` (`2bd806c9`) par `otelcol/anonymize.yaml`, propagation W3C (`extract` dans `inventory_handler.py` puis `inject` dans `inventory_client.py` donnant 4 spans répartis entre `shop` et `inventory`), propagation du baggage `customer.tier=gold`, simulation de panne (`502` et événement `exception` sur `GET inventory`), puis cleanup complet.

Enrichissements et corrections apportés à la suite de ce rejeu :

- **Deux schémas Mermaid** : ajout d'un schéma d'architecture dans la section Environnement (les deux conteneurs Flask, leurs modules Python, l'export OTLP/HTTP vers le **collector** avec `transform/anonymize`, puis Jaeger) et d'un schéma de séquence en partie 4 montrant l'imbrication des 4 spans (`SERVER`, `CLIENT`, `SERVER`, `INTERNAL`), les attributs métier et la propagation des en-têtes `traceparent` et `baggage`.
- **Terminologie « pseudoanonymiser »** : remplacement de « hacher » et « anonymiser » par « pseudoanonymiser » pour décrire le remplacement de `enduser.id` par une empreinte déterministe (`SHA256` tronqué à 8 caractères), qui conserve la capacité de corréler deux requêtes d'un même utilisateur sans exposer son identifiant en clair.
- **Distinction entre attributs personnalisés et conventions sémantiques** : affichage complet des sept attributs du span `POST /orders`, ajout de `.doubleValue` dans le filtre `jq` (pour `order.total`), encart expliquant le préfixage par domaine métier (`order.*`, `customer.*`), et ajout d'une commande `jq` vérifiant l'événement `stock.insufficient` sur la trace `mug`.
- **Preuve sur le baggage** : ajout d'une requête `jq` listant les spans porteurs de `customer.tier`, prouvant que seul `inventory : GET /stock/{sku}` porte l'attribut après copie explicite par `span.set_attribute`.
- **Délais d'export et script `order.sh`** : ajout de `sleep 6` après les commandes `./order.sh` précédant une requête Jaeger (le `BatchSpanProcessor` Python exporte toutes les 5 secondes par défaut), alignement de l'ordre de sortie `customer.id` / `enduser.id`, et suppression du saut de ligne de `jsonify()` dans `config/lab07/order.sh` pour afficher `{"status":"accepted","total":9.0} [201]` sur une seule ligne.
- **Attentes après les redémarrages** : ajout de `sleep 3` après chacune des cinq commandes `docker compose restart shop inventory` et après le smoke test de la partie 2. Rejoué d'un bloc en un seul shell, la première commande `./order.sh` échouait avec `curl 56` tant que le serveur Flask n'était pas prêt, et la liste des services n'affichait pas encore `smoke-test` juste après le `shutdown()` du smoke test.

## Pièges constatés et corrections appliquées

- **Directive command manquante pour shop** : dans `compose.yaml`, le service `shop` ne définissait pas de commande, retombant sur le `CMD ["python3"]` du conteneur qui s'arrêtait immédiatement lors des redémarrages. La directive `command: ["python", "shop.py"]` a été ajoutée.
- **Suppression de Loki et Grafana** : simplification de la stack (`compose.yaml` et `otelcol/config.yaml`), suppression des références correspondantes dans le lab et dans le dossier de configuration.
- **Pédagogie Python renforcée** : ajout de commentaires pas-à-pas dans chaque bloc de code (`telemetry.py`, `shop_handler.py`, `inventory_handler.py`, `inventory_client.py`) et encarts explicatifs sur le gestionnaire de contexte `with`, l'extraction/injection W3C, et la manipulation des dictionnaires pour les participants non-développeurs.
