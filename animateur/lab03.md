# Lab 3 - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| 1. Préparer le cluster et les applications | 20 min |
| 2. Backends sur srv-N et gateway | 35 min |
| 3. Agent | 20 min |
| 4. Logs avec Fluent Bit | 25 min |
| 5. Operator et auto-instrumentation | 30 min |

Si le groupe est en retard, les parties 2 et 5 sont les plus démonstratives : conservez-leur au moins 20 minutes chacune et abrégez la lecture du rendu `helm template` de la partie 2.

## Architecture retenue

- Les backends (Jaeger 2.23.0 et VictoriaLogs v1.54.0) tournent sur `srv-N`, avec Docker Compose (`config/lab03/compose.yaml`), et non dans le cluster. Les traces et les logs quittent le cluster par la gateway, sur les ports 4318 et 9428 de `srv-N`, et les interfaces web sont jointes directement sur ces ports (16686 et 9428).
- Fluent Bit (chart 0.58.3, image 5.1.3) lit les logs des nœuds et les envoie en OTLP/HTTP à la gateway. Le preset `logsCollection` du chart du collector n'est pas utilisé : l'agent ne collecte que les traces.
- La gateway joint `srv-N` par son nom DNS public. En production, on passerait par le réseau privé du VPC et par TLS.

## Rejeux du 21 et du 23 novembre 2026

Le lab a été rejoué intégralement le 23 novembre 2026 sur les machines reconstruites (`clt-0` et `srv-0`), confirmant le rejeu initial du 21 novembre. Tout le parcours a été déroulé : création du cluster KinD (1 control-plane, 3 workers), Gateway API et Traefik (DaemonSet), déploiement des deux applications, backends en Compose sur `srv-0` (Jaeger et VictoriaLogs), gateway, agent, Fluent Bit, requêtes LogsQL, operator, auto-instrumentation, puis cleanup.

Deux corrections ont été apportées lors de ce rejeu :
- **URL du dépôt Helm open-telemetry** : ajout du trait d'union manquant (`https://open-telemetry.github.io/opentelemetry-helm-charts`), l'ancienne URL sans trait d'union renvoyant une erreur HTTP 404.
- **Fonction vlogs dans helpers.sh** : la fonction transmet désormais la requête LogsQL à l'endpoint `/select/logsql/query` de VictoriaLogs (`curl -s -G "http://${SRV_HOST}:9428/select/logsql/query" --data-urlencode "query=$1"`), rendant fonctionnelles les commandes `vlogs "_msg: ..."` du lab.

Résultats conformes au texte :

- capture `img/lab03-vlogs-logsql.png` refaite sur la nouvelle chaîne de collecte ;
- `crd=10`, Traefik sur les quatre nœuds, `Gateway` programmée ;
- traces `k8s-gateway` comptées à 5 dans Jaeger, attributs `k8s.*` présents sur `k8s-agent` et absents sur `k8s-gateway` ;
- un pod Fluent Bit par worker, messages `GET /api/orders` dans VictoriaLogs, requêtes LogsQL et `stats` conformes ;
- init container et variables `OTEL_*` conformes, services `frontend` et `backend` dans Jaeger, deux namespaces dans les traces, `deployment.environment.name=lab3` après l'extra 1 ;
- ressource `OpenTelemetryCollector` prête, un Deployment et trois Services créés ;
- cleanup : releases, espaces de noms et cluster supprimés, `docker compose down -v` sur `srv-0`, ports 8080, 4318, 9428 et 16686 libres sur les deux machines.

## Rejeu du 5 décembre 2026

