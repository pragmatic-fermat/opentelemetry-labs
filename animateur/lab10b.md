# Lab 10B - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| Environnement et mise en place | 10 min |
| 1. Répartir les traces entre deux **gateways** | 25 min |
| 2. Authentifier le receiver de la **gateway** | 25 min |
| 3. Rendre la file persistante | 30 min |
| 4. Provoquer la saturation et dimensionner | 30 min |
| 5. Reconstruire la distribution pour la configuration réelle | 25 min |
| Cleanup | 5 min |

Total indicatif : environ 2 h 30. La partie 5 comprend l'attente de compilation du binaire par l'image du builder. En cas de retard, la partie 5 peut être donnée en démonstration, puis la partie 4 raccourcie en réduisant la fenêtre d'observation de quarante-cinq à trente secondes.

## Points d'attention

- Le démarrage se fait en deux temps : les backends et les deux **gateways**, puis l'**agent** et le générateur. Un démarrage simultané produit des erreurs `DeadlineExceeded` et `couldn't find the exporter for the endpoint` pendant quelques secondes, parce que le résolveur `static` de l'exporter `load_balancing` construit ses sous-exporters au démarrage.
- L'**agent** tourne en root (`user: "0:0"` dans `compose.yaml`) : sans cela, l'extension `file_storage` échoue avec `permission denied` sur le volume nommé de la file.
- L'authentification du receiver passe par l'extension `basicauth/server` côté **gateway** et par l'en-tête `authorization` de l'exporter OTLP côté **agent**. L'extension `basicauth/client` fournit des credentials gRPC par requête, refusés sans TLS (`grpc: the credentials require transport level security`) : ce choix garde le lab sur l'authentification seule, sans reprendre TLS et mTLS.
- Les pannes de **gateway** se provoquent avec `docker compose pause`, pas `stop` : un conteneur arrêté quitte le réseau du compose, son nom ne résout plus, et le résolveur `static` perd ses endpoints. La suspension conserve la résolution DNS tout en bloquant les réponses OTLP.
- Pour appliquer une nouvelle valeur de `RATE`, le générateur est recréé avec `docker compose up -d --no-deps generator` : sans `--no-deps`, Compose tente aussi de démarrer les **gateways** suspendues et affiche `cannot start a paused container`.
- En partie 2, redémarrer les **gateways** avant de lancer `./reload.sh`, pour que le receiver exigeant l'authentification soit en place quand l'**agent** redémarre.
- Les valeurs des compteurs des parties 1 et 4 dépendent du trafic aléatoire et de la fenêtre d'observation. Ce sont la présence des compteurs `otelcol_exporter_enqueue_failed_spans` et `otelcol_receiver_refused_spans`, et le rapport `queue_size / queue_capacity`, qui font la preuve, pas les nombres exacts des sorties attendues.
- `otelcol_exporter_sent_spans` peut dépasser `otelcol_receiver_accepted_spans` après la correction de la partie 4 : la file persistante rejoue son reliquat de la partie 3.
- Le cleanup remet les **gateways** en service avant `docker compose down -v`, sans quoi Docker refuse de supprimer des conteneurs suspendus.

## Rejeu du 13 décembre 2026 (clt-0)

Rejeu complet sur le groupe 0 reconstruit manuellement avec `doctl` (sans TFC), répété trois fois : une fois pendant la rédaction, une fois depuis un état machine nettoyé, et une fois après la fusion de la PR n° 127, cette dernière enchaînée après le rejeu complet du lab 10A (35 blocs, tous au code 0). Les cinq parties ont été exécutées dans l'ordre sur `clt-N`, avec les configurations et les commandes de l'énoncé.

Corrections apportées pendant le rejeu :

- démarrage en deux temps, pour supprimer les erreurs d'export des premières secondes ;
- `user: "0:0"` sur le service `agent`, après l'échec `permission denied` de l'extension `file_storage` ;
- remplacement de l'extension `basicauth/client` par l'en-tête `authorization`, après l'échec `grpc: the credentials require transport level security` ;
- `docker compose pause` à la place de `stop`, après la disparition des noms `gateway-1` et `gateway-2` du DNS du compose ;
- ajout de `retry_on_failure` sur l'exporter `load_balancing` en partie 4, pour que la file reste pleine et fasse apparaître `otelcol_exporter_enqueue_failed_spans` ;
- `--no-deps` sur la recréation du générateur, et `unpause` avant `./reload.sh` lors de la correction de la partie 4.

Constats validés : répartition des traces sans intersection entre les deux **gateways**, trois spans d'une même trace sur une seule **gateway**, refus `Unauthenticated` sans en-tête, file de 5 lots conservée à travers un redémarrage de l'**agent** puis vidée, saturation à 10 lots sur 10 avec refus à l'entrée du receiver, reprise après correction.
