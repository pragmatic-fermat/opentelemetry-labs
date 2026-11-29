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

<sub>3</sub> Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| OpenTelemetry Demo (compose et feature flags) | 3.1.0 |
| Images applicatives de la Demo et OpenSearch | `latest` (le dépôt épingle les fichiers, pas les images) |
| Image `otelcol-contrib` embarquée | 0.159.0 |
| Jaeger | 2.19.0 |
| Prometheus | v3.13.1 |
| Grafana | 13.1.0 |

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
| Jaeger | `http://localhost:16686` | traces |
| Grafana | `http://localhost:3000` | métriques et logs (OpenSearch) |
| Prometheus | `http://localhost:9090` | métriques |

## 1. Déployer la Demo et se repérer

<sub>4</sub> Clonez la Demo au tag de la version épinglée, puis démarrez-la :

```bash
git clone --depth 1 --branch 3.1.0 https://github.com/open-telemetry/opentelemetry-demo.git ~/otel-demo
cd ~/otel-demo
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml up -d
```

Le dépôt découpe sa pile en trois fichiers, et il faut les trois : `compose.yaml` pour l'application, `compose.full.yaml` pour Kafka et les services comptables, `compose.observability.yaml` pour le **collector** et les backends. Sans le deuxième, `kafkaQueueProblems` n'a aucun effet ; sans le troisième, Jaeger, Prometheus et Grafana ne démarrent pas.

<sub>5</sub> Le premier démarrage prend plusieurs minutes (téléchargement des images, près d'une trentaine de conteneurs). Vérifiez que les services sont sains :

```bash
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml ps --format "{{.Service}} {{.Status}}"
```

Ouvrez la boutique sur `http://localhost:8080`, ajoutez un article au panier, et passez commande : le trafic de test alimente la télémétrie.

<sub>6</sub> Repérez l'architecture dans Jaeger : sélectionnez le service `frontend` et ouvrez une trace. Vous y verrez la chaîne des services appelés (cart, checkout, currency, etc.) avec leurs durées et leurs statuts. Dans Grafana, ouvrez le tableau de bord `Demo Dashboard` : les panneaux `Error Rate by Span Name` et `Average Duration by Span Name` servent au diagnostic, et les panneaux de logs interrogent OpenSearch.

Le schéma suivant montre les composants qui servent au diagnostic : l'application, sa collecte, et les trois backends.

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

## 2. Premier incident : une panne franche

<sub>7</sub> Dans l'interface feature flags (`http://localhost:8080/feature`), activez le flag `cartFailure` et choisissez la variante `100 %` : le service `cart` répond alors en erreur à chaque ajout au panier.

Le symptôme est visible côté utilisateur : le site e-commerce affiche une erreur quand on ajoute un article au panier.

<sub>8</sub> Menez le diagnostic dans l'ordre des signaux : les métriques d'abord, puis la trace, puis les logs.

Dans Grafana, le panneau `Error Rate by Span Name` montre le taux d'erreur des spans de `cart` qui monte. Dans Jaeger, filtrez les traces du service `cart` avec le filtre d'erreurs : les traces échouées portent le message d'erreur renvoyé par `cart`. Dans les logs corrélés (Grafana, source OpenSearch), l'entrée d'erreur du service `cart` porte le `trace_id` de la trace fautive.

<sub>9</sub> Le schéma suivant montre la chaîne du diagnostic, du symptôme côté utilisateur à la cause dans le service :

```mermaid
---
title: Diagnostic d'une panne franche : du symptôme à la cause
---
flowchart LR
  SYMPT["symptôme<br/>erreur visible sur le site"] --> METR["métriques<br/>taux d'erreur en hausse sur cart"]
  METR --> TRACE["trace en erreur<br/>(Jaeger, filtre erreurs)"]
  TRACE --> LOG["log corrélé<br/>(même trace_id)"]
  LOG --> CAUSE["cause : le service cart<br/>répond en erreur"]

  classDef etape fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d

  class SYMPT,METR,TRACE,LOG etape
  class CAUSE ok
```

Notez le compte rendu de l'incident : symptôme (erreur sur le panier), preuves (métrique d'erreur, trace en erreur, log), cause (le service cart), correctif proposé (désactiver le flag).

<sub>10</sub> Désactivez le flag et vérifiez la reprise : le taux d'erreur retombe, et le site répond à nouveau.

## 3. Deuxième incident : une dégradation

Ici, pas d'erreur visible : le site répond, mais lentement. Activez le flag `kafkaQueueProblems`, variante `on` : à chaque commande, le service `checkout` publie cent messages supplémentaires dans la file Kafka et introduit un délai côté consommateur.

<sub>11</sub> Le diagnostic passe par les durées et non par les erreurs : dans Jaeger, triez les traces de `checkout` par durée décroissante, ou cherchez les traces plus lentes qu'une seconde. Les spans producteur du sujet `orders` s'allongent, et la trace montre le span qui prend le temps.

Les métriques confirment : dans Grafana, le panneau `Average Duration by Span Name` montre la hausse sur les spans de publication. Le lag du groupe de consommateurs, exposé par le receiver `kafkametrics` du **collector**, monte dans Prometheus. Les logs de `checkout` portent `Done with #100 messages for overload simulation.`, et ceux de `fraud-detection` répètent `FeatureFlag 'kafkaQueueProblems' is enabled, sleeping 1 second`.

<sub>12</sub> Notez la différence avec le premier incident : l'absence d'erreur ne veut pas dire absence de problème. Le signal de diagnostic est la latence, et ici le lag, pas le taux d'erreur.

Désactivez le flag et vérifiez le retour à la normale : les durées reviennent à leur niveau habituel.

## 4. Troisième incident : cas libre

<sub>13</sub> Choisissez un flag parmi ceux de la version retenue de la Demo (`paymentFailure`, `productCatalogFailure`, `emailMemoryLeak`, etc.), appliquez la méthode du premier incident de bout en bout, sans guide : observer le symptôme sur la boutique, formuler une hypothèse, la vérifier dans les trois signaux, nommer la cause.

Rédigez le compte rendu court : symptôme, preuves, cause, correctif proposé. Assumez un diagnostic incomplet : si la preuve manque (traces échantillonnées, logs absents), dites ce qui manque et pourquoi.

## 5. Synthèse : la méthode

<sub>14</sub> Comparez les chemins suivis par les participants : les signaux consultés ne sont pas toujours les mêmes, mais l'ordre l'est. Formalisez la méthode en cinq étapes : observer le symptôme côté utilisateur, circonscrire le service avec les métriques, isoler la cause avec la trace, confirmer avec le log, proposer un correctif.

Les limites de la méthode : les trous de collecte (un service sans logs ou sans traces), l'échantillonnage (une trace lente peut disparaître si elle est échantillonnée en amont), et les dépendances invisibles (un service en aval absent des traces). La confrontation à un cas où la télémétrie manque montre pourquoi l'exploitation d'un **collector** (lab 10) conditionne le diagnostic.

## Cleanup

<sub>15</sub> Arrêtez et supprimez la Demo et ses volumes :

```bash
cd ~/otel-demo
docker compose -f compose.yaml -f compose.full.yaml -f compose.observability.yaml down -v
```

Le dossier `~/otel-demo` peut être conservé pour rejouer le lab.