Le lab a été rejoué intégralement sur `clt-0` et `srv-0`, reconstruites le matin même par Terraform Cloud (groupe 0 d'un apply à 7 groupes). Parcours complet : cluster KinD, Gateway API v1.7.0 et Traefik, deux applications, backends Compose, gateway, agent, Fluent Bit, requêtes LogsQL, operator, auto-instrumentation, les deux exercices `Extra`, puis cleanup. Toutes les sorties attendues ont été obtenues, y compris `crd=10`, 5 traces `k8s-gateway`, les attributs `k8s.*` sur `k8s-agent` et leur absence sur `k8s-gateway`, les 4 lignes de `stats` à 10, les deux namespaces dans les traces, `lab3` après l'extra 1 et la ressource `OpenTelemetryCollector` prête.

Cinq corrections ont été apportées à la suite de ce rejeu :

- **Affichage des schémas Mermaid** : deux frontmatters YAML contenaient un titre avec un deux-points non protégé (`title: Modèle d'architecture OpenTelemetry : Agent to Gateway` et `title: Architecture du lab 3 : ...`). GitHub renvoyait « Unable to render rich display, bad indentation of a mapping entry (1:44) ». Les titres sont maintenant entre guillemets, ce qui les rend valides pour le parseur YAML de Mermaid.
- **Libellés du schéma de la partie 3** : trois nœuds (`AG`, `GW`, `FB`) avaient des libellés entre crochets contenant des parenthèses sans guillemets, par exemple `AG[otel-agent<br/>(DaemonSet)]`. Mermaid interprétait la parenthèse comme une forme de nœud et refusait le schéma (« Parse error on line 12 ... got 'PS' »). Les libellés sont maintenant entre guillemets. Les huit diagrammes du lab ont été validés avec `js-yaml` pour le frontmatter et rendus en SVG avec `mermaid-cli` 11.4.2.
- **Épinglage du chart Traefik** : `helm install traefik` n'avait pas de `--version` et installait la dernière version disponible (43.1.0, image v3.8.0), alors que le tableau annonçait 42.4.1 / 3.7.19. La commande porte désormais `--version 42.4.1`. Le rejeu avec cette version donne bien l'image `v3.7.19`, quatre pods Traefik dont un sur le control-plane, une `Gateway` programmée et les deux applications qui répondent.
- **Tableau des versions** : la ligne de l'image du collector disait « 0.163.2 (version du chart) », ce qui laissait croire que 0.163.2 était la version du chart alors que celui-ci est en 0.179.1. Elle précise désormais « image par défaut du chart ».
- **Extra 1** : `rollout status` ne suivait que `frontend` alors que les deux déploiements étaient redémarrés, et la sortie annoncée était une seule ligne. Pendant la suppression de l'ancien pod, la commande `jsonpath` en affiche deux : le texte attend désormais les deux déploiements et un encart explique la double ligne.

Points d'attention relevés sans modification du lab :

- Les labs 10 et 11 ont exactement le même défaut de frontmatter Mermaid (trois titres dans le lab 10, deux dans le lab 11). Ils n'ont pas été modifiés ici, la consigne limite la branche aux fichiers du lab 3 ; le point est signalé dans la pull request.

## Rejeu du 8 décembre 2026

Rejeu intégral sur `clt-0` et `srv-0` (parties 1 à 5, Extra-1 et Extra-2, puis Cleanup). Toutes les commandes et sorties attendues sont conformes (`crd=10`, 4 pods Traefik, 5 traces `k8s-gateway`, attributs `k8s.*` sur `k8s-agent`, 4 lignes de `stats` à 10 dans VictoriaLogs, deux namespaces dans les traces, `deployment.environment.name=lab3`, ressource `OpenTelemetryCollector` `otelcol-cr` et ses trois Services, puis suppression du cluster et de la stack Compose sur `srv-0`).

Simplifications et corrections appliquées à la suite de ce rejeu :

- **Remplacement de `kubectl get endpoints` par `kubectl get endpointslice`** (partie 5) : sur Kubernetes 1.37, `kubectl get endpoints` affiche un avertissement de dépréciation (`v1 Endpoints is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice`). La commande utilise désormais `kubectl get endpointslice` avec le sélecteur `-l kubernetes.io/service-name=operator-opentelemetry-operator-webhook` et un `jsonpath` sur `conditions.ready` : une adresse peut figurer dans un EndpointSlice sans que le endpoint soit prêt, et la colonne `ENDPOINTS` seule ne permet pas de le distinguer.
- **Temporisations `sleep 5` et retrait du bloc de dépannage `jq: error`** (parties 2, 3, 4 et 5) : l'ajout de `sleep 5` avant les requêtes `jaeger` et `vlogs` laisse au processor `batch` le temps d'exporter le premier lot et rend caduc le bloc de dépannage de 24 lignes en partie 2 ainsi que la fausse « mauvaise commande » `vlogs` en partie 4.
- **Conformité des encarts et titres `Extra-N`** : remplacement de `> [!IMPORTANT]` (contenant un bloc de code) par `> [!TIP]` sans bloc de code, du paragraphe en gras `**Rappel**` par `> [!NOTE]`, et renommage des sous-parties `Extra` en `Extra-1` et `Extra-2` avec leurs liens dans `# Contenu`.
- **Retrait des répétitions** : suppression des trois rappels redondants de la distinction `Gateway` Kubernetes / **gateway** OpenTelemetry (déjà posée dans `Environnement`), des digressions hors sujet sur `apiVersion: kind.x-k8s.io/v1alpha4`, sur l'historique d'Ingress NGINX et sur le préfixe KinD, ainsi que des répétitions de fin de parties 4 et 5.
- **Répertoire de travail** : la section « Comprendre `INGRESS_HOST` » précise désormais de se placer dans `~/lab03` avant `source helpers.sh`, et le bloc de commandes commence par `cd ~/lab03`. Le fichier emploie un chemin relatif, alors qu'un nouvel onglet de terminal s'ouvre dans `/root`. Les deux autres rappels du lab conservent le chemin absolu `source ~/lab03/helpers.sh`.

## Points d'attention

- Gateway API : le mot « gateway » désigne deux choses dans le lab. Le lab distingue explicitement la `Gateway` de Kubernetes (trafic web) de la gateway OpenTelemetry (télémétrie). Cette distinction est une remarque de revue, à ne pas perdre.
- Traefik met quelques secondes à voir une `HTTPRoute` : la première requête peut répondre `no available server`. Le lab le signale.
- Fluent Bit collecte tous les pods par défaut, y compris lui-même : ses propres lignes étaient relues en boucle et noyaient les messages des applications. L'input `tail` du lab est donc restreint à `*_application-*_*.log`, et le texte explique pourquoi. Ne pas retirer cette restriction sans vérifier le résultat.
- Fluent Bit : `modify` ne sait renommer que des clés de premier niveau. D'où le filtre `nest` (`Operation lift`, `Nested_under kubernetes`) avant les `Rename` ; sans lui, les clés restent imbriquées et les requêtes LogsQL du lab ne trouvent rien.
- Fluent Bit : `logs_body_key log` place la ligne applicative dans le corps OTLP, et `logs_body_key_attributes true` est indispensable pour que les autres champs deviennent des attributs.
- Fluent Bit : l'input `tail` du chart ne relit pas le passé. Les lignes de démarrage des pods ne sont pas collectées, et `k8s.pod.name` change à chaque redémarrage.
- Les métadonnées du filtre `kubernetes` autres que les quatre renommées restent visibles, préfixées par `kubernetes.` : c'est normal, et dit dans le lab.
- VictoriaLogs n'affiche aucune étiquette de flux avec cette chaîne : le panneau « Stream fields » de vmui est vide, et `_stream` vaut `{}`. Les champs `k8s.*` sont des attributs d'enregistrement, ne pas les présenter comme des étiquettes.
- `severity_text` vaut `Unspecified` : Fluent Bit n'analyse pas le niveau de sévérité d'une ligne de texte. La requête sur `ERROR` du lab ne renvoie rien, et le texte l'explique.
- Les variables `OTEL_*` injectées contiennent des variables vides, remplies par Kubernetes (`fieldRef`), et des `$(...)` dans `OTEL_RESOURCE_ATTRIBUTES`, remplacés au démarrage : `service.instance.id` devient par exemple `application-a.frontend-755c565478-h8dnl.frontend`.
- `docker compose ls` affiche l'en-tête de ses colonnes même sans projet : le lab parle d'absence de projet, pas d'absence de ligne.
- Traefik tourne en DaemonSet avec `hostPort: 80` : toute mise à jour du chart peut bloquer, le nouveau pod du control-plane ne pouvant prendre le port tant que l'ancien le détient. Si cela arrive, supprimer les pods (`kubectl -n traefik delete pods --all`).
- L'agent se planifie sur les workers seulement (le control-plane garde sa taint). Les applications de démonstration sont donc toujours colocalisées avec un agent, condition nécessaire avec `internalTrafficPolicy: Local`.
- Le cluster s'appelle toujours `cluster` et `config/cluster/cluster-create.sh` supprime le précédent avant de le recréer : règle consignée dans `CONVENTIONS.md`, pas réexpliquée dans le lab.
- Le chart de l'operator contient deux pods de test avec `busybox:latest` : ne pas lancer `helm test`.
- Les valeurs du chart du collector sont validées pour la version 0.179.1, dont l'image par défaut est la 0.163.2.
- L'authentification des backends est absente : c'est assumé pour la démonstration, et dit dans le lab.

## Pour la discussion

- Gateway et agent répondent à deux besoins différents : la gateway centralise les traitements coûteux et l'export vers plusieurs backends, l'agent reste proche des applications pour enrichir avec les métadonnées locales.
- Fluent Bit ou le receiver `file_log` du collector : les deux lisent les fichiers des nœuds. Fluent Bit est souvent déjà là et parle OTLP ; le receiver évite un second agent mais reste plus jeune. Le lab tranche pour Fluent Bit et le justifie.
- Helm ou ressource `OpenTelemetryCollector` en GitOps : le lab donne les deux arguments (couche supprimée avec la ressource, indépendance vis-à-vis de l'operator avec le chart), sans trancher à la place des participants.
- L'injection par l'operator ne touche pas l'image de l'application : c'est ce qui la distingue d'une instrumentation par le SDK.
