# Lab 11 : Diagnostic d'incident sur l'OpenTelemetry Demo

# Objectifs

À la fin du lab, vous saurez :

- déployer l'OpenTelemetry Demo (Astronomy Shop) et se repérer dans son architecture et ses backends ;
- activer des pannes préconfigurées par feature flags et observer leurs symptômes ;
- mener un diagnostic du symptôme à la cause racine, en croisant métriques, traces et logs ;
- rédiger un compte rendu court (symptôme, preuves, cause) pour chaque incident ;
- retenir une méthode de diagnostic réutilisable sur une application réelle.

# Contenu

- [Environnement](#environnement)
- [1. Déployer la Demo et se repérer](#1-déployer-la-demo-et-se-repérer) : installer la Demo et situer ses composants.
- [2. Premier incident : une panne franche](#2-premier-incident--une-panne-franche) : des erreurs visibles côté utilisateur.
- [3. Deuxième incident : une dégradation](#3-deuxième-incident--une-dégradation) : lenteur ou consommation de ressources anormale.
- [4. Troisième incident : cas libre](#4-troisième-incident--cas-libre) : le participant choisit un scénario et le résout seul.
- [5. Synthèse : la méthode](#5-synthèse--la-méthode) : mettre en commun les démarches.
- [Cleanup](#cleanup)
- [Extra](#extra)

# Détail

## Environnement

<sub>1</sub> Ce lab se déroule sur une seule machine, `clt-N`. Vous travaillez depuis le terminal web de `clt-N`, dans `/root`, et le dépôt des labs y est déjà cloné dans `/root/opentelemetry-labs`.

La Demo OpenTelemetry (Astronomy Shop) est un site e-commerce de démonstration en microservices (une quinzaine de services : frontend, checkout, payment, product catalogue, cart, currency, shipping, email, etc.), instrumenté avec OpenTelemetry de bout en bout : traces, métriques et logs de tous les services convergent vers un **collector** embarqué, puis vers Jaeger, Prometheus et OpenSearch embarqués. Des feature flags permettent d'injecter des pannes réelles sans toucher au code.

<sub>2</sub> Le [lab 1](Lab_01_Socle.md) est recommandé pour la lecture des traces dans Jaeger. Aucun autre lab n'est exigé : la Demo embarque sa propre pile de collecte et ses backends.

La pile complète (application, Kafka, Jaeger, Prometheus, OpenSearch, Grafana) demande plusieurs gigaoctets : comptez 4 Go et plus, et ne démarrez pas d'autre stack pendant le lab.

<sub>3</sub> La Demo ne publie pas d'images applicatives versionnées : ses images sont étiquetées `latest` et suivent la branche par défaut. Associer ces images au tag 3.1.0 ne fonctionne pas (deux services désalignés : l'auto-instrumentation de `payment` et le contrôle de santé de `recommendation`), et le lab clone donc la branche par défaut. Les noms de flags, de panneaux et de variantes cités sont ceux du 30/11/2026 ; si la branche a évolué depuis, vérifiez-les dans l'interface.

| Composant | Version |
|---|---|
| OpenTelemetry Demo (branche par défaut) | fichiers du 30/11/2026, images `latest` |
| Image `otelcol-contrib` embarquée | 0.165.0 |
| Jaeger | 2.23.0 |
| Prometheus | v3.16.0 |
| Grafana | 13.3.1 |

### Ce que ce lab introduit, suppose et laisse

- Introduit : une méthode de diagnostic sur une application que l'on n'a pas écrite, le croisement des trois signaux (exemplars des métriques vers les traces, `trace_id` et `span_id` entre traces et logs), et la rédaction d'un compte rendu d'incident.
- Suppose vu : la lecture d'une trace et d'un log relié à sa trace. Aucun lab n'est exigé : la Demo embarque sa propre pile de collecte et de backends.
- Laisse : la collecte ([lab 1](Lab_01_Socle.md), [lab 3](Lab_03_Kubernetes.md), [lab 4](Lab_04_Ansible_Jinja2.md)), l'instrumentation ([lab 5](Lab_05_NodeJS_Nginx.md) à [lab 7](Lab_07_Instrumentation_Manuelle.md)), et l'exploitation du **collector** ([lab 10](Lab_10_Exploitation.md)). Ce lab croise les trois signaux pour remonter à une cause, il n'enseigne pas la façon de les produire.

### Interfaces et ports

Le compose de la Demo publie ces interfaces sur la machine `clt-N` :

| Interface | URL | Rôle |
|---|---|---|
| Boutique | `http://localhost:8080` | le site e-commerce |
| Feature flags | `http://localhost:8080/feature` | activation des pannes |
| Jaeger | `http://localhost:8080/jaeger/ui/` | traces |
| Grafana | `http://localhost:8080/grafana/` | métriques et logs (admin / `admin`) |
| Prometheus | `http://localhost:9090` | métriques |

## 1. Déployer la Demo et se repérer

<sub>4</sub> Clonez la Demo sur sa branche par défaut, puis démarrez-la :

```bash
git clone --depth 1 https://github.com/open-telemetry/opentelemetry-demo.git ~/otel-demo
cd ~/otel-demo
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml up -d
```

Le dépôt découpe sa pile en trois fichiers, et il faut les trois : `compose.yaml` pour l'application, `compose.full.yaml` pour Kafka et les services comptables, `compose.observability.yaml` pour le **collector** et les backends. Sans le deuxième, `kafkaQueueProblems` n'a aucun effet ; sans le troisième, Jaeger, Prometheus et Grafana ne démarrent pas.

<sub>5</sub> Le premier démarrage prend plusieurs minutes (téléchargement des images, près d'une trentaine de conteneurs). Sur une machine modeste, il peut s'arrêter sur `dependency failed to start: container kafka is unhealthy` : Kafka dépasse alors le délai de santé du compose. Dans ce cas, relancez exactement la même commande, les images sont déjà tirées et Kafka est prêt.

Vérifiez que les services sont sains :

```bash
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml ps --format "{{.Service}} {{.Status}}"
```

<sub>6</sub> Ouvrez la boutique sur `http://localhost:8080`, ajoutez un article au panier, et passez commande : le trafic de test alimente la télémétrie.

Repérez l'architecture dans Jaeger : sélectionnez le service `frontend` et ouvrez une trace. Vous y verrez la chaîne des services appelés (cart, checkout, currency, etc.) avec leurs durées et leurs statuts. Dans Grafana, ouvrez le tableau de bord `Demo Dashboard` : les panneaux `Error Rate by Span Name` et `Average Duration by Span Name` servent au diagnostic, et les panneaux de logs interrogent OpenSearch.

<sub>7</sub> Le schéma suivant montre les composants qui servent au diagnostic : l'application, sa collecte, et les trois backends.

```mermaid
---
title: Architecture de la Demo : application, collecte, backends
---
flowchart LR
  subgraph APP["Astronomy Shop"]
    FRONT["frontend"] --> CART["cart"]
    FRONT --> CHECK["checkout"]
    CHECK --> PAY["payment"]
    FRONT --> CUR["currency"]
  end
  APP -->|"OTLP"| OTC["otel-collector<br/>(embarqué)"]
  OTC -->|"traces"| JAE["Jaeger"]
  OTC -->|"métriques"| PROM["Prometheus"]
  OTC -->|"logs"| OS["OpenSearch"]

  classDef app fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef collector fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class FRONT,CART,CHECK,PAY,CUR app
  class OTC collector
  class JAE,PROM,OS backend
```

### Option de backend : la Connection OpenTelemetry de Grafana Cloud

La Demo embarque ses backends, et les parties suivantes les utilisent. Vous pouvez lui ajouter un backend managé : Grafana Cloud regroupe les trois signaux dans un portail géré (Tempo pour les traces, Mimir pour les métriques, Loki pour les logs), et son assistant de connexion, la **Connection OpenTelemetry**, fournit l'endpoint OTLP et les identifiants à recopier dans le **collector** de la Demo. D'autres backends se raccordent de la même façon (Datadog, Dynatrace notamment). Cette sous-section est optionnelle : faites-la juste après la partie 1 si vous voulez que le backend cloud reçoive aussi la télémétrie des incidents des parties 2 à 4.

<sub>8</sub> La création du compte se fait depuis votre navigateur, sur votre poste : le terminal web n'ouvre pas de portail. Sur [grafana.com](https://grafana.com/), choisissez le plan gratuit (`Free`) : il n'exige pas de carte bancaire et sa capacité suffit pour une séance.

Dans le portail Grafana Cloud, ouvrez `Connections`, puis `Add new connection`, cherchez `OpenTelemetry` et cliquez sur `Install`. Laissez vides les champs `Service Namespace` et `Service Instance ID`, puis l'assistant affiche les deux valeurs à recopier : l'endpoint OTLP de votre région (`https://otlp-gateway-prod-eu-west-0.grafana.net/otlp` : le vôtre peut différer) et une variable d'en-tête de la forme `Authorization=Basic <base64>`, qui encode votre identifiant d'instance et votre jeton API.

<sub>9</sub> Sur `clt-N`, recopiez ces valeurs dans un fichier de configuration hors de l'arbre Git de la Demo, puis montez-le dans le **collector** avec un fichier Compose additionnel. Le fichier que la Demo charge en dernier dans la configuration de son **collector** (`src/otel-collector/otelcol-config-extras.yml`) est l'emplacement prévu par le projet pour les backends personnels, mais il est suivi par Git : y écrire le jeton exposerait à un commit accidentel. Attention aussi à la sémantique de fusion des fichiers successifs : ils se fusionnent clé par clé, et les listes sont remplacées, pas concaténées. Le fichier ci-dessous reprend donc les exporteurs des couches précédentes (`debug`, `otlp_grpc/jaeger`, `span_metrics`, `otlp_http/prometheus`, `opensearch`), sans quoi les backends embarqués perdraient leurs données. Il active aussi les exemplars du connecteur `span_metrics` (désactivés par défaut), qui attachent le `trace_id` du span à l'origine de chaque point de métrique dérivée : c'est le croisement métriques-vers-traces cité dans les objectifs de ce lab. L'en-tête de l'assistant s'écrit `Authorization=Basic <base64>` ; dans le fichier, il devient `Authorization: "Basic <base64>"` : remplacez le premier signe égale par deux-points et une espace. Enfin, la ligne qui porte le jeton commence par une espace : avec `HISTCONTROL=ignoreboth` positionné par la première ligne du bloc, elle n'est pas enregistrée dans l'historique du terminal, qui sinon garderait le jeton en clair.

```bash
export HISTCONTROL=ignoreboth
mkdir -p /root/lab11
cd ~/otel-demo
GRAFANA_OTLP="https://otlp-gateway-prod-eu-west-0.grafana.net/otlp"   # <- endpoint de l'assistant Grafana Cloud
 GRAFANA_HEADERS="Basic MTIzNDU2NzpnbGNf..."                         # <- jeton : la ligne commence par une espace
cat > /root/lab11/grafana-cloud-extras.yml <<EOF
connectors:
  span_metrics:
    exemplars:
      enabled: true

exporters:
  otlp_http/grafana_cloud:
    endpoint: "$GRAFANA_OTLP"
    headers:
      Authorization: "$GRAFANA_HEADERS"

service:
  pipelines:
    traces:
      exporters: [debug, otlp_grpc/jaeger, span_metrics, otlp_http/grafana_cloud]
    metrics:
      exporters: [debug, otlp_http/prometheus, otlp_http/grafana_cloud]
    logs:
      exporters: [debug, opensearch, otlp_http/grafana_cloud]
EOF
chmod 600 /root/lab11/grafana-cloud-extras.yml
cat > /root/lab11/compose.grafana-cloud.yaml <<'EOF'
# Monte la configuration grafana-cloud-extras.yml a la place du fichier
# extras de la Demo : le fichier avec le jeton reste hors de l'arbre Git.
services:
  otel-collector:
    volumes:
      - /root/lab11/grafana-cloud-extras.yml:/etc/otelcol-config-extras.yml:ro
EOF
```

Validez la configuration fusionnée, comme au [lab 10](Lab_10_Exploitation.md), puis recréez le **collector** pour appliquer le nouveau montage (un simple `restart` conserverait le conteneur existant et son ancien montage) :

```bash
COMPOSE="-f compose.yaml -f compose.full.yaml -f compose.observability.yaml -f /root/lab11/compose.grafana-cloud.yaml"
docker compose $COMPOSE run --rm --no-deps otel-collector \
  validate --feature-gates=service.profilesSupport \
  --config=/etc/otelcol-config.yml --config=/etc/otelcol-config-full.yml \
  --config=/etc/otelcol-config-observability.yml --config=/etc/otelcol-config-extras.yml
docker compose $COMPOSE up -d --force-recreate --no-deps otel-collector
```

<sub>10</sub> À partir de là, gardez le quatrième fichier `-f` sur toutes les commandes Compose de ce lab : sans lui, un `up -d` recréerait le **collector** avec la configuration d'origine et l'export vers le cloud s'arrêterait. Les commandes des parties suivantes ne recréent rien et peuvent conserver leurs trois fichiers.

La commande `validate` ne produit rien : la configuration fusionnée est acceptée. Attendez deux à trois minutes que le générateur de charge alimente le backend cloud, puis vérifiez dans le portail Grafana Cloud : la page de la connection liste les signaux reçus, et `Explore` donne les trois sources, Tempo (les traces du service `frontend`), Mimir (la série `traces_span_metrics_calls_total`, celle des métriques dérivées) et Loki (les logs). L'espace de noms des services de la Demo est `opentelemetry-demo`.

<sub>11</sub> Le plan gratuit a des limites (séries de métriques, volume de traces et de logs) : si le portail signale un dépassement, réduisez d'abord la charge depuis l'interface du générateur (`http://localhost:8080/loadgen/`), et remontez-la pour les incidents des parties suivantes.

## 2. Premier incident : une panne franche

Dans l'interface feature flags (`http://localhost:8080/feature`), activez le flag `paymentFailure` et choisissez la variante `100 %` : le service `payment` refuse alors chaque demande de paiement. Attendez une à deux minutes que le générateur de charge produise des commandes et que la métrique dérivée atteigne Prometheus.

<sub>12</sub> Le symptôme est visible côté utilisateur : la commande échoue à l'étape du paiement, et la boutique affiche que le paiement n'a pas pu être traité.

Menez le diagnostic dans l'ordre des signaux : les métriques d'abord, puis la trace, puis les logs.

<sub>13</sub> Dans Grafana, le panneau `Error Rate by Span Name` montre le taux d'erreur des spans `charge` du service `payment` qui monte. La même lecture est possible dans Prometheus :

```bash
curl -s http://localhost:9090/api/v1/query \
  --data-urlencode "query=sum(rate(traces_span_metrics_calls_total{span_name=\"charge\",status_code=\"STATUS_CODE_ERROR\"}[2m]))" \
  | jq -r ".data.result[0].value[1] // \"vide\""
```

```text
0.02279184235818292
```

Si la réponse est `vide`, attendez encore : la métrique dérivée apparaît avec un peu de retard après l'activation du flag. Dans Jaeger, filtrez les traces du service `payment` avec le filtre d'erreurs : le span `charge` porte le message d'erreur renvoyé par le service. Dans les logs corrélés (Grafana, source OpenSearch), l'entrée d'avertissement de `payment` porte le `traceId` de la trace fautive, à reporter dans la recherche de Jaeger.

<sub>14</sub> Le schéma suivant montre la chaîne du diagnostic, du symptôme côté utilisateur à la cause dans le service :

```mermaid
---
title: Diagnostic d'une panne franche : du symptôme à la cause
---
flowchart LR
  SYMPT["symptôme<br/>commande refusée au paiement"] --> METR["métriques<br/>taux d'erreur en hausse sur charge"]
  METR --> TRACE["trace en erreur<br/>(Jaeger, filtre erreurs)"]
  TRACE --> LOG["log corrélé<br/>(même traceId)"]
  LOG --> CAUSE["cause : le service payment<br/>refuse la demande"]

  classDef etape fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d

  class SYMPT,METR,TRACE,LOG etape
  class CAUSE ok
```

Notez le compte rendu de l'incident : symptôme (paiement refusé), preuves (métrique d'erreur, trace en erreur, log), cause (le service payment), correctif proposé (désactiver le flag).

<sub>15</sub> Désactivez le flag et vérifiez la reprise : le taux d'erreur retombe, et les commandes passent à nouveau.

## 3. Deuxième incident : une dégradation

Ici, pas d'erreur visible : le site répond, mais les commandes s'accumulent. Activez le flag `kafkaQueueProblems` et choisissez la variante `1sec` : le consommateur `fraud-detection` attend une seconde par message consommé, tandis que `checkout` continue de produire au même rythme. Attendez deux minutes : le lag du groupe de consommateurs monte alors que les nouvelles commandes arrivent.

<sub>16</sub> Le diagnostic passe par les durées et non par les erreurs : dans Jaeger, triez les traces de `checkout` par durée décroissante, ou cherchez les traces plus lentes qu'une seconde. Les spans de publication du sujet `orders` s'allongent, et la trace montre le span qui prend le temps.

Les métriques confirment : dans Grafana, le panneau `Average Duration by Span Name` montre la hausse sur les spans de publication. Le lag du groupe de consommateurs, exposé par le receiver `kafkametrics` du **collector**, monte dans Prometheus. Les logs de `fraud-detection` répètent `Consumer processing delayed: sleeping 1000ms` avec le `trace_id` du message en cours.

<sub>17</sub> Interrogez le lag dans Prometheus :

```bash
curl -s http://localhost:9090/api/v1/query \
  --data-urlencode "query=sum(kafka_consumer_group_lag_sum_ratio)" \
  | jq -r ".data.result[0].value[1]"
```

```text
7946
```

Le chiffre exact dépend du trafic : c'est sa croissance tant que le flag est actif qui compte, pas sa valeur absolue.

<sub>18</sub> Notez la différence avec le premier incident : l'absence d'erreur ne veut pas dire absence de problème. Le signal de diagnostic est la latence, et ici le lag, pas le taux d'erreur.

Désactivez le flag et vérifiez le retour à la normale : les durées reviennent à leur niveau habituel.

## 4. Troisième incident : cas libre

<sub>19</sub> Choisissez un flag parmi ceux de la Demo (`productCatalogFailure`, `emailMemoryLeak`, `imageSlowLoad`, `productCatalogLockContention`, etc.), appliquez la méthode du premier incident de bout en bout, sans guide : observer le symptôme sur la boutique, formuler une hypothèse, la vérifier dans les trois signaux, nommer la cause.

Un nom de flag ne dit pas tout : `cartFailure` ne fait pas échouer l'ajout au panier, il remplace le magasin du panier par un hôte injoignable, ce qui bloque le vidage du panier et se traduit par un délai d'attente. C'est le genre d'écart qu'un diagnostic aux trois signaux révèle, et qu'une lecture du seul intitulé du flag laisserait passer.

<sub>20</sub> Rédigez le compte rendu court : symptôme, preuves, cause, correctif proposé. Assumez un diagnostic incomplet : si la preuve manque (traces échantillonnées, logs absents), dites ce qui manque et pourquoi.

## 5. Synthèse : la méthode

Comparez les chemins suivis par les participants : les signaux consultés ne sont pas toujours les mêmes, mais l'ordre l'est. Formalisez la méthode en cinq étapes : observer le symptôme côté utilisateur, circonscrire le service avec les métriques, isoler la cause avec la trace, confirmer avec le log, proposer un correctif.

<sub>21</sub> Les limites de la méthode : les trous de collecte (un service sans logs ou sans traces), l'échantillonnage (une trace lente peut disparaître si elle est échantillonnée en amont), et les dépendances invisibles (un service en aval absent des traces). La confrontation à un cas où la télémétrie manque montre pourquoi l'exploitation d'un **collector** (lab 10) conditionne le diagnostic.

## Cleanup

Arrêtez et supprimez la Demo et ses volumes :

```bash
cd ~/otel-demo
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml down -v
```

<sub>22</sub> Le dossier `~/otel-demo` peut être conservé pour rejouer le lab. Le compte Grafana Cloud créé à la sous-section de la partie 1 reste en place après le cleanup : la télémétrie cesse d'être envoyée avec l'arrêt des conteneurs. Le jeton de la connection reste valide ; si vous ne comptez pas réutiliser le backend cloud, révoquez-le depuis la page de la connection dans le portail. Les fichiers de `/root/lab11` ne dépendent d'aucun dépôt Git : le jeton qu'ils contiennent n'y est pas versionné.
