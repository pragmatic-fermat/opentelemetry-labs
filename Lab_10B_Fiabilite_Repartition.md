# Lab 10B : Fiabilité et répartition de la chaîne de **collectors**

Statut : objectifs et contenu de haut niveau (HLD) rédigés, détail à rédiger.

# Objectifs

À la fin du lab, vous saurez :

- répartir les spans d'une même trace vers une seule **gateway** avec l'exporter `loadbalancing` et `routing_key: traceID`, et vérifier ce regroupement par `trace_id` ;
- authentifier le receiver d'une **gateway** avec l'extension `basicauth` côté serveur et côté **agent**, et reconnaître un refus dans les métriques internes et les logs du **collector** ;
- rendre une file (queue) persistante avec l'extension `file_storage`, et vérifier la reprise des lots après un redémarrage de l'**agent** ;
- provoquer la saturation d'une file, lire `otelcol_receiver_refused_spans` et `otelcol_exporter_enqueue_failed_spans`, puis dimensionner `sending_queue` et `memory_limiter` ;
- compléter une distribution construite avec l'OpenTelemetry Collector Builder pour qu'elle exécute la configuration réelle du parc, et en mesurer le coût en taille.

# Contenu

- [Environnement](#environnement)
- [1. Répartir les traces entre deux **gateways**](#1-répartir-les-traces-entre-deux-gateways) : exporter `loadbalancing`, `routing_key: traceID`, contrôle du regroupement par `trace_id`.
- [2. Authentifier le receiver de la **gateway**](#2-authentifier-le-receiver-de-la-gateway) : extension `basicauth` côté serveur et côté client, client sans identité refusé.
- [3. Rendre la file persistante](#3-rendre-la-file-persistante) : extension `file_storage`, `sending_queue.storage`, reprise après redémarrage.
- [4. Provoquer la saturation et dimensionner](#4-provoquer-la-saturation-et-dimensionner) : capacité de la file, débit du générateur, backpressure, correction.
- [5. Reconstruire la distribution pour la configuration réelle](#5-reconstruire-la-distribution-pour-la-configuration-réelle) : manifeste du builder, composants nécessaires, taille du binaire.
- [Cleanup](#cleanup)

# Détail

## Environnement

<sub>1</sub> Ce lab se déroule sur une seule machine, `clt-N`, depuis son terminal web, dans `/root`, où le dépôt des labs est déjà cloné. Il est autonome : il déploiera lui-même sa stack Docker Compose sur `clt-N`, avec un générateur de trafic, un **collector** en **agent**, deux **collectors** en **gateway**, Jaeger et Prometheus. Le dossier `config/lab10b/` fournira, au moment de la rédaction détaillée, la définition complète de cette stack et les configurations de chaque **collector** : le lab ne réutilisera pas la stack du [lab 10](Lab_10_Exploitation.md), et son cleanup remettra la machine dans l'état cloud-init.

Aucun service ni ressource d'un autre lab n'est supposé en place. Le [lab 10](Lab_10_Exploitation.md) est conseillé : il présente les métriques internes, les compteurs de file, la commande de validation et la distribution réduite, qui ne sont pas réexpliqués ici.

<sub>2</sub> Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| Image du **collector** (distribution `otelcol-contrib`) | à vérifier |
| Image de l'OpenTelemetry Collector Builder | à vérifier |
| Jaeger | à vérifier |
| Prometheus | à vérifier |
| Image Python du générateur de trafic | à vérifier |

Les versions sont vérifiées dans les registres et datées au moment de la rédaction détaillée. Les durées par partie sont consignées dans les notes de l'animateur.

## 1. Répartir les traces entre deux **gateways**

<sub>3</sub> À compléter. Points couverts :

- Démarrer la stack fournie et suivre le chemin des traces du générateur jusqu'à Jaeger à travers l'**agent** et les deux **gateways**.
- Configurer l'exporter `loadbalancing` de l'**agent** avec les deux endpoints de **gateway** et `routing_key: traceID`, puis relever la répartition des traces dans les métriques internes de chaque **gateway**.
- Vérifier par `trace_id` que les spans d'une même trace arrivent sur une seule **gateway**, et rapprocher ce regroupement du `decision_wait` du tail sampling vu au [lab 10](Lab_10_Exploitation.md).
- Point de discussion : sans regroupement par trace, les spans se dispersent entre les **gateways** et une décision de tail sampling porte sur une vue partielle.

## 2. Authentifier le receiver de la **gateway**

À compléter. Points couverts :

- Activer l'extension `basicauth` côté serveur sur le receiver OTLP des deux **gateways**, et l'extension `basicauth` côté client sur l'exporter de l'**agent**.
- Envoyer des traces sans identité, puis avec : relever le refus et sa cause dans les logs du **collector** et dans `otelcol_exporter_send_failed_spans`.
- Distinguer l'authentification d'un receiver entre **collectors** de l'authentification d'un exporter vers un backend, déjà configurée au [lab 10](Lab_10_Exploitation.md).

## 3. Rendre la file persistante

<sub>4</sub> À compléter. Points couverts :

- Déclarer l'extension `file_storage` et `sending_queue.storage` sur l'exporter de l'**agent**.
- Arrêter les deux **gateways**, laisser la file se remplir, puis redémarrer l'**agent** : les lots en attente survivent au redémarrage du **collector**.
- Relancer les **gateways** et vérifier dans Jaeger que ces lots sont exportés avec leurs horodatages d'origine, puis comparer avec la file en mémoire du [lab 10](Lab_10_Exploitation.md), où le **collector** restait en fonctionnement.
- Point de discussion : la file persistante conserve les lots en attente, pas les décisions en cours du tail sampling.

## 4. Provoquer la saturation et dimensionner

À compléter. Points couverts :

- Réduire `sending_queue.queue_size` et augmenter le débit du générateur, puis arrêter les **gateways** pour que la file se remplisse plus vite que les nouvelles tentatives.
- Suivre `otelcol_exporter_queue_size`, `otelcol_exporter_queue_capacity`, `otelcol_exporter_enqueue_failed_spans` et `otelcol_receiver_refused_spans`, ainsi que le backpressure à l'entrée du receiver.
- Corriger la capacité, `memory_limiter` et `retry_on_failure`, puis vérifier la reprise et chiffrer les spans perdus.
- Ce point reprend la saturation que la partie 3 du [lab 10](Lab_10_Exploitation.md) laisse volontairement de côté faute de temps en séance.

## 5. Reconstruire la distribution pour la configuration réelle

<sub>5</sub> À compléter. Points couverts :

- Reprendre le manifeste du builder de la partie 8 du [lab 10](Lab_10_Exploitation.md) et y ajouter les composants qu'exige la configuration du parc : connecteur `span_metrics`, processors `tail_sampling`, `filter` et `transform`, exporter `loadbalancing`, extensions `basicauth` et `file_storage`.
- Compiler la distribution avec l'image officielle du builder, mesurer la taille du binaire et la comparer au binaire minimal du [lab 10](Lab_10_Exploitation.md) et à `otelcol-contrib`.
- Valider puis exécuter la configuration du parc avec cette distribution, et constater que la réduction obtenue dépend de la liste exacte des composants employés.
- Point de discussion : une distribution réduite doit suivre l'évolution de la configuration du parc, sinon la commande de validation refuse le premier composant absent.

## Cleanup

À compléter : commandes qui défont ce que le lab a démarré, c'est-à-dire la stack Compose, le volume de la file persistante, les binaires compilés et le dossier de travail sur `clt-N`.
