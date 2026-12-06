# Lab 6 - Notes pour l'animateur

## Minutage indicatif

| Partie | Durée |
|---|---|
| 1. Applications de départ et backends | 15 min |
| 2. Java | 25 min |
| 3. Python | 20 min |
| 4. .NET | 25 min |
| 5. PHP | 30 min |
| 6. Trace multi-langages et comparaison | 20 min |
| Cleanup + Extra | 15 min |

Total indicatif : environ 2 h 30. La partie 5 (PHP) prend un peu plus de temps car l'extension PECL est compilée sur place.

## Architecture du lab

Le lab fait dialoguer deux machines :
- `clt-N` héberge le **collector** OpenTelemetry et le backend Jaeger (stack Docker Compose).
- `srv-N` héberge les quatre runtimes applicatifs natifs (Java, Python, .NET, PHP) et leurs **agents** d'auto-instrumentation respectifs.

Le lab se déroule dans deux onglets de terminal web : l'onglet `clt-N` pour les backends et les requêtes, l'onglet `srv-N` pour les quatre runtimes et leurs **agents**. Les variables `LAB_ID`, `CLT_HOST` et `SRV_HOST` sont définies dans les deux, et le dépôt est cloné sur les deux machines : aucune commande SSH ni copie SCP n'est nécessaire. Chaque bloc de commandes de l'énoncé porte un commentaire `# Onglet clt-N` ou `# Onglet srv-N`.

## Rejeux du 22 et du 23 novembre 2026 (clt-0 et srv-0)

Le rejeu complet a été déroulé depuis `clt-0` en pilotant `srv-0`, et confirmé le 23 novembre 2026 sur les machines reconstruites :

- **Partie 1 (Backends)** : stack Compose lancée sur `clt-0` (ports 16686 et 4318), copie des sources sur `srv-0:~/lab06`.
- **Partie 2 (Java)** : installation d'OpenJDK 21, téléchargement de l'**agent** Java 2.34.0, compilation de `checkout.java`, démarrage en arrière-plan avec `setsid nohup java -javaagent:...`. Premier appel : `checkout` répond `{"orders":"1 mug","inventory":{"error":"ConnectException"}}` car le service suivant n'est pas encore en ligne. Jaeger enregistre `checkout`.
- **Partie 3 (Python)** : création du venv Python, installation de Flask, requests et OpenTelemetry, exécution de `opentelemetry-bootstrap`, démarrage avec `opentelemetry-instrument`. Deuxième appel : réponse `{"orders":"1 mug","inventory":{"sku":"1 mug","price":{"error":"ConnectionError"}}}` car .NET n'est pas encore démarré. Jaeger enregistre `inventory`.
- **Partie 4 (.NET)** : installation du SDK .NET 10, compilation de `pricing`, extraction de l'auto-instrumentation .NET 1.20.0, démarrage avec `instrument.sh`. Troisième appel : `HttpRequestException` sur l'appel PHP. Jaeger enregistre `pricing`.
- **Partie 5 (PHP)** : installation de PHP 8.3-cli et des outils de compilation, installation PECL de l'extension `opentelemetry-1.1.0`, `composer install` dans `shipping`, démarrage du serveur intégré. Quatrième appel : la chaîne complète répond avec succès (`carrier: colissimo`, `eta_days: 2`). Les cinq services (`checkout`, `inventory`, `pricing`, `shipping`, `jaeger`) sont présents dans Jaeger.
- **Partie 6 (Traces multi-langages)** : 5 requêtes envoyées, extraction des spans de la trace (les 4 spans serveur, les spans client dédoublonnés sous `3 GET`, et le span interne `{closure}` de Slim). Comparaison des attributs de ressource confirmant l'homogénéité du modèle sémantique malgré quatre runtimes et versions de SDK différentes.
- **Cleanup** : arrêt des processus avec `pkill`, purge des paquets sur `srv-0`, arrêt de la stack Compose sur `clt-0`. Tous les ports (8080, 8081, 8082, 8083, 4318, 16686) redeviennent libres.

## Rejeu du 6 décembre 2026 (clt-0 et srv-0)

Troisième rejeu complet, en deux onglets directs (`clt-0` et `srv-0`) sans SSH entre les machines. Parcours intégral : stack Compose, copie locale des sources depuis le clone de `srv-0`, installation et instrumentation des quatre runtimes, cinq requêtes, analyse des spans et des attributs, cleanup des deux machines.

Résultats conformes au texte : les quatre appels en cascade renvoient la réponse complète (`carrier: colissimo`, `eta_days: 2`), les cinq services sont enregistrés dans Jaeger, les types de spans (`1 {closure}`, quatre `2 GET /...`, `3 GET`) et les attributs `telemetry.*` sont ceux de l'énoncé. Cleanup : plus aucun processus applicatif, ports 8080 à 8083, 16686 et 4318 libres.

Corrections apportées à la suite de ce rejeu :

