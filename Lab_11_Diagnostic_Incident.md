# Lab 11 : Diagnostic d'incident sur l'OpenTelemetry Demo avec Helm et Grafana Cloud

# Objectifs

À la fin du lab, vous saurez :

- configurer la connexion **OpenTelemetry Collector** dans Grafana Cloud et déployer l'OpenTelemetry Demo (Astronomy Shop) sur Kubernetes avec son chart Helm officiel ;
- exposer la boutique par la Gateway API et relayer les traces du navigateur vers le **collector** interne via `frontendproxy` ;
- corréler les logs (Loki) et les traces (Tempo) côte à côte à partir du `trace_id` dans Grafana Cloud ;
- activer des pannes par feature flags (`flagd`), mener un diagnostic du symptôme à la cause racine avec TraceQL et rédiger un compte rendu court (symptôme, preuves, cause, correctif).

# Contenu

- [Environnement](#environnement)
- [1. Configurer la connexion OpenTelemetry dans Grafana Cloud](#1-configurer-la-connexion-opentelemetry-dans-grafana-cloud)
- [2. Déployer l'OpenTelemetry Demo avec Helm et la Gateway API](#2-déployer-lopentelemetry-demo-avec-helm-et-la-gateway-api)
- [3. Corréler les logs et les traces dans Grafana Cloud](#3-corréler-les-logs-et-les-traces-dans-grafana-cloud)
- [4. Premier incident : panne sur le catalogue produits](#4-premier-incident--panne-sur-le-catalogue-produits)
- [5. Deuxième incident : cas libre](#5-deuxième-incident--cas-libre)
- [6. Un incident tiré au sort](#6-un-incident-tiré-au-sort)
- [7. Un second incident](#7-un-second-incident)
- [8. Synthèse : la méthode](#8-synthèse--la-méthode)
- [Cleanup](#cleanup)

# Détail

## Environnement

<sub>1</sub> Ce lab se déroule sur la machine cliente `clt-N`, qui héberge un cluster Kubernetes local créé avec KinD. Vous travaillez depuis le terminal web de `clt-N`, dans `/root`, où le dépôt des labs est cloné dans `/root/opentelemetry-labs`.

L'OpenTelemetry Demo (Astronomy Shop) est une boutique e-commerce en microservices polyglottes (Go, Python, .NET, Java, Node.js, etc.), déjà instrumentée de bout en bout.

![Architecture des microservices de l'OpenTelemetry Demo](img/lab11-demo-archi.png)

<sub>2</sub> Déployer la Demo complète avec ses backends locaux (OpenSearch, Jaeger, Prometheus, Grafana et le générateur de charge) dépasse la mémoire d'une machine de lab. Vous la déployez donc sur Kubernetes avec son chart Helm officiel en désactivant les backends locaux et le générateur de charge, et vous déléguez le stockage et l'exploration des trois signaux à **Grafana Cloud** (Tempo pour les traces, Loki pour les logs, Mimir/Prometheus pour les métriques). D'autres backends managés (Datadog, Dynatrace) se raccordent selon le même principe.

Le schéma suivant montre le chemin de la télémétrie configuré dans ce lab :

```mermaid
---
title: "OpenTelemetry Demo sur Kubernetes vers Grafana Cloud"
---
flowchart LR
  subgraph K8S["Cluster KinD sur clt-N (chart opentelemetry-demo)"]
    FP["frontendproxy<br/>HTTPRoute boutique (:8080)"]
    SVCS["Microservices de la Demo<br/>frontend, cart, checkout, catalog"]
    COLL["opentelemetry-collector"]
    FP -->|"requêtes HTTP"| SVCS
    SVCS -.->|"traces, métriques, logs (OTLP)"| COLL
    FP -.->|"/otlp-http/v1/traces (traces navigateur)"| COLL
    subgraph PIPE["Pipelines du collector"]
      REC["receivers<br/>otlp, hostmetrics"] --> PROC["processors<br/>memory_limiter, k8sattributes, batch 5s"] --> EXP["exporters<br/>otlphttp/grafana_cloud, debug"]
    end
    COLL --> REC
  end

  subgraph CLOUD["Grafana Cloud"]
    GW["OTLP gateway<br/>authentification Basic"]
    TEMPO["Tempo<br/>traces"]
    LOKI["Loki<br/>logs"]
    MIMIR["Mimir / Prometheus<br/>métriques"]
    GW --> TEMPO
    GW --> LOKI
    GW --> MIMIR
  end

  EXP -->|"OTLP/HTTP"| GW

  classDef app fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef collector fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95

  class FP,SVCS app
  class COLL,REC,PROC,EXP collector
  class GW,TEMPO,LOKI,MIMIR backend
```

<sub>3</sub> Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| Gateway API | v1.7.0 |
| Traefik (chart / image) | 42.4.1 / 3.7.19 |
| Chart Helm `opentelemetry-demo` | 0.31.0 (images applicatives `1.10.0`) |
| Image `otelcol-contrib` du chart | 0.102.1 |
| Image `flagd` du chart | v0.10.1 |

Le nom d'hôte de la boutique s'appuie sur `sslip.io` et résout vers l'adresse publique de `clt-N`, sur le port `TCP/8080` publié par KinD :

- `http://otel-demo.$INGRESS_HOST:8080/` : l'interface web de la boutique (`frontendproxy`) ;
- `http://otel-demo.$INGRESS_HOST:8080/otlp-http/v1/traces` : le chemin relayé par `frontendproxy` vers le **collector** interne pour les traces émises par le JavaScript du navigateur.

## 1. Configurer la connexion OpenTelemetry dans Grafana Cloud

<sub>4</sub> La création du compte se fait depuis le navigateur de votre poste sur [grafana.com](https://grafana.com/) : choisissez le plan gratuit (`Free plan`), qui n'exige pas de carte bancaire et suffit pour la séance.

Une fois connecté à votre portail Grafana Cloud (`https://<votre-instance>.grafana.net`), ouvrez le menu latéral gauche, dépliez **Connections**, puis cliquez sur **Add new connection** :

![Menu Grafana Cloud : Connections puis Add new connection](img/lab11-gcloud-1-menu.png)

<sub>5</sub> Dans le champ de recherche de la page **Add new connection**, saisissez `coll` et sélectionnez l'intégration **OpenTelemetry Collector** :

![Recherche de l'intégration OpenTelemetry Collector dans Grafana Cloud](img/lab11-gcloud-2-search.png)

Ouvrez l'onglet de configuration de **OpenTelemetry Collector**. Dans la section des variables d'environnement, cliquez sur **Lost your token? Generate a new token here** (ou générez un jeton à l'étape de création de la police d'accès), puis relevez les deux valeurs fournies dans le tableau **Environment variable / Value** :

- `GRAFANA_CLOUD_OTLP_ENDPOINT` : l'URL de la passerelle OTLP de votre région (par exemple `https://otlp-gateway-prod-eu-west-2.grafana.net/otlp`) ;
- `GRAFANA_CLOUD_BASIC_AUTH_HEADER` : l'en-tête d'authentification `Basic <base64>` qui encode l'identifiant numérique de votre instance et votre clé d'API Grafana Cloud.

![Variables GRAFANA_CLOUD_OTLP_ENDPOINT et GRAFANA_CLOUD_BASIC_AUTH_HEADER dans l'assistant OpenTelemetry Collector](img/lab11-gcloud-3-config.png)

<sub>6</sub> Gardez cet onglet de navigateur ouvert : vous utiliserez le bouton **Test connection** de l'étape **2. Test your connection** dès que la Demo sera déployée.

## 2. Déployer l'OpenTelemetry Demo avec Helm et la Gateway API

### Créer le cluster et installer la Gateway API

Sur `clt-N`, créez le cluster KinD `cluster` avec le script commun aux labs Kubernetes, puis installez les définitions de ressources de la Gateway API (`v1.7.0`) et Traefik (`42.4.1`), comme au [lab 3](Lab_03_Kubernetes.md) :

```bash
bash ~/opentelemetry-labs/config/cluster/cluster-create.sh
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.7.0/standard-install.yaml
helm repo add traefik https://traefik.github.io/charts
helm repo update
cat > /tmp/traefik-values.yaml <<'EOF'
deployment:
  kind: DaemonSet
ports:
  web:
    hostPort: 80
providers:
  kubernetesGateway:
    enabled: true
gateway:
  enabled: true
  listeners:
    web:
      namespacePolicy:
        from: All
tolerations:
  - key: node-role.kubernetes.io/control-plane
    operator: Exists
    effect: NoSchedule
EOF
helm install traefik traefik/traefik --version 42.4.1 -n traefik --create-namespace \
  -f /tmp/traefik-values.yaml --wait
kubectl get gatewayclass,gateway -n traefik
```

<sub>7</sub> La `GatewayClass traefik` et la `Gateway traefik-gateway` apparaissent avec `ACCEPTED=True` et `PROGRAMMED=True` :

```text
NAME                                             CONTROLLER                      ACCEPTED   AGE
gatewayclass.gateway.networking.k8s.io/traefik   traefik.io/gateway-controller   True       20s

NAME                                                CLASS     ADDRESS   PROGRAMMED   AGE
gateway.gateway.networking.k8s.io/traefik-gateway   traefik             True         20s
```

### Préparer le Secret et le fichier de valeurs Helm avec l'export Grafana Cloud

Créez le dossier de travail `~/lab11`, définissez le nom d'hôte `sslip.io` de la boutique et enregistrez les deux variables relevées dans l'assistant Grafana Cloud dans un Secret Kubernetes `grafana-cloud-otlp`. La ligne qui définit `GRAFANA_CLOUD_BASIC_AUTH_HEADER` commence par une espace : grâce à `HISTCONTROL=ignoreboth`, elle n'est pas enregistrée dans l'historique du terminal, et le jeton ne figure ni dans `otel-values.yaml` ni dans le ConfigMap du **collector**.

```bash
export HISTCONTROL=ignoreboth
mkdir -p ~/lab11
cd ~/lab11
INGRESS_HOST="$(curl -s https://api.ipify.org | tr '.' '-').sslip.io"
FQDN="otel-demo.${INGRESS_HOST}"
```bash

Puis

```bash
GRAFANA_CLOUD_OTLP_ENDPOINT="https://otlp-gateway-prod-eu-west-2.grafana.net/otlp"   # <- valeur lue dans Grafana Cloud
GRAFANA_CLOUD_BASIC_AUTH_HEADER="Basic MTIzNDU2NzpnbGNf..."                         # <- jeton Basic (espace en tête)
```bash

Et enfin
 
```bash
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: grafana-cloud-otlp
type: Opaque
stringData:
  endpoint: "$GRAFANA_CLOUD_OTLP_ENDPOINT"
  auth_header: "$GRAFANA_CLOUD_BASIC_AUTH_HEADER"
EOF
unset GRAFANA_CLOUD_BASIC_AUTH_HEADER
echo "Boutique : http://$FQDN:8080/"
```

<sub>8</sub> Générez ensuite `otel-values.yaml`. Ce fichier désactive les services qui épuiseraient le quota gratuit (`accountingService`, `frauddetectionService`) ainsi que les quatre backends locaux (`opensearch`, `grafana`, `prometheus`, `jaeger`). Il garde le `loadgenerator` mais le limite à un seul utilisateur Locust, sans trafic navigateur : quelques requêtes par minute suffisent à produire en continu des traces et des logs porteurs de `trace_id`, sans saturer le quota ni lancer de navigateur headless. Il dirige les traces du navigateur vers `http://$FQDN:8080/otlp-http/v1/traces` (chemin relayé en interne par `frontendproxy` vers le **collector**, sans exposer le Service du **collector** publiquement), injecte le Secret `grafana-cloud-otlp` dans l'environnement du **collector** via `extraEnvs`, et branche les trois pipelines (`traces`, `metrics`, `logs`) avec `[memory_limiter, batch]` sur l'exporteur `otlphttp/grafana_cloud` :

```bash
cat > otel-values.yaml <<EOF
components:
  frontendProxy:
    enabled: true
  frontend:
    enabled: true
    envOverrides:
      - name: PUBLIC_OTEL_EXPORTER_OTLP_TRACES_ENDPOINT
        value: http://$FQDN:8080/otlp-http/v1/traces
  loadgenerator:
    enabled: true
    envOverrides:
      - name: LOCUST_USERS
        value: "1"
      - name: LOCUST_SPAWN_RATE
        value: "0.5"
      - name: LOCUST_BROWSER_TRAFFIC_ENABLED
        value: "false"
  accountingService:
    enabled: false
  frauddetectionService:
    enabled: false
  kafka:
    enabled: true
  flagd:
    enabled: true

opensearch:
  enabled: false
grafana:
  enabled: false
prometheus:
  enabled: false
jaeger:
  enabled: false

opentelemetry-collector:
  extraEnvs:
    - name: GRAFANA_CLOUD_OTLP_ENDPOINT
      valueFrom:
        secretKeyRef:
          name: grafana-cloud-otlp
          key: endpoint
    - name: GRAFANA_CLOUD_BASIC_AUTH_HEADER
      valueFrom:
        secretKeyRef:
          name: grafana-cloud-otlp
          key: auth_header
  config:
    receivers:
      otlp:
        protocols:
          http:
            cors:
              allowed_origins:
                - "http://$FQDN:8080"
      hostmetrics:
        scrapers:
          load:
          memory:
    exporters:
      otlphttp/grafana_cloud:
        endpoint: "\${env:GRAFANA_CLOUD_OTLP_ENDPOINT}"
        headers:
          Authorization: "\${env:GRAFANA_CLOUD_BASIC_AUTH_HEADER}"
    processors:
      batch:
        timeout: 5s
    service:
      extensions: [health_check]
      pipelines:
        traces:
          receivers: [otlp]
          processors: [memory_limiter, batch]
          exporters: [otlphttp/grafana_cloud, debug]
        metrics:
          receivers: [otlp, hostmetrics]
          processors: [memory_limiter, batch]
          exporters: [otlphttp/grafana_cloud, debug]
        logs:
          receivers: [otlp]
          processors: [memory_limiter, batch]
          exporters: [otlphttp/grafana_cloud, debug]
EOF
```

Ajoutez le dépôt Helm OpenTelemetry et installez la release `my-otel-demo` en version `0.31.0` :

```bash
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm repo update
helm install my-otel-demo open-telemetry/opentelemetry-demo --values otel-values.yaml --version 0.31.0
```

<sub>9</sub> La sortie d'installation mentionne `kubectl port-forward`, qui n'est pas nécessaire ici : vous exposez `frontendproxy` à travers la Gateway API par une `HTTPRoute` rattachée à `traefik-gateway` :

```bash
cat > routes.yaml <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: boutique
spec:
  parentRefs:
    - name: traefik-gateway
      namespace: traefik
  hostnames:
    - $FQDN
  rules:
    - backendRefs:
        - name: my-otel-demo-frontendproxy
          port: 8080
EOF
kubectl apply -f routes.yaml
kubectl get httproute
```

```text
NAME       HOSTNAMES                                  AGE
boutique   ["otel-demo.152-42-131-62.sslip.io"]       5s
```

Attendez une à deux minutes que les images des microservices soient téléchargées sur les nœuds workers, puis vérifiez la répartition des pods :

```bash
kubectl get pods --no-headers | awk '{print $3}' | sort | uniq -c
kubectl get pods -o wide --no-headers | awk '{print $7}' | sort | uniq -c
```

<sub>10</sub> Lorsque les pods sont à l'état `Running`, ouvrez la boutique dans votre navigateur à l'adresse `http://$FQDN:8080/`, parcourez quelques fiches produits et ajoutez un article au panier pour produire des traces, des métriques et des logs :

![Page d'accueil de la boutique OpenTelemetry Demo](img/lab11-otel-demo.png)

> [!NOTE]
>
> Les chemins `/grafana/` et `/jaeger/ui/` répondent `503` : ces composants locaux ont été désactivés dans `otel-values.yaml`, puisque toute la télémétrie part vers Grafana Cloud. Le chemin `/loadgen/` répond `200` puisque le générateur est conservé, mais le lab n'utilise pas son interface.

## 3. Corréler les logs et les traces dans Grafana Cloud

Dans les outils de développement de votre navigateur (onglet **Network**), observez les requêtes envoyées lors de votre navigation : le SDK JavaScript du navigateur envoie directement ses spans via `http://$FQDN:8080/otlp-http/v1/traces`, que `frontendproxy` relaie en interne au **collector** :

![Traces OTLP émises par le navigateur vers le collector](img/lab11-browser-traces.png)

<sub>11</sub> Revenez dans l'onglet de l'assistant **OpenTelemetry Collector** de Grafana Cloud, à l'étape **2. Test your connection**, et cliquez sur **Test connection** : le portail confirme que la télémétrie est bien reçue :

![Confirmation de réception de la télémétrie dans Grafana Cloud](img/lab11-gcloud-test-ok.png)

Ouvrez maintenant **Explore** dans le menu latéral de Grafana Cloud, sélectionnez la source de données de logs (**Loki**, nommée `grafanacloud-<instance>-logs`) et filtrez sur `service_name = recommendationservice` :

![Consultation des logs de recommendationservice dans Grafana Cloud (Loki)](img/lab11-loki-logs.png)

<sub>12</sub> Dépliez une ligne de log issue d'une requête pour inspecter ses champs : elle porte le `trace_id` et le `span_id` de la requête qui l'a produit, ainsi que `service_namespace = opentelemetry-demo` :

![Champ trace_id présent dans les détails d'une ligne de log Loki](img/lab11-loki-traceid.png)

> [!NOTE]
>
> Seuls les logs émis pendant le traitement d'une requête portent ce contexte de trace. Les lignes de démarrage ou de maintenance, comme celles de Kafka, en sont dépourvues. Le `loadgenerator` réglé sur un utilisateur fournit ce trafic en continu, sans que la corrélation dépende de votre navigation.

Copiez la valeur de `trace_id`, basculez la source de données d'**Explore** sur **Tempo** (`grafanacloud-<instance>-traces`) et collez cet identifiant dans la requête TraceQL : vous obtenez le waterfall complet de la trace distribuée à travers `frontendproxy`, `frontend`, `recommendationservice`, `flagd` et `productcatalogservice` :

![Trace distribuée ouverte dans Tempo à partir du trace_id relevé dans les logs](img/lab11-tempo-trace.png)

<sub>13</sub> Cliquez sur **Split** en haut à droite d'**Explore** pour afficher côte à côte la trace dans Tempo à gauche et les logs correspondants dans Loki à droite (`{service_name="cartservice", service_namespace="opentelemetry-demo"}`) :

![Vue côte à côte corrélée : traces Tempo à gauche et logs Loki à droite](img/lab11-split-logs-traces.png)

## 4. Premier incident : panne sur le catalogue produits

Le service `flagd` pilote les feature flags de la Demo à partir du ConfigMap `my-otel-demo-flagd-config`. Le schéma suivant résume l'incident que vous allez déclencher et le parcours de diagnostic dans Grafana Cloud :

```mermaid
---
title: "Corrélation logs / traces lors de l'activation du flag productCatalogFailure"
---
flowchart LR
  FF["flagd<br/>productCatalogFailure = on"] -.->|"déclenche l'erreur"| APP["productcatalogservice<br/>span en erreur, HTTP 500"]
  APP -->|"log avec trace_id"| LOKI["Loki<br/>logs"]
  APP -->|"span OTLP"| TEMPO["Tempo<br/>traces"]
  LOKI -.->|"report du trace_id"| TEMPO
  TEMPO -->|"Status Message : Feature Flag Enabled"| DIAG["Cause racine identifiée"]

  classDef app fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
  classDef backend fill:#ede9fe,stroke:#6d28d9,color:#4c1d95
  classDef ok fill:#dcfce7,stroke:#15803d,color:#14532d

  class FF,APP app
  class LOKI,TEMPO backend
  class DIAG ok
```

<sub>14</sub> Vérifiez d'abord l'état initial du flag `productCatalogFailure` en interrogeant le service `flagd` à travers la passerelle de la boutique :

```bash
curl -s -X POST "http://$FQDN:8080/flagservice/flagd.evaluation.v1.Service/ResolveBoolean" \
  -H "Content-Type: application/json" \
  -d '{"flagKey":"productCatalogFailure","context":{}}' | jq .
```

```json
{
  "value": false,
  "reason": "STATIC",
  "variant": "off",
  "metadata": {}
}
```

Activez la panne en basculant `"defaultVariant"` de `"off"` à `"on"` pour `productCatalogFailure` dans le ConfigMap `my-otel-demo-flagd-config` :

```bash
kubectl get cm my-otel-demo-flagd-config -o yaml \
  | sed '/"productCatalogFailure":/,/"defaultVariant":/ s/"defaultVariant": "off"/"defaultVariant": "on"/' \
  | kubectl apply -f -
```

> [!WARNING]
>
> Le kubelet synchronise les volumes ConfigMap montés dans les pods périodiquement (`syncFrequency` plus le TTL de son cache). Attendez avec la boucle ci-dessous que le fichier soit mis à jour dans le pod `flagd` : `flagd` recharge alors le fichier et notifie `productcatalogservice` sur son flux gRPC. Ne redémarrez pas le pod `flagd`, ce qui couperait le flux gRPC ouvert par `productcatalogservice`.

<sub>15</sub> Attendez que le kubelet ait propagé le ConfigMap et que `flagd` renvoie `true` :

```bash
ok=0
for i in $(seq 1 24); do
  res=$(curl -s -X POST "http://$FQDN:8080/flagservice/flagd.evaluation.v1.Service/ResolveBoolean" \
    -H "Content-Type: application/json" \
    -d '{"flagKey":"productCatalogFailure","context":{}}')
  if echo "$res" | jq -e '.value == true' >/dev/null 2>&1; then
    echo "$res" | jq .
    ok=1
    break
  fi
  sleep 5
done
[ "$ok" -eq 1 ] || { echo "Délai dépassé : le flag n'est pas encore actif" >&2; false; }
```

```json
{
  "value": true,
  "reason": "STATIC",
  "variant": "on",
  "metadata": {}
}
```

Ce flag provoque une erreur sur le produit d'identifiant `OLJCESPC7Z` (National Park Foundation Explorascope). Interrogez l'API produit correspondante :

```bash
curl -s -o /dev/null -w "%{http_code}\n" "http://$FQDN:8080/api/products/OLJCESPC7Z"
```

```text
500
```

<sub>16</sub> Ouvrez la page `http://$FQDN:8080/product/OLJCESPC7Z` dans votre navigateur : la page HTML répond `200`, mais l'appel API sous-jacent échoue en `500` et la fiche affiche un produit vide à `$ 0.00` :

![Fiche produit /product/OLJCESPC7Z en erreur après activation du feature flag](img/lab11-product-ko.png)

Dans l'onglet **Network** des outils de développement du navigateur, inspectez le payload de la requête `traces` envoyée après cet échec : le span client du navigateur porte `http.status_code: 500` (`Internal Server Error`) ainsi que son `traceId` :

![Span d'erreur 500 visible dans le payload OTLP du navigateur](img/lab11-browser-error-trace.png)

<sub>17</sub> Ouvrez cette trace dans **Tempo** (Grafana Cloud **Explore**) et dépliez l'arbre des spans jusqu'au span `oteldemo.ProductCatalogService/GetProduct` du service `productcatalogservice` : le panneau de droite affiche `Status: error` et `Status Message: Error: ProductCatalogService Fail Feature Flag Enabled`, qui donne directement la cause racine :

![Trace en erreur dans Tempo : Status Message indique ProductCatalogService Fail Feature Flag Enabled](img/lab11-tempo-error-span.png)

Vous pouvez également partir des erreurs sans connaître le `trace_id` à l'avance, en exécutant une requête **TraceQL** dans Tempo pour lister toutes les traces en erreur (`{status=error}` ou `{.http.status_code = 500}`), puis en ouvrant la trace fautive dans un second volet :

```text
{.http.status_code = 500}
```

![Recherche TraceQL des spans en erreur et inspection de la trace côte à côte dans Tempo](img/lab11-tempo-traceql-error.png)

<sub>18</sub> Rédigez le compte rendu court de l'incident :

- **Symptôme** : la fiche `/product/OLJCESPC7Z` affiche `$ 0.00` et `GET /api/products/OLJCESPC7Z` renvoie `HTTP 500`.
- **Preuves** : trace distribuée en erreur depuis `frontend-web` jusqu'à `productcatalogservice`, trouvée par la requête TraceQL `{.http.status_code = 500}`.
- **Cause** : `Status Message: Error: ProductCatalogService Fail Feature Flag Enabled` sur le span gRPC `oteldemo.ProductCatalogService/GetProduct`.
- **Correctif** : remettre `productCatalogFailure` à `"off"` dans `my-otel-demo-flagd-config`.

Appliquez le correctif, attendez que `flagd` renvoie de nouveau `false`, puis vérifiez que l'API produit répond `200` :

```bash
kubectl get cm my-otel-demo-flagd-config -o yaml \
  | sed '/"productCatalogFailure":/,/"defaultVariant":/ s/"defaultVariant": "on"/"defaultVariant": "off"/' \
  | kubectl apply -f -
ok=0
for i in $(seq 1 24); do
  res=$(curl -s -X POST "http://$FQDN:8080/flagservice/flagd.evaluation.v1.Service/ResolveBoolean" \
    -H "Content-Type: application/json" \
    -d '{"flagKey":"productCatalogFailure","context":{}}')
  if echo "$res" | jq -e '.value == false' >/dev/null 2>&1; then
    ok=1
    break
  fi
  sleep 5
done
if [ "$ok" -eq 1 ]; then
  curl -s -o /dev/null -w "%{http_code}\n" "http://$FQDN:8080/api/products/OLJCESPC7Z"
else
  echo "Délai dépassé : le flag est encore actif" >&2
  false
fi
```

```text
200
```

## 5. Deuxième incident : cas libre

<sub>19</sub> Le ConfigMap `my-otel-demo-flagd-config` contient d'autres pannes préconfigurées. Affichez leur liste et leur description, triées pour ne pas dépendre de l'ordre des clés du ConfigMap :

```bash
kubectl get cm my-otel-demo-flagd-config -o jsonpath='{.data.demo\.flagd\.json}' \
  | jq -r '.flags | to_entries[] | "\(.key) (\(.value.defaultVariant)) : \(.value.description)"' | sort
```

```text
adServiceFailure (off) : Fail ad service
adServiceHighCpu (off) : Triggers high cpu load in the ad service
adServiceManualGc (off) : Triggers full manual garbage collections in the ad service
cartServiceFailure (off) : Fail cart service
imageSlowLoad (off) : slow loading images in the frontend
kafkaQueueProblems (off) : Overloads Kafka queue while simultaneously introducing a consumer side delay leading to a lag spike
loadgeneratorFloodHomepage (off) : Flood the frontend with a large amount of requests.
paymentServiceFailure (off) : Fail payment service charge requests
paymentServiceUnreachable (off) : Payment service is unavailable
productCatalogFailure (off) : Fail product catalog service on a specific product
recommendationServiceCacheFailure (off) : Fail recommendation service cache
```

> [!NOTE]
>
> La liste du ConfigMap contient d'autres flags, mais seuls deux scénarios ont été rejoués pour ce lab et sont proposés en exercice. Une règle de ciblage ou une charge intermittente rend les autres pannes difficiles à diagnostiquer en séance : `paymentServiceFailure` est le seul à retenir ici.

Activez le flag booléen `paymentServiceFailure` en remplaçant son `"defaultVariant": "off"` par `"on"`, attendez que `flagd` confirme l'activation avec la même boucle qu'à la partie 4 (en remplaçant `flagKey` par le nom du flag choisi), puis menez le diagnostic complet dans Grafana Cloud :

1. observez le symptôme sur la boutique (`http://$FQDN:8080/`) en passant une commande ou en consultant des produits ;
2. repérez les spans en erreur ou anormalement lents dans **Tempo** avec TraceQL (`{status=error}` ou `{duration > 1s}`) ;
3. croisez avec les logs correspondants dans **Loki** en utilisant le `trace_id` et la vue **Split** ;
4. rédigez le compte rendu court (symptôme, preuves, cause, correctif) et remettez le flag à `"off"`.

## 6. Un incident tiré au sort

<sub>20</sub> Un incident est maintenant déclenché sur votre environnement. Copiez le script fourni dans le dépôt et lancez-le sans argument : il choisit l'un des incidents de la Demo de façon reproductible pour votre `LAB_ID`, l'active dans `my-otel-demo-flagd-config`, attend que `flagd` ait pris le changement en compte, puis affiche uniquement le symptôme remonté par les utilisateurs :

```bash
cp ~/opentelemetry-labs/config/lab11/injecter-incident.sh ~/lab11/
cd ~/lab11
./injecter-incident.sh
```

Le symptôme affiché dépend du tirage de votre `LAB_ID`. Voici un exemple :

```text
Symptôme : des utilisateurs signalent que la validation d'une commande échoue au paiement.
```

<sub>21</sub> Le symptôme change d'un groupe à l'autre, et le nom du flag n'apparaît pas dans la sortie. À vous de jouer : sans consulter le ConfigMap avant d'avoir formulé une hypothèse, partez de ce symptôme, retrouvez le service et l'opération en cause dans Grafana Cloud, relevez les preuves (requête TraceQL, `Status Message` du span fautif, logs corrélés par `trace_id`), puis remettez le flag à `"off"` et vérifiez le retour à la normale. Le `loadgenerator` à un utilisateur passe régulièrement un checkout en échec : si votre tirage porte sur le paiement, les traces en erreur arrivent dans Tempo sans que vous ayez à naviguer sur la boutique. Relancer le script sans argument désactive l'incident en cours et active le suivant. Le nom du flag n'est pas donné dans le lab : votre compte rendu s'appuie sur les données observées, pas sur la lecture de la configuration.

## 7. Un second incident

Relancez le script sans argument : il désactive l'incident précédent et active l'autre scénario, dont le symptôme diffère du premier. Voici un exemple de sortie :

```bash
cd ~/lab11
./injecter-incident.sh
```

```text
Symptôme : des utilisateurs signalent que les images des produits mettent plusieurs secondes à apparaître.
```

> [!TIP]
>
> Un incident sans erreur ne se repère pas par le statut des spans : comparez les durées des traces avec celles d'une requête normale, puis examinez les attributs du span le plus long et les logs qui partagent son `trace_id`. Si le symptôme annonce une erreur, partez de `{.http.status_code = 500}` ou `{status=error}`. Les traces de l'incident de la [partie 4](#4-premier-incident--panne-sur-le-catalogue-produits) restent visibles dans Tempo sur la même fenêtre de temps : partez des traces les plus récentes ou resserrez la fenêtre, pour ne pas diagnostiquer le mauvais incident.

<sub>22</sub> Rédigez le compte rendu court de l'incident (symptôme, preuves, cause, correctif), remettez le flag à `"off"`, puis vérifiez le retour à la normale. Chaque relance sans argument alterne entre les deux incidents en désactivant le précédent. Aucune des deux parties ne donne le nom du flag activé : c'est le diagnostic qui le désigne.

## 8. Synthèse : la méthode

Comparez les démarches suivies : les signaux consultés en premier peuvent varier (partir d'un log Loki pour ouvrir la trace Tempo par son `trace_id`, ou partir d'une requête TraceQL `{status=error}` dans Tempo pour inspecter le `Status Message` et les logs du span), mais la chaîne de preuves reste la même :

1. **Observer le symptôme** côté utilisateur (code HTTP, composant en erreur dans la page, lenteur).
2. **Circonscrire le service et l'opération** avec une requête TraceQL ou les métriques dans Grafana Cloud.
3. **Isoler la cause racine** en dépliant la trace distribuée jusqu'au span fautif (`Status Message`, attributs du span).
4. **Confirmer avec les logs corrélés** dans Loki grâce au `trace_id` partagé.
5. **Appliquer le correctif et vérifier le retour à la normale**.

## Cleanup

<sub>23</sub> Désinstallez la release Helm, supprimez le cluster KinD (ce qui libère la mémoire et le port `TCP/8080` de `clt-N`) et supprimez le fichier contenant le jeton Grafana Cloud :

```bash
helm uninstall my-otel-demo
kind delete cluster --name cluster
rm -rf ~/lab11 /tmp/traefik-values.yaml
```

Le compte Grafana Cloud reste en place après l'arrêt du cluster. Si vous ne comptez pas le réutiliser, révoquez le jeton depuis la page **Access Policies** de votre portail Grafana Cloud.
