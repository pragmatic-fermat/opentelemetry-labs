# Lab 9 : **gateway** et production, échantillonnage, sécurité et fiabilité

# Objectifs

À la fin du lab, vous saurez :

- comparer l'échantillonnage (sampling) en tête et en queue, puis configurer un tail sampling sur la **gateway** ;
- expliquer les contraintes du tail sampling sur plusieurs répliques de **gateway** et les choix de répartition qui en découlent ;
- sécuriser le lien entre l'**agent** et la **gateway** avec TLS puis mTLS ;
- ajouter une authentification sur le receiver de la **gateway** ;
- configurer les nouvelles tentatives (retry) et une file d'attente (queue) sur l'exporter, et observer la reprise après une panne du backend.

# Contenu

- [Environnement](#environnement)
- [1. Topologie **agent** et **gateway** de départ](#1-topologie-agent-et-gateway-de-départ) : partir d'une chaîne **agent** vers **gateway** vers Jaeger, et la faire vivre avec un générateur de trafic.
- [2. Échantillonnage : head et tail](#2-échantillonnage--head-et-tail) : mesurer ce que perd un échantillonnage en tête, puis garder les traces en erreur et les traces lentes avec un tail sampling.
- [3. TLS et mTLS entre **agent** et **gateway**](#3-tls-et-mtls-entre-agent-et-gateway) : chiffrer puis authentifier mutuellement le lien interne.
- [4. Authentification](#4-authentification) : exiger une identité sur le receiver de la **gateway**.
- [5. Retry et file d'attente](#5-retry-et-file-dattente) : résister à l'indisponibilité du backend, puis mesurer ce que coûte l'absence de file d'attente.
- [6. Limites du tail sampling et répartition sur plusieurs répliques](#6-limites-du-tail-sampling-et-répartition-sur-plusieurs-répliques) : pourquoi une trace doit rester sur une seule **gateway**.
- [Cleanup](#cleanup)
- [Extra](#extra)

# Détail

## Environnement

<sub>1</sub> Ce lab se déroule sur deux machines : `clt-N`, la machine cliente qui héberge un cluster Kubernetes local créé avec KinD (un nœud control-plane et trois workers), et `srv-N`, la machine serveur qui héberge le backend Jaeger.

Vous travaillez depuis le terminal web de `clt-N`, dans `/root`, et le dépôt des labs y est déjà cloné dans `/root/opentelemetry-labs`. Les commandes destinées à `srv-N` passent par SSH depuis `clt-N` : la clé de `root` y donne accès sans mot de passe.

<sub>2</sub> Le [lab 3](Lab_03_Kubernetes.md) est recommandé : il présente les modes **agent** et **gateway** du chart Helm, l'enrichissement `k8s_attributes` et le cluster KinD, qui ne sont pas réexpliqués ici. Le lab recrée lui-même le cluster et le Jaeger dont il a besoin.

### Architecture et répartition des rôles

Le lab part d'une chaîne complète et la fait évoluer tout au long des parties :

- le **générateur** simule une application : des sondes de santé rapides et des commandes, dont certaines échouent et d'autres sont lentes ;
- l'**agent** (DaemonSet) enrichit chaque span avec les métadonnées Kubernetes et relaie vers la **gateway** ;
- la **gateway** (Deployment) applique les traitements globaux : tail sampling, authentification, export vers le backend ;
- Jaeger, sur `srv-N`, stocke et présente les traces.

<sub>3</sub> Le schéma suivant montre cette topologie telle qu'elle sera en place à la fin de la partie 1 :

```mermaid
---
title: Topologie du lab 9 : générateur, agent, gateway et Jaeger
---
flowchart LR
  subgraph Pods["Pods du cluster (clt-N)"]
    GEN["générateur<br/>(Deployment, namespace boutique)"]
  end

  subgraph Agents["Agents (DaemonSet, namespace observability)"]
    AG1["otel-agent<br/>worker 1"]
    AG2["otel-agent<br/>worker 2"]
    AG3["otel-agent<br/>worker 3"]
  end

  subgraph GWCluster["Gateway (Deployment, namespace observability)"]
    GW["otel-gateway"]
  end

  subgraph Backends["Backend (srv-N)"]
    JAEGER["Jaeger<br/>OTLP/HTTP 4318, UI 16686"]
  end

  GEN -->|"OTLP/HTTP, traces"| AG1
  AG1 -->|"OTLP/gRPC"| GW
  AG2 -->|"OTLP/gRPC"| GW
  AG3 -->|"OTLP/gRPC"| GW
  GW -->|"traces"| JAEGER

  classDef app fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class GEN app
  class AG1,AG2,AG3 agent
  class GW gateway
  class JAEGER backend
```

### Distinction des termes employés

- **échantillonnage en tête (head sampling)** : la décision de garder ou de rejeter une trace est prise sur le premier span, avant d'avoir vu la trace complète. Simple et peu coûteux, mais aveugle : il ne peut pas garder les traces en erreur ou les traces lentes parce qu'il ignore encore ce qu'elles deviendront.
- **tail sampling** : la décision est prise quand la trace est complète, après un délai d'attente. Le **collector** peut alors appliquer des politiques précises : garder les traces en erreur, garder les traces lentes, garder une fraction du reste.
- **file d'attente (queue)** : la mémoire tampon de l'exporter, dans laquelle les lots attendent quand le backend ne répond pas.
- **nouvelles tentatives (retry)** : les reprises automatiques de l'exporter après un échec d'envoi vers le backend.
- **réplique** : un pod du Deployment de la **gateway**. Plusieurs répliques partagent le même Service Kubernetes, qui répartit les connexions entre elles.

Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| Chart Helm `opentelemetry-collector` | 0.179.1 |
| Image du **collector** (distribution `otelcol-contrib`) | 0.165.0 |
| Image `telemetrygen` | v0.165.0 |
| Jaeger | 2.23.0 |
| Générateur de trafic | image `python:3.12-slim` |

### Mise en place

<sub>4</sub> Installez le backend sur `srv-N`. Jaeger reçoit les traces de la **gateway** en OTLP/HTTP sur TCP/4318 et sert son interface sur TCP/16686 :

```bash
ssh root@$SRV_HOST 'mkdir -p ~/lab09 && cp /root/opentelemetry-labs/config/lab09/compose.yaml ~/lab09/ && cd ~/lab09 && docker compose up -d'
```

Contrôlez qu'il est démarré :

```bash
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose ps --format "{{.Service}} {{.State}}"'
```

```text
jaeger running
```

<sub>5</sub> Préparez le répertoire de travail sur `clt-N`, puis recréez le cluster :

```bash
mkdir -p ~/lab09
cp -r ~/opentelemetry-labs/config/lab09/. ~/lab09/
cd ~/lab09
bash ~/opentelemetry-labs/config/cluster/cluster-create.sh
```

Ajoutez le dépôt de charts :

```bash
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm repo update
```

<sub>6</sub> Chargez les fonctions d'aide du lab, dans chaque nouveau terminal :

```bash
source ~/lab09/helpers.sh
```

La fonction `jaeger` interroge l'API de Jaeger sur `srv-N` : `jaeger '/api/v3/services'` liste les services connus.

## 1. Topologie **agent** et **gateway** de départ

<sub>7</sub> La **gateway** reçoit les traces des agents et les exporte vers Jaeger. Créez son fichier de valeurs : un Deployment d'une réplique, un exporter OTLP/HTTP vers `srv-N`, et un pipeline `traces` avec les processors `memory_limiter` puis `batch`.

Le délimiteur `EOF` n'est pas entre guillemets, volontairement : le shell remplace `$SRV_HOST` par le nom de votre machine serveur pendant la création du fichier.

```bash
cat > gateway-values.yaml <<EOF
mode: deployment
fullnameOverride: otel-gateway
replicaCount: 1
image:
  repository: ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib
  tag: "0.165.0"
command:
  name: otelcol-contrib
resources:
  limits:
    cpu: 250m
    memory: 256Mi
config:
  exporters:
    otlp_http/jaeger:
      endpoint: http://$SRV_HOST:4318
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [memory_limiter, batch]
        exporters: [otlp_http/jaeger]
EOF
```

<sub>8</sub> Installez la **gateway** :

```bash
helm upgrade --install otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f gateway-values.yaml --wait
```

L'**agent** tourne sur chaque worker, enrichit les spans avec les métadonnées Kubernetes et relaie vers la **gateway**. Créez son fichier de valeurs :

```bash
cat > agent-values.yaml <<EOF
mode: daemonset
fullnameOverride: otel-agent
image:
  repository: ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib
  tag: "0.165.0"
command:
  name: otelcol-contrib
resources:
  limits:
    cpu: 250m
    memory: 256Mi
service:
  enabled: true
presets:
  kubernetesAttributes:
    enabled: true
config:
  exporters:
    otlp_grpc/gateway:
      endpoint: otel-gateway.observability.svc.cluster.local:4317
      tls:
        insecure: true
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [memory_limiter, k8s_attributes, batch]
        exporters: [otlp_grpc/gateway]
EOF
```

<sub>9</sub> Installez l'**agent** :

```bash
helm upgrade --install otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f agent-values.yaml --wait
```

Le schéma suivant montre la chaîne de traitement en place : chaque composant est décrit par ce qu'il reçoit, ce qu'il transforme et ce qu'il envoie.

```mermaid
---
title: Chaîne de traitement de la partie 1
---
flowchart LR
  GEN["générateur<br/>boutique, paiement"] -->|"OTLP/HTTP 4318"| AG["otel-agent<br/>(DaemonSet)"]
  AG -->|"k8s_attributes<br/>memory_limiter, batch"| GW["otel-gateway<br/>(Deployment)"]
  GW -->|"OTLP/HTTP 4318"| JAEGER["Jaeger (srv-N)"]

  classDef app fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class GEN app
  class AG agent
  class GW gateway
  class JAEGER backend
```

<sub>10</sub> Testez la chaîne avec `telemetrygen`, depuis un pod temporaire qui passe par l'**agent** :

```bash
kubectl -n observability run tg-agent --restart=Never --rm -i \
  --image=ghcr.io/open-telemetry/opentelemetry-collector-contrib/telemetrygen:v0.165.0 -- \
  traces --otlp-endpoint otel-agent.observability.svc.cluster.local:4317 \
  --otlp-insecure --rate 10 --traces 5 --service k8s-agent
```

Le service `k8s-agent` apparaît dans Jaeger :

```bash
jaeger '/api/v3/services'
```

```text
{"data":["k8s-agent"],"total":0,"limit":0,"offset":0,"errors":null}
```

<sub>11</sub> Le générateur du lab simule une application : des sondes de santé (40 % des traces, rapides) et des commandes, dont 6 % échouent avec une erreur de paiement et 6 % sont lentes (plus d'une seconde). Il envoie environ cinq traces par seconde, en OTLP/HTTP, vers l'**agent**.

Déployez-le dans le cluster : d'abord un espace de noms `boutique` et un ConfigMap qui porte le script :

```bash
kubectl create namespace boutique
kubectl -n boutique create configmap gen-traces --from-file=generator.py
```

<sub>12</sub> Puis le Deployment qui l'exécute :

```bash
cat > gen-deployment.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: gen-traces
  namespace: boutique
spec:
  replicas: 1
  selector:
    matchLabels:
      app: gen-traces
  template:
    metadata:
      labels:
        app: gen-traces
    spec:
      containers:
        - name: gen
          image: python:3.12-slim
          command: ["python3", "/gen/generator.py"]
          env:
            - name: OTLP_ENDPOINT
              value: http://otel-agent.observability.svc.cluster.local:4318
            - name: RATE
              value: "5"
          resources:
            limits:
              cpu: 100m
              memory: 64Mi
          volumeMounts:
            - name: gen
              mountPath: /gen
              readOnly: true
      volumes:
        - name: gen
          configMap:
            name: gen-traces
EOF
kubectl -n boutique apply -f gen-deployment.yaml
kubectl -n boutique wait --for=condition=Available deployment/gen-traces --timeout=120s
```

Attendez deux minutes, puis vérifiez que les deux services sont connus de Jaeger :

```bash
jaeger '/api/v3/services'
```

```text
{"data":["boutique","k8s-agent","paiement"],"total":0,"limit":0,"offset":0,"errors":null}
```

<sub>13</sub> Le schéma suivant montre la répartition du trafic simulé : cinq traces par seconde, dont la répartition alimente les politiques de la partie 2.

```mermaid
---
title: Trafic du générateur : cinq traces par seconde
---
flowchart LR
  GEN["générateur<br/>5 traces/s"] -->|"40 %, 2/s"| SANTE["sondes de santé<br/>GET /sante, 200"]
  GEN -->|"6 %, 0,3/s"| ERREUR["commandes en erreur<br/>POST /commande, 502"]
  GEN -->|"6 %, 0,3/s"| LENTE["commandes lentes<br/>POST /commande, 200"]
  GEN -->|"48 %, 2,4/s"| OK["commandes rapides<br/>POST /commande, 200"]

  classDef flux fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
  classDef lent fill:#fef9c3,stroke:#a16207,color:#713f12

  class GEN,SANTE,OK flux
  class ERREUR ko
  class LENTE lent
```

## 2. Échantillonnage : head et tail

Sans échantillonnage, toutes les traces arrivent dans Jaeger. Mesurez le volume : attendez deux minutes après le démarrage du générateur, puis comptez les traces de `boutique` de la dernière minute. La requête interroge Jaeger avec une fenêtre d'une minute :

```bash
jaeger '/api/traces?service=boutique&lookback=1m&limit=1000' | jq '.data | length'
```

```text
300
```

<sub>14</sub> Environ 300 traces par minute, soit les cinq traces par seconde du générateur, sans perte.

L'échantillonnage en tête décide au premier span, avant d'avoir vu la trace complète. Ajoutez-le sur l'**agent** : un `probabilistic_sampler` qui garde 10 % des traces, décidé par le hachage de l'identifiant de trace :

```bash
cat > agent-head.yaml <<'EOF'
config:
  processors:
    probabilistic_sampler:
      sampling_percentage: 10
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [memory_limiter, probabilistic_sampler, k8s_attributes, batch]
        exporters: [otlp_grpc/gateway]
EOF
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f agent-values.yaml -f agent-head.yaml --wait
```

<sub>15</sub> Attendez deux minutes, puis comptez de nouveau :

```bash
jaeger '/api/traces?service=boutique&lookback=1m&limit=1000' | jq '.data | length'
```

```text
31
```

Environ 10 % des traces. Le problème de l'échantillonnage en tête est visible sur les erreurs : comptez les traces en erreur de la dernière minute. Le générateur en produit environ 18 par minute (6 % de 300), un échantillonnage à 10 % en garde environ 2 :

```bash
jaeger '/api/traces?service=boutique&lookback=1h&limit=1000' \
  | jq '[.data[] | select(any(.spans[]; any(.tags[]?; .key == "otel.status_code" and .value == "ERROR"))) | select((.spans[0].startTime / 1000000) > (now - 60))] | length'
```

```text
2
```

<sub>16</sub> Le schéma suivant montre ce qui se passe : la décision tombe avant que la trace soit complète, et une trace en erreur a neuf chances sur dix de disparaître avant d'avoir été lue.

```mermaid
---
title: Échantillonnage en tête : la décision avant la trace complète
---
flowchart LR
  S1["span 1 : POST /commande<br/>(début de la trace)"] --> DEC{"probabilistic_sampler<br/>10 %"}
  DEC -->|"10 %, trace 1"| KEEP["trace gardée<br/>et exportée"]
  DEC -->|"90 %, trace 2"| DROP["trace rejetée<br/>sans lecture"]
  S2["span 2 : SELECT commandes"] -.->|"arrive après la décision"| DEC
  S3["span 3 : POST /paiement, erreur"] -.->|"arrive après la décision"| DEC

  classDef span fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d

  class S1,S2,S3 span
  class KEEP ok
  class DROP ko
```

Revenez à une configuration sans échantillonnage sur l'**agent** avant de passer au tail sampling :

```bash
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f agent-values.yaml --wait
```

<sub>17</sub> Le tail sampling se place sur la **gateway**, la seule qui voit les traces complètes. Créez un fichier de valeurs qui ajoute le processor `tail_sampling` avec trois politiques : garder les traces en erreur, garder les traces dont la durée dépasse une seconde, et garder 10 % du reste. Le processor attend `decision_wait` que la trace soit complète avant de décider :

```bash
cat > gateway-tail.yaml <<'EOF'
config:
  processors:
    tail_sampling:
      decision_wait: 10s
      num_traces: 50000
      policies:
        - name: erreurs
          type: status_code
          status_code:
            status_codes: [ERROR]
        - name: lentes
          type: latency
          latency:
            threshold_ms: 1000
        - name: echantillon
          type: probabilistic
          probabilistic:
            sampling_percentage: 10
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [memory_limiter, tail_sampling, batch]
        exporters: [otlp_http/jaeger]
EOF
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f gateway-values.yaml -f gateway-tail.yaml --wait
```

Attendez cinq minutes, puis comptez les traces de la dernière minute, toutes et en erreur :

```bash
jaeger '/api/traces?service=boutique&lookback=1m&limit=1000' | jq '.data | length'
```

```text
62
```

```bash
jaeger '/api/traces?service=boutique&lookback=1h&limit=1000' \
  | jq '[.data[] | select(any(.spans[]; any(.tags[]?; .key == "otel.status_code" and .value == "ERROR"))) | select((.spans[0].startTime / 1000000) > (now - 60))] | length'
```

```text
18
```

<sub>18</sub> Le résultat est ce qu'on attend : environ 60 traces par minute au lieu de 300, dont les 18 en erreur, toutes gardées, plus les traces lentes et environ 10 % du reste. La trace en erreur n'est plus une victime statistique : elle est gardée parce qu'elle est en erreur.

Le schéma suivant montre la décision en queue, pour trois traces différentes :

```mermaid
---
title: Tail sampling : trois traces, trois décisions
---
flowchart LR
  subgraph Trace1["Trace 1 : 4 spans, 80 ms, 200"]
    T1["tous les spans"] -->|"status_code ? non<br/>latency ? non<br/>probabilistic ? oui (10 %)"| D1["décision : 10 % de chance"]
  end
  subgraph Trace2["Trace 2 : 4 spans, 90 ms, 502"]
    T2["tous les spans"] -->|"status_code : ERROR"| D2["décision : gardée"]
  end
  subgraph Trace3["Trace 3 : 4 spans, 1 400 ms, 200"]
    T3["tous les spans"] -->|"latency : 1 400 ms > 1 000 ms"| D3["décision : gardée"]
  end
  D1 --> OUT["exporter"]
  D2 --> OUT
  D3 --> OUT

  classDef trace fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
  classDef lent fill:#fef9c3,stroke:#a16207,color:#713f12

  class T1 trace
  class D1 ok
  class T2,D2 ko
  class T3,D3 lent
```

## 3. TLS et mTLS entre **agent** et **gateway**

<sub>19</sub> Le lien entre l'**agent** et la **gateway** traverse le réseau du cluster en clair depuis le début du lab. La partie 3 le chiffre avec TLS, puis l'authentifie mutuellement avec mTLS : la **gateway** présente un certificat serveur que l'**agent** vérifie, et l'**agent** présente un certificat client que la **gateway** vérifie.

Générez les certificats de test : une autorité de certification, un certificat serveur dont le nom couvre le Service Kubernetes de la **gateway**, et un certificat client pour l'**agent** :

```bash
./gen-certs.sh
```

<sub>20</sub> Distribuez les certificats par des secrets Kubernetes. La **gateway** reçoit son certificat serveur (secret de type `tls`) et la clé publique de l'autorité qui vérifiera les clients. L'**agent** reçoit la clé publique de l'autorité, son certificat client et sa clé privée :

```bash
kubectl -n observability create secret tls otel-gateway-tls \
  --cert=certs/server.crt --key=certs/server.key
kubectl -n observability create secret generic otel-gateway-ca \
  --from-file=ca.crt=certs/ca.crt
kubectl -n observability create secret generic otel-agent-tls \
  --from-file=ca.crt=certs/ca.crt \
  --from-file=client.crt=certs/client.crt \
  --from-file=client.key=certs/client.key
```

Mettez à jour la **gateway** : le receiver `otlp` en gRPC présente le certificat serveur et exige un certificat client signé par l'autorité du lab. Les secrets sont montés dans le pod par `extraVolumes` et `extraVolumeMounts` :

```bash
cat > gateway-tls.yaml <<EOF
extraVolumes:
  - name: tls
    secret:
      secretName: otel-gateway-tls
  - name: ca
    secret:
      secretName: otel-gateway-ca
extraVolumeMounts:
  - name: tls
    mountPath: /certs/tls
    readOnly: true
  - name: ca
    mountPath: /certs/ca
    readOnly: true
config:
  receivers:
    otlp:
      protocols:
        grpc:
          tls:
            cert_file: /certs/tls/tls.crt
            key_file: /certs/tls/tls.key
            client_ca: /certs/ca/ca.crt
EOF
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-tls.yaml --wait
```

<sub>21</sub> Mettez à jour l'**agent** : l'exporter présente son certificat client, vérifie le certificat serveur de la **gateway** contre l'autorité du lab, et envoie le nom de serveur attendu :

```bash
cat > agent-tls.yaml <<EOF
extraVolumes:
  - name: tls
    secret:
      secretName: otel-agent-tls
extraVolumeMounts:
  - name: tls
    mountPath: /certs
    readOnly: true
config:
  exporters:
    otlp_grpc/gateway:
      endpoint: otel-gateway.observability.svc.cluster.local:4317
      tls:
        ca_file: /certs/ca.crt
        cert_file: /certs/client.crt
        key_file: /certs/client.key
        server_name_override: otel-gateway.observability.svc.cluster.local
EOF
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f agent-values.yaml -f agent-tls.yaml --wait
```

La chaîne continue de fonctionner : les traces arrivent toujours dans Jaeger. Vérifiez pendant une minute que le volume ne s'effondre pas :

```bash
jaeger '/api/traces?service=boutique&lookback=1m&limit=1000' | jq '.data | length'
```

<sub>22</sub> Le schéma suivant montre la poignée de main entre l'**agent** et la **gateway**, et ce que chaque secret contient :

```mermaid
---
title: Poignée de main TLS puis mTLS entre agent et gateway
---
flowchart LR
  subgraph AG["otel-agent"]
    EXP["exporter otlp_grpc/gateway"]
    SEC1["secret otel-agent-tls<br/>ca.crt, client.crt, client.key"]
  end
  subgraph GW["otel-gateway"]
    REC["receiver otlp (gRPC)"]
    SEC2["secret otel-gateway-tls<br/>server.crt, server.key"]
    SEC3["secret otel-gateway-ca<br/>ca.crt"]
  end
  CA["autorité du lab<br/>certs/ca.crt"]

  SEC1 -->|"ca.crt : vérifier le serveur"| EXP
  SEC1 -->|"client.crt, client.key : prouver l'identité"| EXP
  EXP -->|"1. bonjour TLS, certificat client"| REC
  SEC2 -->|"server.crt, server.key : prouver l'identité"| REC
  REC -->|"2. certificat serveur + demande de certificat client"| EXP
  SEC3 -->|"3. vérifier le client"| REC
  REC -->|"4. session chiffrée"| EXP
  CA -.->|"a signé"| SEC1
  CA -.->|"a signé"| SEC2

  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef ca fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class EXP,SEC1 agent
  class REC,SEC2,SEC3 gateway
  class CA ca
```

Mesurez ce que le certificat serveur apporte : repassez l'**agent** en TLS sans vérification (`insecure: true`, donc sans `ca_file`), c'est-à-dire sans authentifier le serveur. La session se chiffre quand même, mais l'**agent** ne sait plus à qui il parle : un lien chiffré sans vérification reste vulnérable à un intermédiaire qui présenterait son propre certificat :

```bash
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f agent-values.yaml \
  --set-string 'config.exporters.otlp_grpc\/gateway.tls.insecure=true' --wait
```

<sub>23</sub> Repassez ensuite sur la configuration mTLS complète, celle de la partie 3, qui reste la configuration de référence pour la suite du lab :

```bash
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f agent-values.yaml -f agent-tls.yaml --wait
```

## 4. Authentification

Le mTLS authentifie les machines. L'authentification applicative, elle, porte sur l'identité que le client déclare dans ses en-têtes : deux agents de deux équipes peuvent partager le même certificat, mais déclarer des identités différentes. La partie 4 ajoute sur le receiver de la **gateway** une exigence d'en-tête `Authorization` avec un jeton partagé.

<sub>24</sub> Mettez à jour la **gateway** : l'extension `headers_auth` exige l'en-tête `Authorization: Bearer lab09` sur le receiver gRPC, et les extensions par défaut du chart restent déclarées :

```bash
cat > gateway-auth.yaml <<EOF
extraVolumes:
  - name: tls
    secret:
      secretName: otel-gateway-tls
  - name: ca
    secret:
      secretName: otel-gateway-ca
extraVolumeMounts:
  - name: tls
    mountPath: /certs/tls
    readOnly: true
  - name: ca
    mountPath: /certs/ca
    readOnly: true
config:
  extensions:
    health_check: {}
    pprof: {}
    zpages: {}
    headers_auth:
      hint: Authorization
      headers:
        - header: Authorization
          value: "Bearer lab09"
  receivers:
    otlp:
      protocols:
        grpc:
          tls:
            cert_file: /certs/tls/tls.crt
            key_file: /certs/tls/tls.key
            client_ca: /certs/ca/ca.crt
          auth:
            authenticator: headers_auth
EOF
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml --wait
```

L'**agent** n'envoie pas encore l'en-tête : observez le rejet. Regardez les logs de l'**agent** :

```bash
kubectl -n observability logs -l app.kubernetes.io/instance=otel-agent --tail=20
```

```text
2026-11-29T10:42:17.123Z  error  exporterhelper/queue_batch_sender.go:43  Failed to export batch  {"resource": {"service.instance.id": "..."}, "otelcol.component.id": "otlp_grpc/gateway", "error": "failed to export spans: server responded with an unauthenticated status: rpc error: code = Unauthenticated desc = failed to authenticate"}
```

<sub>25</sub> Le schéma suivant montre le rejet : la session TLS est établie, mais l'identité déclarée manque.

```mermaid
---
title: Authentification par en-tête : session TLS ouverte, requête rejetée
---
flowchart LR
  AG["otel-agent<br/>sans jeton"] -->|"session mTLS établie"| REC["receiver otlp"]
  AG -->|"requête sans en-tête Authorization"| REC
  REC --> AUTH["headers_auth"]
  AUTH -->|"en-tête absent"| KO["rejet : Unauthenticated"]
  AG2["otel-agent<br/>avec jeton"] -->|"requête Authorization: Bearer lab09"| REC
  REC -->|"valeur correcte"| OK["requête acceptée"]

  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d

  class AG,AG2 agent
  class REC,AUTH gateway
  class OK ok
  class KO ko
```

Ajoutez l'en-tête sur l'exporter de l'**agent** et observez la reprise :

```bash
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability -f agent-values.yaml -f agent-tls.yaml \
  --set-string 'config.exporters.otlp_grpc\/gateway.headers.Authorization=Bearer lab09' --wait
```

<sub>26</sub> Vérifiez que les traces repartent :

```bash
jaeger '/api/traces?service=boutique&lookback=1m&limit=1000' | jq '.data | length'
```

## 5. Retry et file d'attente

La partie 5 fait tomber le backend Jaeger et observe la **gateway**. L'exporter OTLP/HTTP dispose d'une file d'attente et de nouvelles tentatives (retry) : quand le backend ne répond pas, les lots s'accumulent dans la file au lieu d'être perdus, et repartent quand il revient.

<sub>27</sub> Rendez ces deux mécanismes explicites dans un fichier de valeurs : une file de 300 lots, quatre consommateurs, et des nouvelles tentatives sans limite de durée :

```bash
cat > gateway-queue.yaml <<EOF
config:
  exporters:
    otlp_http/jaeger:
      sending_queue:
        enabled: true
        num_consumers: 4
        queue_size: 300
      retry_on_failure:
        enabled: true
        initial_interval: 1s
        max_interval: 5s
        max_elapsed_time: 0
EOF
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml --wait
```

Arrêtez Jaeger sur `srv-N`, puis observez le remplissage de la file d'attente. Les métriques internes de la **gateway** sont sur TCP/8888 ; exposez-les localement avec `kubectl port-forward`, dans un terminal dédié :

```bash
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose stop jaeger'
kubectl -n observability port-forward deploy/otel-gateway 8888:8888
```

<sub>28</sub> Dans un second terminal, relisez la taille de la file toutes les trente secondes :

```bash
curl -s localhost:8888/metrics | grep -E "^otelcol_exporter_queue_(size|capacity)"
```

```text
otelcol_exporter_queue_capacity 300
otelcol_exporter_queue_size 267
```

La file se remplit. Redémarrez Jaeger sur `srv-N`, puis attendez que la file se vide :

```bash
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose start jaeger'
```

```bash
curl -s localhost:8888/metrics | grep -E "^otelcol_exporter_queue_(size|capacity)"
```

```text
otelcol_exporter_queue_capacity 300
otelcol_exporter_queue_size 0
```

<sub>29</sub> Les traces qui ont attendu dans la file sont dans Jaeger, avec leurs horodatages d'origine : cherchez dans Jaeger des traces dont le premier span est antérieur à l'arrêt de Jaeger. Le schéma suivant résume le cycle complet :

```mermaid
---
title: File d'attente et nouvelles tentatives pendant une panne du backend
---
flowchart LR
  subgraph GW["otel-gateway"]
    BAT["batch"] --> Q["file d'attente<br/>capacity 300"]
    Q -->|"consommateurs"| EXP["exporter otlp_http/jaeger"]
  end
  Q -->|"backend en vie"| JAEGER["Jaeger (srv-N)"]
  Q -.->|"backend en panne"| KO["échec d'envoi"]
  KO -.->|"retry, intervalle croissant"| Q
  Q -.->|"file pleine : lot détruit"| LOST["données perdues"]

  classDef gw fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d

  class BAT,Q,EXP gw
  class JAEGER backend
  class KO,LOST ko
```

Mesurez maintenant ce que coûte l'absence de file d'attente. Désactivez la file et les nouvelles tentatives sur l'exporter, arrêtez Jaeger pendant une minute, puis redémarrez-le :

```bash
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml \
  --set-string 'config.exporters.otlp_http\/jaeger.sending_queue.enabled=false' \
  --set-string 'config.exporters.otlp_http\/jaeger.retry_on_failure.enabled=false' --wait
```

```bash
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose stop jaeger'
sleep 60
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose start jaeger'
```

<sub>30</sub> Les traces produites pendant la minute d'arrêt n'ont pas été stockées. La métrique interne des échecs d'envoi le confirme :

```bash
curl -s localhost:8888/metrics | grep -E "^otelcol_exporter_send_failed_spans"
```

```text
otelcol_exporter_send_failed_spans 1537
```

Rétablissez la file d'attente et les nouvelles tentatives : c'est la configuration de référence pour la fin du lab.

```bash
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml --wait
```

## 6. Limites du tail sampling et répartition sur plusieurs répliques

<sub>31</sub> Passez la **gateway** à deux répliques :

```bash
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml \
  --set replicaCount=2 --wait
```

Le Service Kubernetes de la **gateway** répartit les connexions entre les répliques, connexion par connexion. Une trace dont les spans arrivent en plusieurs lots peut donc être découpée : la réplique A voit les spans de `boutique`, la réplique B voit le span de `paiement`. Chaque réplique décide sur ce qu'elle voit, et une décision peut être fausse.

<sub>32</sub> Pour le voir, réduisez la politique probabiliste à 0 % : seules les traces en erreur et les traces lentes doivent être gardées. Toute trace stockée sans être en erreur ni lente est donc le fragment d'une trace coupée en deux :

```bash
sed -i 's/sampling_percentage: 10/sampling_percentage: 0/' gateway-tail.yaml
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml \
  --set replicaCount=2 --wait
```

Attendez cinq minutes, puis cherchez dans Jaeger des traces de `paiement` qui ne contiennent aucun span de `boutique` :

```bash
jaeger '/api/traces?service=paiement&lookback=1h&limit=1000' \
  | jq '[.data[] | select(all(.spans[]; .process.serviceName == "paiement"))] | length'
```

```text
4
```

<sub>33</sub> Ces traces-là sont des fragments : le span de `paiement` a déclenché la politique d'erreur sur la réplique B, pendant que la réplique A, qui ne voyait que des spans rapides et réussis, a rejeté sa moitié. Ouvrez une de ces traces dans l'interface de Jaeger sur `http://srv-N:16686` : elle montre un span de paiement sans parent, coupé de sa trace.

Le schéma suivant montre le découpage : la même trace répartie sur deux répliques, deux décisions contradictoires, et le fragment qui finit dans Jaeger.

```mermaid
---
title: Une trace coupée par la répartition sur deux répliques
---
flowchart LR
  AG["otel-agent"] -->|"connexions réparties<br/>par le Service"| GW1["otel-gateway<br/>réplique 1"]
  AG --> GW2["otel-gateway<br/>réplique 2"]
  subgraph Trace["trace 42d1... : 4 spans"]
    GW1 -->|"spans 1, 2, 3<br/>boutique, rapides, 200"| D1["décision : rejetée<br/>(probabilistic 0 %)"]
    GW2 -->|"span 4<br/>paiement, erreur"| D2["décision : gardée<br/>(policy erreurs)"]
  end
  D1 -->|"rien"| VOID[" "]
  D2 --> JAEGER["Jaeger : fragment<br/>span sans parent"]

  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef ko fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d

  class AG agent
  class GW1,GW2 gateway
  class D1 ok
  class D2,VOID,JAEGER ko
```

<sub>34</sub> Revenez à une réplique et à la politique probabiliste à 10 % :

```bash
sed -i 's/sampling_percentage: 0/sampling_percentage: 10/' gateway-tail.yaml
helm upgrade otel-gateway open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f gateway-values.yaml -f gateway-tail.yaml -f gateway-auth.yaml -f gateway-queue.yaml \
  --set replicaCount=1 --wait
```

Deux remèdes existent quand le tail sampling est indispensable : faire choisir à l'**agent** un récepteur par trace avec l'exporter `loadbalancing` (l'Extra de ce lab), ou rester sur un échantillonnage en tête sur l'**agent**.

## Cleanup

<sub>35</sub> Supprimez la chaîne et le cluster :

```bash
helm uninstall otel-agent otel-gateway -n observability
kubectl delete namespace boutique
kind delete cluster --name cluster
```

Arrêtez le backend sur `srv-N` :

```bash
ssh root@$SRV_HOST 'cd ~/lab09 && docker compose down -v && rm compose.yaml'
```

## Extra

<sub>36</sub> L'Extra met en place l'exporter `loadbalancing` sur l'**agent** : il choisit la réplique de la **gateway** en fonction de l'identifiant de trace, de sorte que tous les spans d'une trace atterrissent sur la même réplique, quel que soit le nombre de lots. Recréez d'abord la chaîne de la partie 6, avec deux répliques et le tail sampling à 10 %.

Le resolver `k8s` de l'exporter `loadbalancing` a besoin d'un Service sans IP (headless) qui expose les pods de la **gateway** directement. Créez-le :

```bash
cat > gw-headless.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: otel-gateway-headless
  namespace: observability
spec:
  clusterIP: None
  selector:
    app.kubernetes.io/instance: otel-gateway
  ports:
    - name: grpc
      port: 4317
      targetPort: 4317
EOF
kubectl -n observability apply -f gw-headless.yaml
```

<sub>37</sub> Passez l'**agent** à l'exporter `loadbalancing`. Il interroge le Service headless pour découvrir les pods de la **gateway**, et route chaque trace par le hachage de son identifiant :

```bash
cat > agent-lb.yaml <<EOF
extraVolumes:
  - name: tls
    secret:
      secretName: otel-agent-tls
extraVolumeMounts:
  - name: tls
    mountPath: /certs
    readOnly: true
config:
  exporters:
    loadbalancing:
      resolver:
        k8s:
          service: otel-gateway-headless
      protocol:
        otlp_grpc:
          tls:
            ca_file: /certs/ca.crt
            cert_file: /certs/client.crt
            key_file: /certs/client.key
            server_name_override: otel-gateway.observability.svc.cluster.local
            headers:
              authorization: "Bearer lab09"
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [memory_limiter, k8s_attributes, batch]
        exporters: [loadbalancing]
EOF
helm upgrade otel-agent open-telemetry/opentelemetry-collector \
  --version 0.179.1 -n observability \
  -f agent-values.yaml -f agent-lb.yaml --wait
```

Le schéma suivant montre la répartition par trace : l'**agent** hache l'identifiant de trace et choisit toujours la même réplique pour une même trace.

```mermaid
---
title: Exporter loadbalancing : une trace, une réplique
---
flowchart LR
  AG["otel-agent<br/>exporter loadbalancing"] -->|"hachage trace_id"| LB{"route"}
  LB -->|"traces 42d1..., 1a2b..."| GW1["otel-gateway<br/>réplique 1"]
  LB -->|"traces 9f0a..., 77e3..."| GW2["otel-gateway<br/>réplique 2"]
  GW1 -->|"trace complète"| JAEGER["Jaeger"]
  GW2 -->|"trace complète"| JAEGER

  classDef agent fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef gateway fill:#fed7aa,stroke:#c2410c,color:#7c2d12
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class AG agent
  class GW1,GW2 gateway
  class JAEGER backend
```

<sub>38</sub> Attendez cinq minutes, puis cherchez de nouveau les fragments dans Jaeger : il n'y en a plus. Chaque trace est stockée complète, ou rejetée complète :

```bash
jaeger '/api/traces?service=paiement&lookback=1h&limit=1000' \
  | jq '[.data[] | select(all(.spans[]; .process.serviceName == "paiement"))] | length'
```

```text
0
```

Terminez par le Cleanup de ce lab.
