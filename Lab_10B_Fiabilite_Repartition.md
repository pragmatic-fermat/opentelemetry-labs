# Lab 10B : Fiabilité et répartition de la chaîne de **collectors**

# Objectifs

À la fin du lab, vous saurez :

- répartir les spans d'une même trace vers une seule **gateway** avec l'exporter `load_balancing` et `routing_key: traceID`, et vérifier ce regroupement par `trace_id` ;
- authentifier le receiver d'une **gateway** avec l'extension `basicauth` et l'en-tête `authorization` de l'**agent**, et reconnaître un refus dans les métriques internes et les logs du **collector** ;
- rendre une file (queue) persistante avec l'extension `file_storage`, et vérifier la reprise des lots après un redémarrage de l'**agent** ;
- provoquer la saturation d'une file, lire `otelcol_receiver_refused_spans` et `otelcol_exporter_enqueue_failed_spans`, puis dimensionner `sending_queue` et `retry_on_failure` ;
- compléter une distribution construite avec l'OpenTelemetry Collector Builder pour qu'elle exécute la configuration réelle du parc, et en mesurer le coût en taille.

# Contenu

- [Environnement](#environnement)
- [1. Répartir les traces entre deux **gateways**](#1-répartir-les-traces-entre-deux-gateways) : exporter `load_balancing`, `routing_key: traceID`, contrôle du regroupement par `trace_id`.
- [2. Authentifier le receiver de la **gateway**](#2-authentifier-le-receiver-de-la-gateway) : extension `basicauth` côté serveur, en-tête `authorization` côté **agent**, client sans identité refusé.
- [3. Rendre la file persistante](#3-rendre-la-file-persistante) : extension `file_storage`, `sending_queue.storage`, reprise après redémarrage.
- [4. Provoquer la saturation et dimensionner](#4-provoquer-la-saturation-et-dimensionner) : capacité de la file, débit du générateur, backpressure, correction.
- [5. Reconstruire la distribution pour la configuration réelle](#5-reconstruire-la-distribution-pour-la-configuration-réelle) : manifeste du builder, composants nécessaires, taille du binaire.
- [Cleanup](#cleanup)

# Détail

## Environnement

<sub>1</sub> Ce lab se déroule sur une seule machine, `clt-N`, depuis son terminal web, dans `/root`, où le dépôt des labs est déjà cloné. Il déploie lui-même sa stack Docker Compose sur `clt-N`, avec un générateur de trafic, un **collector** en **agent**, deux **collectors** en **gateway**, Jaeger et Prometheus. Les fichiers fournis dans `config/lab10b/` donnent la définition complète de cette stack et les configurations de chaque **collector** : le lab ne réutilise pas la stack du [lab 10A](Lab_10A_Exploitation.md), et son cleanup remet la machine dans l'état cloud-init.

Aucun service ni ressource d'un autre lab n'est supposé en place. Le [lab 10A](Lab_10A_Exploitation.md) est conseillé : il présente les métriques internes, les compteurs de file, la commande de validation et la distribution réduite, qui ne sont pas réexpliqués ici.

<sub>2</sub> Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| Image du **collector** (distribution `otelcol-contrib`) | 0.165.0 |
| Image de l'OpenTelemetry Collector Builder | 0.165.0 |
| Jaeger | 2.23.0 |
| Prometheus | v3.16.0 |
| Générateur de trafic | image `python:3.12.10-alpine` |
| Image de comparaison des binaires | `alpine:3.21` |

Versions vérifiées dans les registres et sur `clt-N` le 2026-12-13.

<sub>3</sub> Le schéma suivant montre la chaîne complète et le chemin des traces :

```mermaid
---
title: "Stack du lab 10B : agent, deux gateways et backends"
---
flowchart LR
  subgraph CLT["Machine clt-N (Docker Compose)"]
    GEN["générateur"] -->|"OTLP/HTTP 4318"| AG["agent<br/>load_balancing"]
    AG -->|"OTLP/gRPC 4317<br/>routing_key: traceID"| GW1["gateway-1"]
    AG -->|"OTLP/gRPC 4317<br/>routing_key: traceID"| GW2["gateway-2"]
    GW1 -->|"OTLP/gRPC"| JAE["Jaeger<br/>UI 16686"]
    GW2 -->|"OTLP/gRPC"| JAE
    AG -.->|"métriques internes 8888"| PROM["Prometheus 9090"]
    GW1 -.->|"métriques internes 8888"| PROM
    GW2 -.->|"métriques internes 8888"| PROM
  end

  classDef app fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef collector fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class GEN app
  class AG,GW1,GW2 collector
  class JAE,PROM backend
```

Les fichiers fournis dans `config/lab10b/` :

| Fichier | Rôle |
|---|---|
| `compose.yaml` | les six services, sur `clt-N` |
| `agent/config.yaml` | configuration de départ de l'**agent** (les parties 2, 3 et 4 la remplacent) |
| `gateway/config.yaml` | configuration commune aux deux **gateways** (la partie 2 la remplace) |
| `generator.py` | trafic simulé, avec `trace_id` partagé et identifiant `RATE` |
| `prometheus/prometheus.yml` | scrape des métriques internes des trois **collectors** |
| `reload.sh` | valide la configuration de l'**agent**, puis le redémarre |
| `builder-config.yaml` | manifeste du builder de la partie 5 |

<sub>4</sub> Les métriques internes de l'**agent** sont publiées sur `127.0.0.1:8888`, celles des **gateways** sur `127.0.0.1:8889` et `127.0.0.1:8890`. Les interfaces web sont accessibles depuis votre navigateur sur le nom de la machine : Jaeger sur `http://$CLT_HOST:16686` et Prometheus sur `http://$CLT_HOST:9090`. Les commandes du lab s'exécutent dans le terminal de cette même machine et emploient `localhost`.

### Mise en place

Copiez la configuration fournie, puis démarrez les backends et les deux **gateways** avant l'**agent** : le résolveur statique de l'exporter `load_balancing` a besoin que ses endpoints existent au démarrage.

```bash
rm -rf ~/lab10b
mkdir -p ~/lab10b
cp -r ~/opentelemetry-labs/config/lab10b/. ~/lab10b/
cd ~/lab10b
docker compose up -d jaeger prometheus gateway-1 gateway-2
sleep 12
docker compose up -d
```

<sub>5</sub> Attendez une quinzaine de secondes, puis vérifiez que les six services tournent :

```bash
sleep 15
docker compose ps --format "{{.Service}} {{.State}}"
```

```text
agent running
gateway-1 running
gateway-2 running
generator running
jaeger running
prometheus running
```

Vérifiez que le générateur alimente bien la chaîne :

```bash
curl -s http://localhost:16686/api/v3/services | jq -r ".services[]" | sort
```

```text
boutique
paiement
```

> [!NOTE]
>
> Jaeger figure parfois lui-même dans cette liste, pour sa propre télémétrie, au bout de la première minute. Les deux noms attendus sont ceux du générateur.

## 1. Répartir les traces entre deux **gateways**

<sub>6</sub> Le générateur envoie des traces de trois spans répartis sur deux services, tous porteurs du même `trace_id`. L'**agent** les reçoit en OTLP/HTTP et les confie à l'exporter `load_balancing` :

```bash
cat agent/config.yaml
```

```yaml
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 256
    spike_limit_mib: 64

exporters:
  load_balancing:
    routing_key: traceID
    protocol:
      otlp:
        tls:
          insecure: true
        sending_queue:
          enabled: false
    resolver:
      static:
        hostnames:
          - gateway-1:4317
          - gateway-2:4317

service:
  telemetry:
    metrics:
      readers:
        - pull:
            exporter:
              prometheus:
                host: 0.0.0.0
                port: 8888
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter]
      exporters: [load_balancing]
```

`routing_key: traceID` demande à l'exporter de choisir sa cible à partir de l'identifiant de trace. Le résolveur `static` donne les deux endpoints ; la file du sous-exporter `otlp` est désactivée pour que les échecs remontent à l'exporter `load_balancing`, ce qui servira en [partie 3](#3-rendre-la-file-persistante) et en [partie 4](#4-provoquer-la-saturation-et-dimensionner).

> [!NOTE]
>
> Le composant s'appelait `loadbalancing` dans les versions précédentes. Cet ancien nom reste accepté comme alias déprécié, mais la configuration emploie `load_balancing`.

<sub>7</sub> Prometheus scrape les métriques internes des trois **collectors** toutes les cinq secondes. Relevez les spans acceptés par chacun :

```bash
curl -s http://localhost:9090/api/v1/query \
  --data-urlencode 'query=sum by (collector) (otelcol_receiver_accepted_spans)' \
  | jq -r '.data.result[] | "\(.metric.collector) : \(.value[1]) spans acceptés"' | sort
```

```text
agent : 84 spans acceptés
gateway-1 : 45 spans acceptés
gateway-2 : 27 spans acceptés
```

Les deux **gateways** reçoivent des volumes voisins. La somme des deux compteurs reste proche de celle de l'**agent**, sans lui être égale : les scrapes sont décalés de quelques secondes et des spans sont en transit entre l'**agent** et les **gateways** au moment des lectures. Les valeurs augmentent avec le trafic et changent d'une exécution à l'autre.

<sub>8</sub> L'exporter `debug` des **gateways** est en `verbosity: detailed` : ses logs donnent le `Trace ID` de chaque span. Comparez les identifiants vus par les deux **gateways** sur une fenêtre de trente secondes :

```bash
for gw in gateway-1 gateway-2; do
  docker compose logs --no-log-prefix --since 30s "$gw" \
    | grep "Trace ID" | awk '{print $NF}' | sort -u > "/tmp/$gw"
  echo "$gw : $(wc -l < /tmp/$gw) traces"
done
echo "traces sur les deux gateways : $(comm -12 /tmp/gateway-1 /tmp/gateway-2 | wc -l)"
```

```text
gateway-1 : 18 traces
gateway-2 : 12 traces
traces sur les deux gateways : 0
```

Aucune trace n'apparaît des deux côtés. Prenez le premier identifiant de `gateway-1` et comptez ses spans sur chaque **gateway** :

```bash
tid=$(head -1 /tmp/gateway-1)
echo "trace $tid"
for gw in gateway-1 gateway-2; do
  echo -n "$gw : "; docker compose logs --no-log-prefix --since 5m "$gw" | grep -c "$tid" || true
done
```

```text
trace 26ae2da1b9311f962afd4cff13b5581f
gateway-1 : 3
gateway-2 : 0
```

<sub>9</sub> Les trois spans de la trace, bien que répartis sur deux services dans la requête OTLP, arrivent sur la même **gateway**. Les valeurs exactes changent d'une exécution à l'autre, le trafic est aléatoire.

> [!TIP]
>
> Ce regroupement est la condition du `decision_wait` du tail sampling vu au [lab 10A](Lab_10A_Exploitation.md) : une **gateway** ne peut décider du sort d'une trace que si elle en a reçu tous les spans. Sans répartition par trace, les spans se dispersent et chaque décision porte sur une vue partielle.

## 2. Authentifier le receiver de la **gateway**

La chaîne accepte pour l'instant tout client OTLP. Ajoutez l'extension `basicauth` sur le receiver gRPC des deux **gateways**. Elles partagent le même fichier `gateway/config.yaml`, monté en lecture seule, donc une seule écriture suffit :

```bash
cat > gateway/config.yaml <<'EOF'
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
        auth:
          authenticator: basicauth/server

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 256
    spike_limit_mib: 64
  batch: {}

extensions:
  basicauth/server:
    htpasswd:
      inline: |
        lab:$apr1$lab10bsa$lUICa1iA62qoszJvyAACz/

exporters:
  otlp_grpc/jaeger:
    endpoint: jaeger:4317
    tls:
      insecure: true
  debug:
    verbosity: detailed

service:
  extensions: [basicauth/server]
  telemetry:
    metrics:
      readers:
        - pull:
            exporter:
              prometheus:
                host: 0.0.0.0
                port: 8888
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter, batch]
      exporters: [otlp_grpc/jaeger, debug]
EOF
```

<sub>10</sub> L'extension lit une ligne au format htpasswd, ici l'utilisateur `lab` et le mot de passe de test `lab10b-token`. Côté **agent**, l'en-tête `authorization` de l'exporter OTLP porte la même identité, encodée en Basic :

```bash
cat > agent/config.yaml <<'EOF'
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 256
    spike_limit_mib: 64

exporters:
  load_balancing:
    routing_key: traceID
    protocol:
      otlp:
        tls:
          insecure: true
        headers:
          authorization: "Basic bGFiOmxhYjEwYi10b2tlbg=="
        sending_queue:
          enabled: false
    resolver:
      static:
        hostnames:
          - gateway-1:4317
          - gateway-2:4317

service:
  telemetry:
    metrics:
      readers:
        - pull:
            exporter:
              prometheus:
                host: 0.0.0.0
                port: 8888
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter]
      exporters: [load_balancing]
EOF
docker compose restart gateway-1 gateway-2 >/dev/null
sleep 5
./reload.sh
```

```text
lab10b-agent-1 : Up 2 seconds
```

Attendez une dizaine de secondes, puis vérifiez que l'**agent** exporte sans échec :

```bash
sleep 12
curl -s localhost:8888/metrics | grep -E "^otelcol_(exporter_sent_spans|exporter_send_failed_spans)"
```

```text
otelcol_exporter_sent_spans{exporter="load_balancing"} 84
```

<sub>11</sub> Le compteur d'échec n'apparaît pas : avec cette version du **collector**, certains compteurs n'existent qu'après le premier échec.

> [!NOTE]
>
> L'extension `basicauth` sait aussi agir comme client, mais sous gRPC ses identifiants deviennent des credentials par requête, ce qui exige une liaison chiffrée par TLS. L'en-tête `authorization` garde ici le lab sur le seul sujet de l'authentification du receiver, sans ouvrir celui de TLS et mTLS.

Retirez l'en-tête, relancez l'**agent**, puis relevez les compteurs :

```bash
sed -i "/          authorization:/d" agent/config.yaml
./reload.sh
sleep 12
curl -s localhost:8888/metrics | grep -E "^otelcol_(exporter_sent_spans|exporter_send_failed_spans)"
```

```text
otelcol_exporter_send_failed_spans{exporter="load_balancing"} 84
otelcol_exporter_sent_spans{exporter="load_balancing"} 0
```

<sub>12</sub> La cause est dans les logs de l'**agent** :

```bash
docker compose logs --no-log-prefix --since 15s agent | grep -m2 "Exporting failed"
```

```text
2026-12-13T21:17:57.588Z	error	internal/base_exporter.go:143	Exporting failed. Rejecting data. Try enabling sending_queue to survive temporary failures.	{"resource": {"service.instance.id": "74733d80-3435-4a73-a5df-db05e2c6d9a5", "service.name": "otelcol-contrib", "service.version": "0.165.0"}, "otelcol.component.id": "load_balancing", "otelcol.component.kind": "exporter", "otelcol.signal": "traces", "endpoint": "gateway-1:4317", "error": "not retryable error: Permanent error: rpc error: code = Unauthenticated desc = no basic auth provided", "rejected_items": 3}
2026-12-13T21:17:57.589Z	error	internal/base_exporter.go:143	Exporting failed. Rejecting data. Try enabling sending_queue to survive temporary failures.	{"resource": {"service.instance.id": "74733d80-3435-4a73-a5df-db05e2c6d9a5", "service.name": "otelcol-contrib", "service.version": "0.165.0"}, "otelcol.component.id": "load_balancing", "otelcol.component.kind": "exporter", "otelcol.signal": "traces", "endpoint": "gateway-2:4317", "error": "not retryable error: Permanent error: rpc error: code = Unauthenticated desc = no basic auth provided", "rejected_items": 3}
```

Le code `Unauthenticated` est une erreur permanente : l'exporter abandonne ces lots au lieu de les remettre en file. Rétablissez l'en-tête :

```bash
sed -i "/        headers:/a\          authorization: \"Basic bGFiOmxhYjEwYi10b2tlbg==\"" agent/config.yaml
./reload.sh
```

<sub>13</sub> Cette authentification protège un receiver entre **collectors** internes. Elle diffère de l'authentification d'un exporter vers un backend externe, configurée au [lab 10A](Lab_10A_Exploitation.md).

## 3. Rendre la file persistante

Jusqu'ici, les lots en attente de l'exporter `load_balancing` vivent en mémoire. Ajoutez l'extension `file_storage` et une file `sending_queue` qui l'utilise, sur l'**agent** :

```bash
cat > agent/config.yaml <<'EOF'
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 256
    spike_limit_mib: 64

extensions:
  file_storage:
    directory: /var/lib/otelcol/queue
    create_directory: true

exporters:
  load_balancing:
    routing_key: traceID
    sending_queue:
      enabled: true
      queue_size: 1000
      storage: file_storage
    protocol:
      otlp:
        tls:
          insecure: true
        headers:
          authorization: "Basic bGFiOmxhYjEwYi10b2tlbg=="
        sending_queue:
          enabled: false
    resolver:
      static:
        hostnames:
          - gateway-1:4317
          - gateway-2:4317

service:
  extensions: [file_storage]
  telemetry:
    metrics:
      readers:
        - pull:
            exporter:
              prometheus:
                host: 0.0.0.0
                port: 8888
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter]
      exporters: [load_balancing]
EOF
./reload.sh
```

<sub>14</sub> Le répertoire de la file est un volume nommé du compose, monté dans l'**agent**. Celui-ci tourne en root pour pouvoir y créer ses fichiers.

Suspendez les deux **gateways** pour bloquer les exports, puis relevez la file :

```bash
docker compose pause gateway-1 gateway-2
sleep 30
curl -s localhost:8888/metrics | grep -E "^otelcol_exporter_queue_(size|capacity)"
```

```text
otelcol_exporter_queue_capacity{data_type="traces",exporter="load_balancing"} 1000
otelcol_exporter_queue_size{data_type="traces",exporter="load_balancing"} 5
```

> [!NOTE]
>
> La suspension garde les conteneurs dans le réseau du compose, donc leurs noms restent résolubles. Un arrêt complet les retire du DNS et le résolveur `static` perdrait ses endpoints, ce qui changerait la panne observée.

<sub>15</sub> Redémarrez l'**agent** lui-même, sans toucher aux **gateways**, et relisez la file :

```bash
docker compose restart agent >/dev/null
sleep 12
curl -s localhost:8888/metrics | grep -E "^otelcol_exporter_queue_(size|capacity)"
```

```text
otelcol_exporter_queue_capacity{data_type="traces",exporter="load_balancing"} 1000
otelcol_exporter_queue_size{data_type="traces",exporter="load_balancing"} 5
```

Les lots en attente ont survécu au redémarrage du **collector** : la file est sur le disque, pas dans sa mémoire. Remettez les **gateways** en service et attendez la vidange :

```bash
docker compose unpause gateway-1 gateway-2
for i in $(seq 1 12); do
  q=$(curl -s localhost:8888/metrics \
    | awk '/^otelcol_exporter_queue_size/ {print $2; exit}')
  [ "$q" = "0" ] && break
  sleep 5
done
echo "file après reprise : ${q:-métrique absente}"
```

```text
file après reprise : 0
```

<sub>16</sub> Les traces qui attendaient arrivent dans Jaeger avec leurs horodatages d'origine. Au [lab 10A](Lab_10A_Exploitation.md), la file en mémoire se remplissait puis se vidait sans que le **collector** redémarre ; ici, c'est le redémarrage qui distingue les deux comportements.

> [!NOTE]
>
> La file persistante conserve les lots en attente, pas les décisions en cours d'un tail sampling : celles-ci restent en mémoire de la **gateway** et disparaissent avec elle.

## 4. Provoquer la saturation et dimensionner

La partie 3 du [lab 10A](Lab_10A_Exploitation.md) laisse volontairement la saturation de côté : avec la file par défaut, il faut plusieurs minutes d'arrêt pour la voir. Réduisez la capacité, ralentissez les nouvelles tentatives et augmentez le débit du générateur pour la provoquer en moins d'une minute.

<sub>17</sub> Ajoutez `retry_on_failure` à l'exporter `load_balancing`, réduisez sa file à dix lots et montez `RATE` à trente traces par seconde :

```bash
sed -i "/    routing_key: traceID/a\    retry_on_failure:\n      enabled: true\n      initial_interval: 60s\n      max_interval: 60s\n      max_elapsed_time: 0s" agent/config.yaml
sed -i "s/      queue_size: 1000/      queue_size: 10/" agent/config.yaml
sed -i 's/RATE: "2"/RATE: "30"/' compose.yaml
./reload.sh
docker compose up -d --no-deps generator
```

Recréez le générateur avec `--no-deps` pour ne pas toucher aux **gateways**, puis suspendez-les :

```bash
docker compose pause gateway-1 gateway-2
sleep 45
curl -s localhost:8888/metrics \
  | grep -E "^otelcol_(exporter_queue_(size|capacity)|exporter_enqueue_failed_spans|exporter_send_failed_spans|receiver_accepted_spans|receiver_refused_spans)"
```

```text
otelcol_exporter_enqueue_failed_spans{exporter="load_balancing"} 3150
otelcol_exporter_queue_capacity{data_type="traces",exporter="load_balancing"} 10
otelcol_exporter_queue_size{data_type="traces",exporter="load_balancing"} 10
otelcol_receiver_accepted_spans{receiver="otlp",transport="http"} 972
otelcol_receiver_refused_spans{receiver="otlp",transport="http"} 3150
```

<sub>18</sub> La file est pleine (10 sur 10) et les nouvelles tentatives, espacées de soixante secondes, l'empêchent de se vider. Les lots suivants ne peuvent plus y entrer : `otelcol_exporter_enqueue_failed_spans` compte les spans écartés, et l'**agent** renvoie la pression à son receiver, dont `otelcol_receiver_refused_spans` progresse du même ordre. C'est le backpressure, depuis l'aval jusqu'à l'entrée du pipeline.

Corrigez les trois réglages, remettez les **gateways** en service, puis vérifiez la reprise :

```bash
sed -i "/    retry_on_failure:/,+4d" agent/config.yaml
sed -i "s/      queue_size: 10/      queue_size: 1000/" agent/config.yaml
sed -i 's/RATE: "30"/RATE: "2"/' compose.yaml
docker compose unpause gateway-1 gateway-2
./reload.sh
docker compose up -d --no-deps generator
sleep 20
curl -s localhost:8888/metrics \
  | grep -E "^otelcol_(exporter_queue_(size|capacity)|exporter_sent_spans|receiver_accepted_spans|receiver_refused_spans)"
```

```text
otelcol_exporter_queue_capacity{data_type="traces",exporter="load_balancing"} 1000
otelcol_exporter_queue_size{data_type="traces",exporter="load_balancing"} 0
otelcol_exporter_sent_spans{exporter="load_balancing"} 2100
otelcol_receiver_accepted_spans{receiver="otlp",transport="http"} 1200
otelcol_receiver_refused_spans{receiver="otlp",transport="http"} 0
```

<sub>19</sub> La file se vide, les exports reprennent et les refus à l'entrée s'arrêtent. Le nombre de spans envoyés dépasse celui des spans acceptés sur la fenêtre, car la file persistante a aussi rejoué son reliquat de la [partie 3](#3-rendre-la-file-persistante).

> [!NOTE]
>
> Les valeurs de cette partie dépendent du débit réel et de la fenêtre d'observation : l'ordre de grandeur et la présence des deux compteurs d'échec sont ce qu'il faut retenir, pas les nombres exacts.

## 5. Reconstruire la distribution pour la configuration réelle

La partie 8 du [lab 10A](Lab_10A_Exploitation.md) compile une distribution de dix composants, incapable d'exécuter la configuration des parties suivantes. Le manifeste fourni `builder-config.yaml` reprend ce socle et ajoute les composants qu'exige le parc de ce lab : connecteur `span_metrics`, processors `tail_sampling`, `filter` et `transform`, exporter `load_balancing`, extensions `basicauth` et `file_storage`.

```bash
cat builder-config.yaml
```

```yaml
dist:
  name: otelcol-parc
  description: Collecteur du parc du lab 10B
  output_path: /build/parc
  version: 0.165.0
receivers:
  - gomod: go.opentelemetry.io/collector/receiver/otlpreceiver v0.165.0
connectors:
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/connector/spanmetricsconnector v0.165.0
processors:
  - gomod: go.opentelemetry.io/collector/processor/batchprocessor v0.165.0
  - gomod: go.opentelemetry.io/collector/processor/memorylimiterprocessor v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/processor/tailsamplingprocessor v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/processor/filterprocessor v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/processor/transformprocessor v0.165.0
exporters:
  - gomod: go.opentelemetry.io/collector/exporter/otlpexporter v0.165.0
  - gomod: go.opentelemetry.io/collector/exporter/otlphttpexporter v0.165.0
  - gomod: go.opentelemetry.io/collector/exporter/debugexporter v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/exporter/loadbalancingexporter v0.165.0
extensions:
  - gomod: go.opentelemetry.io/collector/extension/zpagesextension v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/extension/basicauthextension v0.165.0
  - gomod: github.com/open-telemetry/opentelemetry-collector-contrib/extension/storage/filestorage v0.165.0
providers:
  - gomod: go.opentelemetry.io/collector/confmap/provider/envprovider v1.71.0
  - gomod: go.opentelemetry.io/collector/confmap/provider/fileprovider v1.71.0
  - gomod: go.opentelemetry.io/collector/confmap/provider/yamlprovider v1.71.0
```

<sub>20</sub> Compilez avec l'image officielle du builder, sans installer Go sur la machine :

```bash
docker run --rm --user 0:0 -v "$PWD":/build \
  otel/opentelemetry-collector-builder:0.165.0 --config=/build/builder-config.yaml
ls -lh parc/otelcol-parc
```

```text
-rwxr-xr-x 1 root root 79M parc/otelcol-parc
```

Comparez avec le binaire de la distribution `contrib`, extrait de son image officielle :

```bash
cid=$(docker create ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib:0.165.0)
docker cp "$cid:/otelcol-contrib" ./otelcol-contrib
docker rm "$cid"
stat -c 'binaire contrib : %s octets' ./otelcol-contrib
stat -c 'binaire du parc : %s octets' parc/otelcol-parc
```

```text
binaire contrib : 410206368 octets
binaire du parc : 82657440 octets
```

<sub>21</sub> Validez enfin la configuration de l'**agent** avec le binaire du parc, exécuté dans un conteneur `alpine:3.21` :

```bash
docker run --rm --user 0:0 -v "$PWD":/work:ro \
  --entrypoint /work/parc/otelcol-parc alpine:3.21 \
  validate --config=/work/agent/config.yaml
echo "code retour : $?"
```

```text
code retour : 0
```

La distribution réduite exécute la configuration réelle du parc, pour une taille intermédiaire entre le binaire minimal de 37 Mo du [lab 10A](Lab_10A_Exploitation.md) et celui de `otelcol-contrib`.

> [!NOTE]
>
> Une distribution réduite doit suivre l'évolution de la configuration du parc : le premier composant absent fait échouer la commande de validation avec un message `unknown type`, comme au [lab 10A](Lab_10A_Exploitation.md).

## Cleanup

<sub>22</sub> Remettez les **gateways** en service si elles sont encore suspendues, puis arrêtez les six services et supprimez les volumes, y compris celui de la file persistante :

```bash
docker compose unpause gateway-1 gateway-2 2>/dev/null || true
docker compose down -v
```

Supprimez le dossier de travail, qui contient les configurations modifiées et les binaires compilés :

```bash
cd ~
rm -rf ~/lab10b
```
