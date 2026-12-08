# Lab 5 - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| 1. La pile et le parcours d'un message | 30 min |
| 2. Auto-instrumenter messenger | 25 min |
| 3. Nommer le service et lire le waterfall | 20 min |
| 4. Instrumenter notifier | 25 min |
| 5. Nginx devant l'application | 25 min |
| 6. Données applicatives et masquage | 20 min |
| Cleanup + Extra | 15 min |

Total indicatif : environ 2 h 40. La partie 1 inclut l'installation de Node.js via `asdf` et le build de l'infrastructure Docker.

## Architecture du lab

Le lab se déroule intégralement sur la machine cliente `clt-N` :
- L'infrastructure Docker Compose comprend Nginx (`ingress`, port 8080), RabbitMQ (port 5672/15672), deux bases PostgreSQL (`messenger-db` sur 5432, `notifier-db` sur 5433) et Jaeger (ports 16686, 4317, 4318).
- Les deux microservices Node.js (`messenger` sur le port 4000 et `notifier` sur le port 5000) sont exécutés nativement sur l'hôte avec Node.js 22.23.5 géré par `asdf`.
- À la partie 6, un **collector** éphémère est déployé dans le réseau Docker sur le port 4319 pour filtrer et masquer les données sensibles avant envoi vers Jaeger.

## Rejeu du 23 novembre 2026 (clt-0)

Le rejeu complet a été validé sur `clt-0` :
- **Partie 1** : installation d'`asdf` et de Node.js 22.23.5, clone des 3 dépôts (`messenger`, `notifier`, `platform`), lancement de la stack Compose, initialisation des deux bases PostgreSQL (`npm run refresh-db`), démarrage des deux services. La création de conversation et l'envoi de message fonctionnent à travers Nginx.
- **Partie 2** : installation des paquets `@opentelemetry/*` dans `messenger`, création de `tracing.mjs`, démarrage avec `--import ./tracing.mjs`. Le service `messenger` s'enregistre dans Jaeger et émet une trace par requête HTTP.
- **Partie 3** : enrichissement de la ressource (`deployment.environment.name: "lab5"`, `lab.id: "0"`). Inspection des attributs standardisés et des spans internes Express et PostgreSQL.
- **Partie 4** : auto-instrumentation de `notifier` (consommateur RabbitMQ). Envoi d'un message : une trace unique distribuée de 11 spans traverse `messenger`, RabbitMQ et `notifier`.
- **Partie 5** : mise à jour du Dockerfile Nginx avec `nginx:1.30.7-otel` et chargement du module `ngx_otel_module.so`. Envoi d'un message : trace complète de 12 spans commençant par le span racine Nginx (`messenger-lb`), relié au messenger puis au notifier.
- **Partie 6** : ajout du middleware `request-logger.mjs` capturant le corps JSON dans un événement `request.body`. Premier envoi : le numéro de téléphone apparaît en clair dans Jaeger. Déploiement du **collector** sur le port 4319 avec le processor `transform/redact` (expression régulière masquant les numéros). Deuxième envoi : le numéro est remplacé par `[numero masque]`.
- **Cleanup** : arrêt des processus Node.js, suppression du conteneur `otelcol` et de la stack Compose avec suppression des volumes. Tous les ports sont vérifiés libres.

## Points d'attention

- **Compatibilité RabbitMQ 4 et amqplib** : RabbitMQ 4 exige une taille minimale de trame AMQP (`frame_max`) de 8192 octets. La version `amqplib@0.10.9` résout ce point par rapport aux versions plus anciennes.
- **Port 4319 pour le collector de masquage** : le **collector** de la partie 6 écoute sur le port 4319 pour ne pas entrer en conflit avec le port OTLP 4318 déjà utilisé par Jaeger sur `clt-N`.
- **Gestion des processus en arrière-plan** : en séance, les participants utilisent plusieurs onglets du terminal web ou des fenêtres tmux pour suivre les logs de `messenger` et `notifier`.
- **Version d'asdf** : rester sur la branche `v0.15.0`. La branche `v0.16.x` conserve l'ancien `asdf.sh` et un binaire intermédiaire, si bien que chaque appel à `node` ou `npm` imprime un avertissement de migration d'une vingtaine de lignes, qui rend les sorties du lab illisibles.
- **Attributs HTTP** : les conventions `http.*` se lisent sur le span serveur (`POST /conversations/:conversationId/messages`), pas sur les spans Express (`router - ...`, `middleware - ...`), qui portent `express.name` et `express.type`.
- **Requête de la partie 3** : utiliser une requête qui envoie un message. `GET /health` ne traverse aucune requête PostgreSQL et ne montre donc pas les spans `pg.*`.

