# Lab 11 : choix de la version de l'OpenTelemetry Demo

Dernière vérification : 12 décembre 2026.

## Décision

Je garde le chart Helm `open-telemetry/opentelemetry-demo` en `0.31.0` (images applicatives `1.10.0`) pour le lab 11, et je ne le remplace pas par le `0.43.1` (`3.2.0`) pour la dernière journée de formation. C'est une décision de séance, pas un choix définitif : les conditions pour rouvrir le sujet sont listées en fin de document.

Les raisons tiennent en trois points : la machine `clt-N` n'a pas la capacité de faire tourner la dernière version, les changements du chart cassent presque toutes les commandes du lab, et les scénarios d'incident que nous avons validés par rejeu ne sont plus les mêmes.

## État actuel du lab 11

Le lab est `Lab_11_Diagnostic_Incident.md`, avec `animateur/lab11.md` pour les notes, `config/lab11/injecter-incident.sh` pour les énigmes et quinze captures `img/lab11-*.png`. Versions épinglées : Gateway API `v1.7.0`, Traefik `42.4.1` (image `3.7.19`), chart `0.31.0`, image du **collector** `0.102.1`, `flagd` `v0.10.1`.

Le déroulé déploie la Demo sur un cluster KinD `cluster` à quatre nœuds sur `clt-N`, désactive les quatre backends locaux (`opensearch`, `grafana`, `prometheus`, `jaeger`), envoie les trois signaux vers Grafana Cloud par un Secret `grafana-cloud-otlp`, limite le `loadgenerator` à un utilisateur Locust sans trafic navigateur, et expose la boutique par une `HTTPRoute` sur `frontendproxy`. Le script d'énigmes alterne entre deux scénarios prouvés et désactive le précédent à chaque relance.

État vérifié le 12 décembre sur `clt-0` : release `my-otel-demo` installée, 18 pods, tous les flags à `off`, clone du dépôt à `270b95a`, script `injecter-incident.sh` présent. `main` est à `270b95a`, les PR 120, 121, 122 et 123 sont fusionnées, aucune PR ouverte.

