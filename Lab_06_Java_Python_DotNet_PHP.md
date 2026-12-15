# Lab 6 : Java, Python, .NET et PHP, auto-instrumentation sur Linux

# Objectifs

À la fin du lab, vous saurez :

- activer l'auto-instrumentation d'une application Java avec l'**agent** Java, sans modifier son code ;
- faire de même pour une application Python avec `opentelemetry-instrument` ;
- faire de même pour une application .NET sur Linux ;
- faire de même pour une application PHP, avec l'extension `opentelemetry` et les paquets Composer ;
- régler les quatre uniquement par des variables `OTEL_*` (nom de service, adresse du **collector**, attributs de ressource) ;
- obtenir une trace unique qui traverse les quatre services et comparer ce que chaque **agent** produit.

# Contenu

- [Environnement](#environnement)
- [1. Applications de départ et backends](#1-applications-de-départ-et-backends)
- [2. Java](#2-java)
- [3. Python](#3-python)
- [4. .NET](#4-net)
- [5. PHP](#5-php)
- [6. Trace multi-langages et comparaison](#6-trace-multi-langages-et-comparaison)
- [Cleanup](#cleanup)
- [Extra](#extra)

# Détail

## Environnement

<sub>1</sub> Le lab se déroule sur deux machines :
- `clt-N` héberge le **collector** OpenTelemetry et le backend Jaeger ;
- `srv-N` héberge les quatre applications d'exemple (Java, Python, .NET, PHP) et leurs **agents** d'auto-instrumentation.

Vous disposez de deux onglets de terminal web, l'un ouvert sur `clt-N`, l'autre sur `srv-N`. Chaque bloc de commandes commence par un commentaire qui indique dans quel onglet l'exécuter : `# Onglet clt-N` ou `# Onglet srv-N`. Les commandes sont à copier dans l'onglet correspondant, jamais dans l'autre. Les variables `LAB_ID`, `CLT_HOST` et `SRV_HOST` sont définies dans les deux onglets, et le dépôt des labs est cloné dans `/root/opentelemetry-labs` sur les deux machines : aucune copie réseau ni aucun SSH n'est nécessaire.

<sub>2</sub> Prérequis : aucun lab préalable. Ce lab crée ses propres backends à la partie 1 : une instance Jaeger et un **collector** recevant en OTLP, sur `clt-N`. Les machines sont reconstruites par cloud-init : partez du principe qu'aucun service d'un lab précédent ne tourne encore, et que les ports 16686 et 4318 doivent être libres.

Les quatre applications sont fournies dans le dépôt et recopiées sur `srv-N`. Chacune est volontairement minimale : un endpoint HTTP, un appel au service suivant, aucune bibliothèque OpenTelemetry.

<sub>3</sub> Les quatre applications que vous allez instrumenter sont une adaptation pédagogique de la démonstration officielle OpenTelemetry, l'**OpenTelemetry Demo** (« Astronomy Shop ») : elles reprennent, sous une forme volontairement minimale, des rôles équivalents à ses services polyglottes (commande, inventaire, tarification, expédition) en Java, Python, .NET et PHP, quatre des langages représentés dans la démonstration. Le projet maintient cette démonstration pour illustrer l'instrumentation et l'observabilité dans un système proche du réel. Sa documentation se lit sur [le site opentelemetry.io](https://opentelemetry.io/docs/demo/) et son code source se trouve dans [le dépôt GitHub open-telemetry/opentelemetry-demo](https://github.com/open-telemetry/opentelemetry-demo).

Versions utilisées dans ce lab :

| Composant | Version |
|---|---|
| **agent** Java (`opentelemetry-javaagent`) | 2.34.0 |
| SDK Python (`opentelemetry-distro`) | 0.66b2 |
| Exporter OTLP Python (`opentelemetry-exporter-otlp-proto-http`) | 1.45.2 |
| Flask | 3.1.3 |
| requests | 2.34.2 |
| .NET | 10.0 (runtime ASP.NET Core) |
| Auto-instrumentation .NET | 1.20.0 (supporte .NET 10 et 11, abandonne .NET 8 et 9) |
| Extension PECL `opentelemetry` | 1.1.0 |
| SDK PHP (`open-telemetry/sdk`) | 1.19.0 |
| Exporter OTLP PHP (`open-telemetry/exporter-otlp`) | 1.7.0 |
| Auto-instrumentation Slim (`opentelemetry-auto-slim`) | 1.5.1 |
| Slim (`slim/slim`) | 4.16.1 |
| `slim/psr7` | 1.8.1 |
| Guzzle | 7.17.2 |
| OpenJDK | 21 (paquet `openjdk-21-jdk-headless`) |
| PHP | 8.3 (paquet `php8.3-cli`) |
| Jaeger | 2.23.0 |
| **collector** OpenTelemetry | 0.165.0 |

<sub>4</sub> Le schéma suivant montre la chaîne : une requête entre par le service Java, qui appelle le service Python, qui appelle le service .NET, qui appelle le service PHP. Les quatre **agents** envoient au même **collector**.

```mermaid
---
title: lab 6, chaîne des quatre services
---
flowchart LR
  C([curl]) -->|TCP/8081| J["checkout<br/>Java, agent 2.34.0"]
  J -->|TCP/8080| P["inventory<br/>Python, opentelemetry-instrument"]
  P -->|TCP/8082| D["pricing<br/>.NET, auto-instrumentation 1.20.0"]
  D -->|TCP/8083| S["shipping<br/>PHP, extension opentelemetry"]
  J -.->|OTLP/HTTP 4318| COL[collector]
  P -.->|OTLP/HTTP 4318| COL
  D -.->|OTLP/HTTP 4318| COL
  S -.->|OTLP/HTTP 4318| COL
  COL --> JAE[(Jaeger)]
```

## Ce que ce lab introduit, suppose et laisse

- Introduit : l'auto-instrumentation de quatre runtimes par quatre mécanismes différents (option de démarrage Java, point d'entrée Python, variables d'environnement .NET, extension PHP), la configuration par variables `OTEL_*` seule, et la comparaison des spans et des attributs produits par chaque **agent** sur une même requête.
- Suppose vu : rien, le lab est autonome et crée ses propres backends. La lecture d'une trace aide, et le [lab 1](Lab_01_Socle.md) la fournit.
- Laisse aux suivants : l'écriture de spans manuels et le contexte métier ([lab 7](Lab_07_Instrumentation_Manuelle.md)), la collecte et l'exploitation des logs ([lab 3](Lab_03_Kubernetes.md), [lab 7](Lab_07_Instrumentation_Manuelle.md)), l'audit des conventions et la corrélation des signaux ([lab 10A](Lab_10A_Exploitation.md)), le diagnostic ([lab 11](Lab_11_Diagnostic_Incident.md)).

## 1. Applications de départ et backends

Les backends de ce lab tiennent dans un fichier `compose.yaml` : un Jaeger et un **collector** qui reçoit en OTLP/HTTP.

<sub>5</sub> Dans l'onglet `clt-N`, créez le dossier de travail `~/lab06` et déployez la stack du **collector** et de Jaeger :

```bash
# Onglet clt-N
mkdir -p ~/lab06/otelcol
cd ~/lab06

cat > compose.yaml <<'EOF'
name: lab06

services:
  jaeger:
    image: jaegertracing/jaeger:2.23.0
    ports:
      - "16686:16686"
    restart: unless-stopped

  otelcol:
    image: ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib:0.165.0
    command:
      - --config=/etc/otelcol/receivers.yaml
      - --config=/etc/otelcol/exporters.yaml
      - --config=/etc/otelcol/service.yaml
    volumes:
      - ./otelcol:/etc/otelcol:ro
    ports:
      - "4318:4318"
    depends_on:
      - jaeger
    restart: unless-stopped
EOF

cat > otelcol/receivers.yaml <<'EOF'
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
EOF

cat > otelcol/exporters.yaml <<'EOF'
exporters:
  otlp_http/jaeger:
    endpoint: http://jaeger:4318
EOF

cat > otelcol/service.yaml <<'EOF'
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [otlp_http/jaeger]
EOF

docker compose up -d
docker compose ps --format '{{.Service}} {{.State}}'
```

```text
jaeger running
otelcol running
```

Dans l'onglet `clt-N`, vérifiez que les deux conteneurs locaux répondent :

```bash
# Onglet clt-N
curl -s http://localhost:16686/api/v3/services
curl -s -o /dev/null -w 'collector OTLP : %{http_code}\n' \
  -X POST http://localhost:4318/v1/traces -H 'Content-Type: application/json' -d '{}'
```

```text
{"services":["jaeger"]}
collector OTLP : 200
```

> [!NOTE]
>
> Ce lab n'utilise que le signal traces, et sans processor : la configuration du **collector** tient en trois fichiers. Le [lab 1](Lab_01_Socle.md) détaille les quatre sections, les processors et le fan-out ; ce lab reprend la même logique en version minimale.

> [!NOTE]
>
> Si l'API renvoie `{"services":[]}` tout de suite après le démarrage, attendez quelques secondes et réinterrogez : Jaeger enregistre le service `jaeger` lui-même une fois sa télémétrie interne démarrée.

<sub>6</sub> Dans l'onglet `srv-N`, préparez le dossier `~/lab06` et recopiez-y les quatre applications depuis le clone local du dépôt :

```bash
# Onglet srv-N
mkdir -p ~/lab06
cp -r ~/opentelemetry-labs/config/lab06/. ~/lab06/
ls ~/lab06
```

```text
checkout.java  inventory.py  pricing  shipping
```

`pricing` est un projet .NET (`pricing.csproj` et `Program.cs`), compilé à la partie 4.

<sub>7</sub> Les quatre applications s'appellent en cascade. Voici leur comportement, pour comprendre les traces que vous verrez ensuite :

- `checkout` (Java, `TCP/8081`) répond à `GET /order` et appelle `inventory` ;
- `inventory` (Python, `TCP/8080`) répond à `GET /stock` et appelle `pricing` ;
- `pricing` (.NET, `TCP/8082`) répond à `GET /price` et appelle `shipping` ;
- `shipping` (PHP, `TCP/8083`) répond à `GET /ship` et ne dépend de rien.

Sans instrumentation, si l'on démarre les quatre services tels quels, une requête `GET /order` traverse la cascade et remonte une réponse JSON complète, mais elle ne laisse que des journaux dispersés et aucune trace. Chaque service écrit dans son propre fichier sur `srv-N` (`/tmp/checkout.log`, `/tmp/inventory.log`, `/tmp/pricing.log`, `/tmp/shipping.log`), avec un format et une verbosité qui lui sont propres : le serveur Java ne journalise qu'une ligne au démarrage et rien par requête, Flask écrit une ligne `GET /stock` par requête, ASP.NET Core produit plusieurs lignes d'information, et le serveur intégré de PHP trois lignes par requête (`Accepted`, le code de retour, `Closing`).

> [!NOTE]
>
> Ces lignes n'ont aucun identifiant commun : aucun `trace_id` ni `span_id` ne relie la ligne de `inventory` à celle de `pricing`, et rien n'indique qu'elles appartiennent à la même requête. On ne peut donc ni reconstituer l'ordre des appels, ni mesurer la durée de chacun, ni repérer le service qui a échoué. Dans Jaeger, `/api/v3/services` ne contient que `jaeger` et aucune trace n'apparaît : aucun des quatre services n'a émis de span. C'est précisément ce que l'auto-instrumentation des parties 2 à 5 ajoute, sans toucher au code des applications, et ce que la partie 6 donnera à lire sous forme de trace unique.

## 2. Java

<sub>8</sub> Dans l'onglet `srv-N`, installez le JRE OpenJDK 21 et téléchargez l'**agent** Java :

```bash
# Onglet srv-N
apt-get update -qq && apt-get install -y -qq openjdk-21-jdk-headless
mkdir -p ~/lab06/java && cd ~/lab06/java
curl -fsSL -o opentelemetry-javaagent.jar \
  https://github.com/open-telemetry/opentelemetry-java-instrumentation/releases/download/v2.34.0/opentelemetry-javaagent.jar
java -version 2>&1 | head -1
```

```text
openjdk version "21.0.x"
```

L'**agent** Java se fixe à la machine virtuelle au démarrage, par l'option `-javaagent`. Aucune ligne de code ne change. Dans l'onglet `srv-N`, compilez le service `checkout` :

```bash
# Onglet srv-N
cd ~/lab06 && javac checkout.java && ls checkout.class
```

```text
checkout.class
```

<sub>9</sub> Toujours dans l'onglet `srv-N`, démarrez le service `checkout` en lui attachant l'**agent** Java et en configurant l'export OTLP vers le **collector** sur `clt-N` (`http://$CLT_HOST:4318`) :

```bash
# Onglet srv-N
cd ~/lab06
OTEL_SERVICE_NAME=checkout \
OTEL_EXPORTER_OTLP_ENDPOINT=http://$CLT_HOST:4318 \
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=lab6,lab.id=$LAB_ID \
setsid nohup java -javaagent:./java/opentelemetry-javaagent.jar -cp . checkout \
  > /tmp/checkout.log 2>&1 < /dev/null &
sleep 10
grep listening /tmp/checkout.log
```

```text
checkout listening on 8081
```

> [!NOTE]
>
> Cette commande est longue : décomposée, elle devient lisible. Les variables `OTEL_*` écrites avant `java` configurent l'**agent** par l'environnement du programme, sans une ligne de code : c'est la configuration par variables standard d'OpenTelemetry, employée de la même façon pour les quatre langages du lab. Le programme est ensuite lancé avec `java`, l'option `-javaagent:...` demandant à la machine virtuelle d'installer l'**agent** avant tout le reste, `-cp .` indiquant où trouver le programme compilé et `checkout` le nom du programme à exécuter.
>
> Deux détails de Java expliquent la forme de cette commande. D'une part, les options `-javaagent` et `-cp` doivent précéder le nom du programme, quel que soit leur ordre entre elles : l'**agent** s'installe au démarrage de la machine virtuelle, avant que les classes ne soient chargées. D'autre part, le mode plus court `java checkout.java`, qui compile puis exécute le fichier à la volée, fait intervenir l'outillage de compilation du JDK dans le même process ; l'**agent** détecte ce cas et refuse de s'installer avec le message `JDK tool detected, agent will not be started`. C'est la raison du `javac` de l'étape précédente, qui produit le fichier compilé exécuté ici.
>
> La fin de la commande ne concerne pas Java. Le service est lancé en arrière-plan pour que vous puissiez continuer le lab pendant qu'il tourne : `> /tmp/checkout.log` redirige ses messages vers un fichier, `2>&1` y ajoute les messages d'erreur, et le `&` final rend la main immédiatement. `< /dev/null` lui évite d'attendre une saisie au clavier qui ne viendra jamais. `setsid` donne à ce service sa propre session, indépendante de l'onglet du terminal qui l'a lancé : un service démarré avec `nohup` seul peut être tué à la fermeture de l'onglet. Les quatre lancements de ce lab suivent ce même schéma.
>
> Une fois installé, l'**agent** instrumente seul les bibliothèques standard et les clients HTTP du programme, sans une ligne de code : c'est ce qui produit le span client vers `inventory` à la requête suivante.

Dans l'onglet `clt-N`, envoyez une requête HTTP vers `checkout` sur `srv-N` (port 8081), puis vérifiez dans Jaeger (local sur `clt-N`) que le service s'est enregistré :

```bash
# Onglet clt-N
curl -s http://$SRV_HOST:8081/order
sleep 5
curl -s "http://localhost:16686/api/v3/services" | jq -c '.services | sort'
```

```text
{"orders":"1 mug","inventory":{"error":"ConnectException"}}
["checkout","jaeger"]
```

<sub>10</sub> Le service `checkout` est enregistré dans Jaeger. Sa trace contient pour l'instant deux spans : le span serveur de la requête et le span client vers `inventory`. Ce dernier échoue avec `ConnectException` car le service Python n'est pas encore démarré.

## 3. Python

Dans l'onglet `srv-N`, installez l'environnement virtuel Python et les paquets OpenTelemetry :

```bash
# Onglet srv-N
apt-get install -y -qq python3-venv
python3 -m venv ~/lab06/venv
~/lab06/venv/bin/pip -q install \
  flask==3.1.3 requests==2.34.2 \
  opentelemetry-distro==0.66b2 \
  opentelemetry-exporter-otlp-proto-http==1.45.2
~/lab06/venv/bin/opentelemetry-bootstrap -a install 2>&1 | tail -3
```

<sub>11</sub> `opentelemetry-bootstrap -a install` installe les instrumentations correspondant aux bibliothèques présentes, ici `flask` et `requests`.

Dans l'onglet `srv-N`, démarrez le service Python `inventory` avec la commande `opentelemetry-instrument`, en configurant l'export OTLP vers le **collector** sur `clt-N` :

```bash
# Onglet srv-N
cd ~/lab06
OTEL_SERVICE_NAME=inventory \
OTEL_EXPORTER_OTLP_ENDPOINT=http://$CLT_HOST:4318 \
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=lab6,lab.id=$LAB_ID \
setsid nohup ~/lab06/venv/bin/opentelemetry-instrument \
  ~/lab06/venv/bin/python inventory.py > /tmp/inventory.log 2>&1 < /dev/null &
sleep 6
grep -E 'Serving Flask app|Debug mode' /tmp/inventory.log
```

```text
 * Serving Flask app 'inventory'
 * Debug mode: off
```

> [!NOTE]
>
> En Python, il n'y a pas d'option de JVM ni de variable `NODE_OPTIONS`. L'**agent** est un point d'entrée : `opentelemetry-instrument` remplace `python` et pose les hooks avant l'import de l'application. Flask n'affiche pas de message « listening » : les deux lignes ci-dessus signalent que le serveur est prêt, et le port se vérifie par un appel depuis l'onglet `clt-N`.

<sub>12</sub> Dans l'onglet `clt-N`, sollicitez à nouveau l'entrée de la chaîne (`checkout` sur `srv-N:8081`) et vérifiez dans Jaeger que `inventory` apparaît :

```bash
# Onglet clt-N
curl -s http://$SRV_HOST:8081/order
sleep 5
curl -s "http://localhost:16686/api/v3/services" | jq -c '.services | sort'
```

```json
{"orders":"1 mug","inventory":{"sku":"1 mug","price":{"error":"ConnectionError"}}}
["checkout","inventory","jaeger"]
```

`inventory` apparaît désormais dans Jaeger. L'appel vers `pricing` échoue avec `ConnectionError` car le service .NET n'est pas encore lancé.

## 4. .NET

<sub>13</sub> Dans l'onglet `srv-N`, installez le SDK .NET 10 et compilez le service `pricing` :

```bash
# Onglet srv-N
curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh
bash /tmp/dotnet-install.sh --channel 10.0 --install-dir /usr/share/dotnet
ln -sf /usr/share/dotnet/dotnet /usr/local/bin/dotnet
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
cp -r ~/opentelemetry-labs/config/lab06/. ~/lab06/
cd ~/lab06/pricing && dotnet publish -c Release -o out 2>&1 | tail -3
ls ~/lab06/pricing/out/pricing.dll
```

```text
/root/lab06/pricing/out/pricing.dll
```

L'auto-instrumentation .NET n'est pas un paquet applicatif : c'est un ensemble de bibliothèques natives chargées par le profileur CLR, plus un script qui exporte les variables nécessaires. Dans l'onglet `srv-N`, téléchargez et extrayez le paquet d'auto-instrumentation :

```bash
# Onglet srv-N
apt-get install -y -qq unzip
mkdir -p ~/lab06/dotnet && cd ~/lab06/dotnet
curl -fsSL -o oi.tar.gz \
  https://github.com/open-telemetry/opentelemetry-dotnet-instrumentation/releases/download/v1.20.0/opentelemetry-dotnet-instrumentation-linux-glibc-x64.zip
unzip -q oi.tar.gz && ls
```

```text
LICENSE  OpenTelemetry.AutoInstrumentation.Native.so  instrument.sh  linux-x64  net  ...
```

> [!NOTE]
>
> L'auto-instrumentation 1.20.0 supporte .NET 10 et 11. C'est pourquoi le service cible `net10.0`. Avec une version plus ancienne de l'auto-instrumentation, l'application ne démarrerait pas ou resterait sans spans.

<sub>14</sub> Dans l'onglet `srv-N`, démarrez le service .NET `pricing` au moyen du script `instrument.sh`, en configurant l'export OTLP vers le **collector** sur `clt-N` :

```bash
# Onglet srv-N
cd ~/lab06
OTEL_SERVICE_NAME=pricing \
OTEL_EXPORTER_OTLP_ENDPOINT=http://$CLT_HOST:4318 \
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=lab6,lab.id=$LAB_ID \
OTEL_DOTNET_AUTO_HOME=/root/lab06/dotnet \
setsid nohup sh /root/lab06/dotnet/instrument.sh dotnet /root/lab06/pricing/out/pricing.dll \
  > /tmp/pricing.log 2>&1 < /dev/null &
sleep 8
tail -3 /tmp/pricing.log
```

```text
      Hosting environment: Production
info: Microsoft.Hosting.Lifetime[0]
      Content root path: /root/lab06
```

> [!NOTE]
>
> Contrairement aux trois autres services, le service .NET n'affiche pas de message de démarrage explicite : les lignes ci-dessus, écrites par ASP.NET Core, signalent qu'il est prêt. Le port se vérifie par un appel depuis l'onglet `clt-N` : `curl -s http://$SRV_HOST:8082/price`.

> [!NOTE]
>
> Sur .NET, l'activation passe par le profileur CLR (`CORECLR_ENABLE_PROFILING`, `CORECLR_PROFILER`), que le script `instrument.sh` exporte. Le script cherche ses fichiers dans `OTEL_DOTNET_AUTO_HOME`, qui vaut par défaut `~/.otel-dotnet-auto` : sans cette variable, il échoue avec `There are no files under the location specified via OTEL_DOTNET_AUTO_HOME`.

Dans l'onglet `clt-N`, testez la chaîne des trois premiers services en envoyant une requête vers `checkout` sur `srv-N:8081`, puis contrôlez les services enregistrés dans Jaeger :

```bash
# Onglet clt-N
curl -s http://$SRV_HOST:8081/order
sleep 5
curl -s "http://localhost:16686/api/v3/services" | jq -c '.services | sort'
```

```json
{"orders":"1 mug","inventory":{"sku":"1 mug","price":{"currency":"EUR","amount":12.5,"shipping":{"error":"HttpRequestException"}}}}
["checkout","inventory","jaeger","pricing"]
```

<sub>15</sub> `pricing` est maintenant actif et enregistré dans Jaeger. L'appel vers `shipping` échoue encore avec `HttpRequestException` : le service PHP est déployé à la partie suivante.

## 5. PHP

Dans l'onglet `srv-N`, installez PHP 8.3, l'extension `opentelemetry` et Composer :

```bash
# Onglet srv-N
apt-get install -y -qq php8.3-cli php8.3-curl php8.3-xml php8.3-mbstring unzip composer php-pear php8.3-dev build-essential
pecl install opentelemetry-1.1.0
echo "extension=opentelemetry.so" > /etc/php/8.3/cli/conf.d/20-opentelemetry.ini
php -m | grep opentelemetry
```

```text
opentelemetry
```

> [!NOTE]
>
> `pecl` provient du paquet `php-pear`, et la compilation de l'extension nécessite `php8.3-dev` et les outils de compilation (`build-essential`). L'extension `opentelemetry` de PHP se compile à l'installation.

<sub>16</sub> L'extension seule fournit les points d'accroche ; les paquets Composer déterminent ce qui est instrumenté. Dans l'onglet `srv-N`, installez l'application et ses dépendances :

```bash
# Onglet srv-N
cd ~/lab06/shipping && composer install --no-interaction --no-progress 2>&1 | tail -3
ls ~/lab06/shipping/vendor/open-telemetry
```

```text
api  context  exporter-otlp  gen-otlp-protobuf  opentelemetry-auto-slim  sdk  sem-conv
```

> [!NOTE]
>
> Le `composer.json` fourni épingle chaque paquet à une version exacte : une contrainte comme `^1.7` laisserait Composer installer la dernière version compatible, ce qui changerait les attributs `telemetry.sdk.version` observés en partie 6 d'une session à l'autre. L'exporter OTLP en HTTP a besoin d'un client PSR-18 pour envoyer les requêtes, d'où la présence de `guzzlehttp/guzzle`. Sans lui, chaque requête lève l'avertissement `No PSR-18 clients found. Make sure to install a package providing "psr/http-client-implementation"`, et aucun span n'est envoyé.

Dans l'onglet `srv-N`, démarrez le service PHP `shipping` avec le serveur intégré de PHP, en activant l'autoload et en configurant l'export OTLP vers le **collector** sur `clt-N` :

```bash
# Onglet srv-N
cd ~/lab06/shipping
OTEL_PHP_AUTOLOAD_ENABLED=true \
OTEL_SERVICE_NAME=shipping \
OTEL_EXPORTER_OTLP_ENDPOINT=http://$CLT_HOST:4318 \
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=lab6,lab.id=$LAB_ID \
setsid nohup php -S 0.0.0.0:8083 -t public > /tmp/shipping.log 2>&1 < /dev/null &
sleep 5
tail -1 /tmp/shipping.log
```

```text
[Fri Nov 21 ...] PHP 8.3.x Development Server (http://0.0.0.0:8083) started
```

> [!NOTE]
>
> En PHP, l'activation repose sur deux éléments indispensables : l'extension `opentelemetry` fournit les points d'accroche au niveau du moteur d'exécution, et la variable `OTEL_PHP_AUTOLOAD_ENABLED=true` déclenche l'enregistrement automatique du SDK à chaque requête entrante.

<sub>17</sub> Dans l'onglet `clt-N`, testez la cascade complète des quatre services en appelant `checkout` sur `srv-N:8081`, puis vérifiez l'enregistrement de l'ensemble des services dans Jaeger :

```bash
# Onglet clt-N
curl -s http://$SRV_HOST:8081/order
sleep 5
curl -s "http://localhost:16686/api/v3/services" | jq -c '.services | sort'
```

```json
{"orders":"1 mug","inventory":{"sku":"1 mug","price":{"currency":"EUR","amount":12.5,"shipping":{"carrier":"colissimo","eta_days":2}}}}
["checkout","inventory","jaeger","pricing","shipping"]
```

> [!NOTE]
>
> L'exemple de la documentation PHP est souvent un script unique servi par le serveur intégré. Cela fonctionne pour l'export, mais pas pour l'instrumentation automatique de l'entrée HTTP : il n'y a pas de framework à intercepter. C'est pourquoi le service utilise Slim, dont l'instrumentation est fournie par `opentelemetry-auto-slim`. Pour reprendre l'esprit de l'application PHP de démonstration du lab d'origine, c'est la même mécanique qui s'appliquerait, avec un framework plutôt qu'avec un script nu.

## 6. Trace multi-langages et comparaison

Dans l'onglet `clt-N`, générez du trafic applicatif. L'entrée de la chaîne est le service `checkout` : il écoute sur le port `8081` de `srv-N` et répond à `GET /order`. Une seule requête déclenche les quatre appels en cascade et renvoie la réponse complète :

```bash
# Onglet clt-N
curl -s http://$SRV_HOST:8081/order
```

<sub>18</sub> Pour disposer de plusieurs traces à comparer, envoyez cinq requêtes à la suite. La redirection vers `/dev/null` garde le terminal lisible ; chaque appel produit une trace distincte dans Jaeger, et les cinq secondes d'attente laissent aux exporteurs OTLP le temps d'envoyer les spans au **collector** avant toute interrogation :

```bash
# Onglet clt-N
for i in $(seq 5); do curl -s http://$SRV_HOST:8081/order > /dev/null; done
sleep 5
```

Ouvrez ensuite Jaeger dans le navigateur (`http://$CLT_HOST:16686` ou, depuis l'onglet `clt-N`, `http://localhost:16686`) et sélectionnez le service `checkout`. Une requête produit une trace unique à travers les quatre langages, grâce au propagateur W3C `tracecontext`, actif par défaut dans les quatre **agents** :

![Traces du service checkout dans Jaeger](img/lab06-jaeger-services.png)

<sub>19</sub> Toujours dans l'onglet `clt-N`, interrogez l'API de Jaeger pour analyser les types de spans composant la trace :

```bash
# Onglet clt-N
MIN=$(date -u -d '10 minutes ago' +%Y-%m-%dT%H:%M:%SZ)
MAX=$(date -u -d '+1 minute' +%Y-%m-%dT%H:%M:%SZ)
curl -s "http://localhost:16686/api/v3/traces?query.service_name=checkout&query.startTimeMin=$MIN&query.startTimeMax=$MAX" \
  | jq -r '[.result.resourceSpans[].scopeSpans[].spans[] | "\(.kind) \(.name)"] | unique | .[]' | sort
```

```text
1 {closure}
2 GET /order
2 GET /price
2 GET /ship
2 GET /stock
3 GET
```

Les kinds se lisent ainsi : `2` désigne un span serveur, `3` un span client, et `1` un span interne. On retrouve les quatre spans serveur (un par service et par langage) ainsi que les spans client qui les relient (regroupés sous la ligne `3 GET` par le filtre `unique`). Le span interne `{closure}` est produit par le middleware de Slim côté PHP :

![Waterfall d'une trace à quatre langages](img/lab06-jaeger-trace-4langages.png)

<sub>20</sub> Dans l'onglet `clt-N`, comparez maintenant les attributs de ressource collectés par Jaeger pour chaque service :

```bash
# Onglet clt-N
curl -s "http://localhost:16686/api/v3/traces?query.service_name=checkout&query.startTimeMin=$(date -u -d '10 minutes ago' +%Y-%m-%dT%H:%M:%SZ)&query.startTimeMax=$(date -u -d '+1 minute' +%Y-%m-%dT%H:%M:%SZ)" \
  | jq -r '[.result.resourceSpans[].resource.attributes[] | "\(.key)=\(.value.stringValue // .value.intValue)"] | unique | .[]' | sort | grep -E "telemetry|service.name|deployment"
```

```text
deployment.environment.name=lab6
service.name=checkout
service.name=inventory
service.name=pricing
service.name=shipping
telemetry.auto.version=0.66b2
telemetry.distro.name=opentelemetry-dotnet-instrumentation
telemetry.distro.name=opentelemetry-java-instrumentation
telemetry.distro.name=opentelemetry-php-instrumentation
telemetry.distro.version=1.1.0
telemetry.distro.version=1.20.0
telemetry.distro.version=2.34.0
telemetry.sdk.language=dotnet
telemetry.sdk.language=java
telemetry.sdk.language=php
telemetry.sdk.language=python
telemetry.sdk.name=opentelemetry
telemetry.sdk.version=1.19.0
telemetry.sdk.version=1.21.0
telemetry.sdk.version=1.45.2
telemetry.sdk.version=1.68.0
```

Trois différences sont notables :

- **`telemetry.sdk.language`** vaut `java`, `python`, `dotnet` ou `php` selon le service ;
- **les noms de spans** varient : Java produit `GET /order`, Python `GET /stock`, .NET `GET /price` et PHP `GET /ship`, chaque instrumentation appliquant les conventions de son framework HTTP ;
- **les versions de SDK** varient également (`1.68.0` pour l'**agent** Java, `1.45.2` pour le SDK Python, `1.21.0` pour le SDK .NET, `1.19.0` pour le SDK PHP), chaque écosystème suivant son propre cycle de publication.

> [!NOTE]
>
> La propagation entre langages ne demande aucune configuration supplémentaire parce que les quatre **agents** utilisent `tracecontext` par défaut. Si un service n'apparaissait pas dans la trace, la première vérification est l'en-tête `traceparent` sur l'appel sortant, et la seconde le propagator configuré par `OTEL_PROPAGATORS`.

## Cleanup

<sub>21</sub> Le cleanup arrête les quatre services applicatifs et les conteneurs, puis libère les ports des deux machines. Les paquets installés peuvent rester : ce sont les processus en cours d'exécution qu'il faut arrêter.

Dans l'onglet `srv-N`, arrêtez les quatre services applicatifs, puis retirez le dossier de travail et l'extension PHP :

```bash
# Onglet srv-N
pkill -f "[j]ava.*checkout"; pkill -f "[i]nventory.py"; \
  pkill -f "[p]ricing.dll"; pkill -f "[p]hp -S"
rm -rf ~/lab06 /usr/share/dotnet /usr/local/bin/dotnet
pecl uninstall opentelemetry; rm -f /etc/php/8.3/cli/conf.d/20-opentelemetry.ini
```

<sub>22</sub> Les services étaient lancés en `nohup`, sans service systemd : `pkill` suffit. Les motifs sont écrits avec des crochets (par exemple `[j]ava.*checkout` ou `[i]nventory.py`) pour éviter que `pkill -f` ne cible le shell qui exécute la commande. Les paquets `apt` installés pour le lab, y compris le JRE tiré comme dépendance, restent en place : ils n'occupent aucun port et ne gênent pas les labs suivants. L'extension PECL est retirée, elle, parce que son fichier `20-opentelemetry.ini` l'activerait pour tous les appels à `php` sur la machine.

Toujours dans l'onglet `srv-N`, vérifiez qu'aucun processus applicatif ne tourne et que les quatre ports sont libres :

```bash
# Onglet srv-N
pgrep -af "[j]ava.*checkout|[i]nventory.py|[p]ricing.dll|[p]hp -S" || echo "aucun service"
ss -ltn | grep -E ':(8080|8081|8082|8083) ' || echo "ports applicatifs libres"
```

```text
aucun service
ports applicatifs libres
```

<sub>23</sub> Dans l'onglet `clt-N`, arrêtez les conteneurs du **collector** et de Jaeger puis supprimez le dossier de travail :

```bash
# Onglet clt-N
cd ~/lab06 && docker compose down -v
rm -rf ~/lab06
```

Enfin, dans l'onglet `clt-N`, vérifiez que les ports locaux 16686 et 4318 sont libérés :

```bash
# Onglet clt-N
ss -ltn | grep -E ':(16686|4318) ' || echo "ports libres"
```

```text
ports libres
```

## Extra

<sub>24</sub> Cet exercice optionnel permet d'approfondir les options d'auto-instrumentation disponibles via les variables d'environnement.

- Désactivez une instrumentation précise par variable d'environnement, par exemple `OTEL_PYTHON_DISABLED_INSTRUMENTATIONS=requests`, et observez la disparition du span client.
- Excluez un endpoint du traçage avec `OTEL_PYTHON_FLASK_EXCLUDED_URLS=/health`.
- Ajoutez un attribut de ressource propre à chaque service depuis la ligne de commande, et vérifiez qu'il apparaît dans Jaeger.