## Rejeu du 24 novembre 2026 (clt-0)

Second rejeu complet sur une machine reconstruite par cloud-init, sans cluster KinD résiduel après suppression préalable (`kind delete cluster --name cluster`, qui libère le port 8080).

- **Partie 1** : `asdf` en `v0.15.0`, Node.js 22.23.5 et npm 10.9.9 conformes. Dépôts clonés aux commits épinglés (`d20437a`, `0c27d64`, `56aa89e`), les deux `.tool-versions` demandant bien 19.3.0 avant le `asdf local`. `docker compose ps` affiche les cinq conteneurs, `amqplib` passe en 0.10.9, les deux bases s'initialisent, les deux services écoutent sur 4000 et 5000, et les deux requêtes `curl` renvoient les réponses attendues.
- **Partie 2** : le service `messenger` apparaît dans Jaeger avec une trace par requête.
- **Partie 3** : ressource enrichie (`service.name`, `deployment.environment.name=lab5`, `lab.id=0`). Spans observés : `middleware - query`, `middleware - corsMiddleware`, `middleware - jsonParser`, `router - /conversations`, `pg-pool.connect`, `pg.query:SELECT messenger_dev`, `publish <default>`.
- **Partie 4** : la trace `f4065dd830a247fc` porte `messenger : publish <default>` et `notifier : chat_queue process`. La propagation par en-têtes AMQP est confirmée.
- **Partie 5** : image `nginx:1.30.7-otel` récupérée, module chargé. La trace `aa741ae4cca08afe` porte les trois services `messenger-lb`, `messenger` et `notifier`.
- **Partie 6** : l'événement `request.body` apparaît avec `0612345678` en clair, puis `[numero masque]` après passage par le **collector** sur 4319. Les deux événements coexistent dans Jaeger.
- **Cleanup** : `docker rm -f otelcol` puis `docker compose down -v`, plus aucun conteneur du lab.

Constats de ce rejeu, corrigés dans l'énoncé : l'avertissement `asdf` en `v0.16.7`, la note de la partie 2 qui affirmait que RabbitMQ n'était pas instrumenté, l'attribution erronée des attributs `http.*` aux spans Express, l'emploi de `GET /health` à la partie 3 alors que la trace décrite contient des spans PostgreSQL, et la mention d'un `~/lab05` réutilisé au lab 7, qui ne le référence pas.

## Rejeu du 5 décembre 2026 (clt-0)

Troisième rejeu complet, sur `clt-0` reconstruite le matin même par Terraform Cloud. Parcours intégral : asdf v0.15.0 et Node.js 22.23.5, clone des trois dépôts aux commits épinglés, stack Compose, initialisation des deux bases, les deux services natifs, auto-instrumentation de messenger et notifier, ressource enrichie, Nginx avec module OTel, span event `request.body` et masquage par le **collector** sur 4319, puis cleanup.

Résultats conformes au texte : conversation et message d'index 1 créés, les deux services écoutent sur 4000 et 5000, `amqplib` 0.10.9, le service `messenger` puis `notifier` apparaissent dans Jaeger, la trace `9d98e44d57b55431` porte les deux services, les spans Express et PostgreSQL sont présents (`middleware - query`, `router - /conversations`, `pg.query:SELECT messenger_dev`, `publish <default>`), `lab.id=0` est dans la ressource, la trace `010b094c43158f3d` porte `messenger-lb`, `messenger` et `notifier`, et les deux événements `request.body` coexistent (un en clair, un avec `[numero masque]`). Cleanup : plus aucun conteneur, tous les ports libres.

Corrections apportées à la suite de ce rejeu :