- **Deux onglets au lieu de SSH** : l'énoncé faisait piloter `srv-N` par `ssh $SRV_HOST` et `scp` depuis `clt-N`. Il utilise désormais deux onglets de terminal web, avec un commentaire `# Onglet clt-N` ou `# Onglet srv-N` en tête de chaque bloc et une phrase qui annonce l'onglet. Le `scp` devient un `cp` depuis `/root/opentelemetry-labs` présent sur `srv-N`. Toutes les commandes ont été rejouées telles quelles dans l'onglet correspondant.
- **Point `<sub>7</sub> détaillé** : l'affirmation « une requête produit quatre lignes de log séparées » était inexacte. Le test sans instrumentation montre des volumes très différents : Java n'écrit qu'une ligne au démarrage, Flask une ligne `GET /stock` par requête, ASP.NET Core plusieurs lignes, le serveur PHP trois lignes. Le texte décrit les quatre fichiers `/tmp/*.log`, l'absence d'identifiant commun et l'absence de span dans Jaeger, et un encart explique ce que l'auto-instrumentation apporte.
- **Partie 6, lancement des requêtes détaillé** : le texte « envoyez quelques requêtes vers `srv-N` » ne disait pas comment. Il précise maintenant l'entrée de chaîne (`checkout`, `srv-N:8081`, `GET /order`), donne un `curl` simple puis la boucle de cinq requêtes, et explique la redirection vers `/dev/null`.
- **`config/lab06/inventory.py`** : `jsonify` triait les clés et ajoutait un saut de ligne, ce qui donnait `{"price":...,"sku":...}` au lieu des sorties JSON annoncées. Le service renvoie maintenant un JSON compact avec les clés dans l'ordre (`sku` puis `price`), conforme aux quatre réponses attendues du lab.
- **`config/lab06/shipping/composer.json`** : les contraintes `^1.7`, `^1.2`, `^4.14` laissaient Composer installer 1.19.0, 1.7.0 et 4.16.1, d'où `telemetry.sdk.version=1.19.0` au lieu du `1.17.0` annoncé. Les sept paquets sont épinglés à des versions exactes, le tableau des versions et la sortie attendue sont mis à jour.
- **Cleanup recentré sur l'arrêt des services** : le cleanup désinstallait les paquets `apt` et enchaînait `apt-get autoremove --purge` pour retirer `openjdk-21-jre-headless`. Les dépendances peuvent rester installées : ce sont les processus et les ports qu'il faut libérer. La commande garde `pkill`, le retrait du dossier de travail et de l'extension PHP, et la vérification porte désormais sur les processus **et** les quatre ports applicatifs (8080 à 8083). Vérifié : aucun service, ports libres, outils de base intacts.
- **Sorties intermédiaires corrigées** : le log Python n'affiche pas « inventory listening on 8080 » mais les deux lignes de Flask, que `grep -E 'Serving Flask app|Debug mode'` sélectionne explicitement (Werkzeug écrit d'autres lignes après elles) ; le log Java affiche d'abord les lignes de l'agent, d'où le remplacement de `tail -2` par `grep listening` et un `sleep 10` ; les listes de services Jaeger ne sont pas ordonnées, d'où l'ajout de `| sort` dans les `jq` et des tableaux triés dans les sorties attendues ; `tail -1` suffit pour le serveur PHP au démarrage ; une attente de cinq secondes suit la boucle de requêtes pour laisser les exporteurs OTLP envoyer les spans.

Vérifications complémentaires, sans modification de l'énoncé : `tail -3 /tmp/pricing.log` donne bien les trois lignes ASP.NET Core annoncées ; le test sans instrumentation confirme qu'aucun span n'est émis (les traces visibles dans Jaeger sont celles des requêtes instrumentées précédentes) ; le diagramme Mermaid unique du lab a un frontmatter valide et rend correctement.

## Pièges constatés et corrections appliquées

- **Sorties JSON intermédiaires** : aux parties 2 et 3, le lab indiquait précédemment des sorties partielles erronées (stock complet en partie 2 alors qu'inventory n'était pas démarré, `price: null` en partie 3 au lieu de `price: {"error": "ConnectionError"}`). Les sorties ont été corrigées avec les résultats réels du rejeu.
- **Dédoublonnage dans jq** : la commande `unique` en partie 6 regroupe les trois spans client sous une seule ligne `3 GET`. Le texte a été clarifié pour expliciter ce comportement.
- **Attributs de ressource complets** : le bloc d'attributs de la partie 6 affichait une troncature manuelle (`...`). Il affiche désormais la liste exhaustive des attributs de ressource des 4 services telle qu'extraite de Jaeger.
- **Motif de pkill dans le cleanup** : le binaire Java s'exécute comme `java -javaagent:... checkout` et non `checkout.java`. La commande `pkill -f "[c]heckout.java"` ne tuait donc pas le processus Java, qui continuait d'écouter sur le port 8081. Le motif est corrigé en `[j]ava.*checkout`.
- **Avertissements métriques dans les logs Java** : l'**agent** Java active par défaut l'export de métriques vers `/v1/metrics`. Comme le **collector** du lab n'a qu'un pipeline de traces, il renvoie des codes HTTP 404 sur les requêtes de métriques. Ces avertissements dans `/tmp/checkout.log` sont sans incidence sur les traces et disparaissent dès qu'un pipeline de métriques est configuré (sujet des labs suivants).