Les accès Grafana Cloud utilisés pour les rejeux sont dans `secrets.txt`, à la racine du poste de rédaction, donc dans le checkout : le fichier est non versionné et volontairement non ajouté au `.gitignore` (choix de l'utilisateur), il apparaît comme non suivi dans `git status`. Il existe donc un risque réel d'indexation accidentelle. La parade appliquée est de n'ajouter au dépôt que des fichiers nommés explicitement et de relire `git status` avant chaque commit ; aucune valeur de ce fichier ne figure dans la documentation. Pour supprimer ce risque, il faudrait déplacer le fichier hors du checkout ou revenir sur le choix de ne pas l'ignorer. Les machines `clt-0.monlab.top` et `srv-0.monlab.top` sont joignables par la clé SSH locale, et l'état Terraform local dans `tf/` porte `group_count=1`. Terraform Cloud est signalé indisponible pour cause d'incident de sécurité, information donnée par l'utilisateur et non vérifiée par moi.

## Ce que la dernière version apporte

Relevé le 12 décembre sur les dépôts amont (`opentelemetry-demo` et `opentelemetry-helm-charts`) :

| Élément | `0.31.0` | `0.43.1` |
|---|---|---|
| Version applicative | `1.10.0` | `3.2.0` |
| Sous-chart `opentelemetry-collector` | `0.93.1` | `0.184.3` |
| Jaeger / Prometheus / Grafana / OpenSearch | `3.0.10` / `25.21.0` / `7.3.11` / `2.19.0` | `4.21.0` / `31.1.0` / `15.0.0` / `3.11.0` |
| Composants applicatifs actifs | 19 | 25 (`firepit` désactivé) |
| Somme de leurs limites mémoire | 3,58 GiB | 6,2 GiB |
| **collector** | 200 Mi en Deployment | 400 Mi en DaemonSet |
| Section de configuration du **collector** | 85 lignes | 299 lignes |

Environ 75 versions du chart séparent les deux tags, de novembre 2025 à décembre 2026. L'`UPGRADING.md` du chart indique qu'il n'existe pas de mise à jour : il faut supprimer la release puis réinstaller. La version `0.41.0` (Demo `3.0.0`) regroupe à elle seule environ 270 commits amont.

Apports notables, vérifiés dans les fichiers du chart et les notes de version :

- Profiling optionnel, désactivé par défaut : composant `firepit` (`ghcr.io/florianl/firepit:v0.3.0`) et seconde instance du sous-chart collector `otel-ebpf-profiler` en DaemonSet, avec le receiver `profiling`, un pipeline `profiles`, `--feature-gates=service.profilesSupport` et le preset `profiling` qui apporte `hostPID`, un `securityContext` privilégié et le montage `tracefs`.
- Pile IA `agent` / `mcp` / `chatbot`, serveur OpAMP `opamp-server`, documentation `telemetry-docs`, base `astronomy-db` (PostgreSQL 19), `valkey-cart` à la place de Redis.
- **collector** en DaemonSet avec les presets `hostMetrics`, `kubernetesAttributes`, `kubeletMetrics`, `clusterMetrics`, `annotationDiscovery`, receivers `kafkametrics`, `postgresql`, `file_log/valkey` (montage `hostPath` de `/var/log/pods`), processors `transform/sanitize_spans`, `transform/redact_sensitive_data`, `redaction`, `transform/sanitize_logs`, `transform/browser_events`, `gen_ai_normalizer`, extension `opamp`.
- OTLP/HTTP `4318` devient le protocole d'export par défaut à la place de gRPC `4317`. Le frontend utilise le SDK navigateur et exporte aussi des logs, avec `PUBLIC_OTEL_EXPORTER_OTLP_LOGS_ENDPOINT` à côté de `PUBLIC_OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`. L'exemple `public-hosted-ingress` expose le collector par un ingress dédié, alors que notre lab fait relayer `/otlp-http/v1/traces` par `frontendproxy`.
- Générateur : k6 en `0.41`, retour à Locust en `0.42`, 5 utilisateurs par défaut avec poids explicites `LOCUST_HTTP_USER_WEIGHT=9` et `LOCUST_BROWSER_USER_WEIGHT=1`.
- Nouveaux dashboards, nouvel attribut de ressource `service.criticality`, durcissement `readOnlyRootFilesystem` sur plusieurs services, `values.schema.json` et documentation générée par helm-docs.

## Capacité matérielle de `clt-N`

Mesures prises le 12 décembre sur `clt-0`, un `s-4vcpu-8gb` : 4 vCPU, 7,8 GiB de RAM, 2 GiB de swap, 154 Go de disque (21 Go utilisés). Avec notre déploiement `0.31.0` à 18 pods et un utilisateur Locust, la machine consomme environ 70 % du CPU (15,5 % de temps volé par l'hyperviseur), 3,3 GiB de RAM, 4,6 GiB disponibles, 23 MiB de swap ; les quatre nœuds KinD pèsent ensemble environ 4,1 GiB.

| Poste | Avec notre style (backends locaux désactivés) |
|---|---|
| Limites des composants `0.43.1` | 6,2 GiB |
| **collector** en DaemonSet, 400 Mi sur 4 nœuds | 1,6 GiB |
| Total | 7,8 GiB de limites, soit la RAM physique seule |
| Backends locaux s'ils étaient activés | environ 2,6 GiB de plus, soit environ 10,4 GiB au total |

Les limites dépassent donc la mémoire disponible avant même de compter l'OS, Docker, kubelet et l'overhead des conteneurs KinD. Le CPU suit le même raisonnement : notre version réduite utilise déjà près de trois des quatre vCPU, alors que la `3.2.0` ajoute six composants, un collector DaemonSet avec cinq presets sur chaque nœud et cinq utilisateurs Locust.

Deux contraintes dépassent la seule capacité brute : le profiler exige des privilèges que les nœuds KinD, qui sont des conteneurs, ne reçoivent pas avec `config/cluster/cluster-create.sh`, et `file_log/valkey` demande un montage de `/var/log/pods` depuis l'hôte.

## Ce que casserait une montée de version

Relevé dans l'`UPGRADING.md` du `0.43.1` et par comparaison des `values.yaml` :

- `0.35` supprime le préfixe du nom de release : `my-otel-demo-frontendproxy` devient `frontend-proxy`, `my-otel-demo-otelcol` devient `otel-collector`. Notre `routes.yaml` et nos références au collector changent.
- `0.36` renomme tous les composants en kebab-case : `frontendProxy` → `frontend-proxy`, `loadgenerator` → `load-generator`, `accountingService` → `accounting`, `frauddetectionService` → `fraud-detection`. Le schéma `values.schema.json` du `0.43.1` déclare `additionalProperties: false` sur `components` et ne connaît que les clés en kebab-case : notre fichier de valeurs actuel échoue donc à la validation de Helm avant tout déploiement, il n'est pas ignoré silencieusement.
- `0.41` renomme les exporters `otlp/jaeger` → `otlp_grpc/jaeger`, `otlphttp/prometheus` → `otlp_http/prometheus`, et le connecteur `spanmetrics` → `span_metrics`.
- Notre fichier de valeurs remplace entièrement `opentelemetry-collector.config`. Sur un DaemonSet avec presets, `alternateConfig` et feature gates, cette stratégie est à revalider au `helm template` avant tout rejeu.
- Les flags changent de nom et de sémantique : `paymentServiceFailure` → `paymentFailure` avec des variantes en pourcentage, `cartServiceFailure` → `cartFailure`, `recommendationServiceCacheFailure` → `recommendationCacheFailure`. `productCatalogFailure` et `imageSlowLoad` (`5sec`, `10sec`, `off`) existent toujours. De nouveaux flags apparaissent, dont `cartMetricCardinalityOverflow`, `kafkaConsumerDead`, `valkeyMemoryPressure`, `webInteractionSlowdown`, et `kafkaQueueProblems` passe à des variantes de délai `1sec`, `3sec`, `5sec`.

## Scénarios prouvés et effort de réécriture

Les faits établis par rejeu sur `clt-0` avec le compte Grafana Cloud, le 12 décembre :

- `productCatalogFailure` produit un `500` sur `/api/products/OLJCESPC7Z` et le `Status Message: Error: ProductCatalogService Fail Feature Flag Enabled` sur le span `oteldemo.ProductCatalogService/GetProduct` dans Tempo.
- `paymentServiceFailure` produit des traces en erreur avec `Status Message: PaymentService Fail Feature Flag Enabled` sur `oteldemo.PaymentService/Charge` (trace `5db73693a3112a0525b836f53db28471`).
- `imageSlowLoad=10sec` donne `ResolveInt` à `value: "10000"`, et une image chargée avec `x-envoy-fault-delay-request: 10000` répond en 10,005 s contre 0,014 s sans l'en-tête.
- Le script d'énigmes alterne entre les deux derniers, avec désactivation et attente de propagation du précédent.

Les scénarios `cartServiceFailure` et `recommendationServiceCacheFailure` ont été écartés faute de rejeu concluant. Sous `3.2.0`, aucun de ces quatre scénarios n'est prouvé : il faudrait les rejouer un par un, et le premier incident de la partie 4 avec eux.

Estimation de la réécriture, hypothèse de travail et non durée mesurée : 12 à 18 heures de travail effectif, soit deux à trois journées, et trois à cinq jours calendaires en comptant les téléchargements d'images, les propagations `flagd` et les revues Copilot. Répartition envisagée : 30 min pour le redimensionnement de `clt_size` et l'apply local, 1 à 2 h d'analyse technique, 2 à 3 h pour le fichier de valeurs, 1 h pour les routes et les endpoints navigateur, 1 à 2 h pour le script d'énigmes, 2 à 3 h pour le corps du lab et les notes animateur, 4 à 6 h de rejeux complets, 1 à 2 h de captures, 1 à 2 h de cycles de revue. Environ une heure d'analyse technique est déjà faite.

## Pistes écartées et conditions pour rouvrir le sujet

- Élaguer la `3.2.0` sur la machine actuelle : désactiver la pile IA, le profiling, les backends locaux et le générateur ramènerait la mémoire sous contrôle, mais le CPU reste saturé et le lab ne montrerait plus la Demo dans sa configuration normale.
- Garder les captures existantes : elles montrent l'interface de la `1.10.0`, pas celle de la `3.2.0` qui ajoute chatbot et nouveaux dashboards.
- Ajouter le profiling au lab 11 : c'est un quatrième signal, avec des privilèges et des versions propres, absent des objectifs actuels du lab.
- Redimensionner `clt_size` vers `s-8vcpu-16gb` : c'est un changement d'infrastructure avec apply local (l'état `tf/` porte `group_count=1`), à faire seulement si un vrai chantier de réécriture est décidé.

Je rouvrirais le chantier si une machine plus grosse est disponible, si l'on accepte de refaire les quinze captures et deux à trois rejeux complets, si la stratégie de fusion de la configuration du **collector** est validée au `helm template`, et si chaque scénario d'incident est re-prouvé sur la `3.2.0`. Un lab séparé pour le profiling ou la pile IA me paraît préférable à une montée de version du lab 11.