- **Formulation sur le module Nginx** : l'énoncé disait que l'image `nginx:1.30.7-otel` « embarque directement le module », ce qui laissait croire qu'il était actif sans la ligne `RUN sed -i "1i load_module ..."`. L'image fournit le fichier `.so` mais ne le charge pas. Le texte le précise et rappelle que charger le module ne suffit pas : `otel_trace on` et `otel_trace_context propagate` sont nécessaires pour créer le span et propager le contexte. Un encart distingue les deux contextes : `load_module` dans le contexte principal avant le bloc `http`, les directives `otel_*` dans le bloc `http` via l'inclusion de `/etc/nginx/conf.d/`. L'encart explique aussi ce qui se passe sans la directive (`unknown directive "otel_exporter"`).
- **Clarification du span event** : `span.addEvent("request.body", ...)` crée un événement de span, dont `http.request.body` est un attribut de l'événement, pas du span. Un encart le dit et relie ce point au `context: spanevent` du processor de masquage, ainsi qu'à l'absence de pipeline `logs` dans ce lab (contrairement au lab 3).

Vérifications complémentaires faites pendant le rejeu, sans modification de l'énoncé :

- L'image `nginx:1.30.7-otel` contient bien `/etc/nginx/modules/ngx_otel_module.so` (lien vers `/usr/lib/nginx/modules`) et son `nginx.conf` d'origine ne contient aucun `load_module`. `nginx -t` échoue sans la directive sur `unknown directive "otel_exporter"`, réussit avec la directive en ligne 1, et échoue si on la place dans le bloc `http` (`not allowed here`) ou en fin de fichier (`specified too late`).
- `fuser` est bien installé (`psmisc`) : la commande `fuser -k 4000/tcp` de la partie 6 fonctionne.
- Le service `jaeger` apparaît aussi dans `/api/v3/services`, comme au lab 3 : Jaeger 2.x s'auto-instrumente. Les énoncés parlent de services qui « apparaissent » ou que la liste « contient », sans affirmer qu'ils sont seuls.
- Le diagramme Mermaid unique du lab a un frontmatter valide et rend correctement (`js-yaml` et `mermaid-cli` 11.4.2).

## Rejeu du 8 décembre 2026 (clt-0)

Quatrième rejeu complet sur `clt-0` (parties 1 à 6 et Cleanup). Toutes les commandes et sorties attendues sont conformes : conversation et message d'index 1 en partie 1, service `messenger` en partie 2, ressource enrichie en partie 3, trace commune `f9f3088b52ce2250` entre `messenger` et `notifier` en partie 4, trace complète `1ff787b44d291731` incluant `messenger-lb`, `messenger` et `notifier` en partie 5, et les deux événements `request.body` (`0612345678` puis `[numero masque]`) en partie 6, puis Cleanup complet.

Simplifications et corrections appliquées à la suite de ce rejeu :

- **Commande `curl` en partie 2 et temporisations `sleep 6` / `sleep 8`** (parties 2, 4, 5 et 6) : la partie 2 fournit désormais directement la commande `curl` d'envoi de message ; les parties 4 et 5 incluent un `sleep 6` avant l'interrogation de l'API v3 de Jaeger (délai de 5 s du `BatchSpanProcessor`), et la partie 6 un `sleep 8` (cumul du `BatchSpanProcessor` de 5 s et du processor `batch` de 2 s du **collector**).
- **Schéma Mermaid de la partie 1** : retrait des balises HTML `<i>` et ajout de la palette de couleurs (`classDef`) cohérente avec les autres labs.
- **Retrait des répétitions et encarts redondants** : suppression des deux encarts en partie 1 qui répétaient la version minimale de Node.js (déjà dans `Environnement`) et l'ordre de résolution de `.tool-versions` (déjà expliqué juste avant `asdf local`), des deux encarts de dépannage inter-labs sur le port 8080/4317, de l'encart de fin de partie 1 qui répétait le rôle de Nginx, de l'encart de la partie 2 qui anticipait l'explication `amqplib` de la partie 4, des deux encarts de la partie 3 (`GET /health` vestigial et `LAB_ID`), de l'encart doublon sur `otel_trace_context propagate` en fin de partie 5, et fusion de la remise à `4318` dans le bloc du Cleanup.
