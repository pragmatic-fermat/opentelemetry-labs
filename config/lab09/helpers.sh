# Fonctions d'aide du lab 9. À charger dans chaque terminal :
#   source ~/lab09/helpers.sh
#
#   jaeger '/api/v3/services'       appelle l'API de Jaeger sur srv-N
#   traces boutique                 compte les traces de boutique sur les 60 dernières secondes
#   traces boutique 120             idem sur les 120 dernières secondes
#   traces_erreur boutique          compte les traces avec un span en erreur
#   traces_lentes boutique          compte les traces de commande plus lentes que 1 000 ms
#
# Les backends écoutent sur srv-N : SRV_HOST est le nom complet de la machine
# serveur, fourni par l'environnement de la machine.
: "${SRV_HOST:?SRV_HOST non défini : ouvrez un nouveau terminal}"

jaeger() { curl -s "http://${SRV_HOST}:16686$1"; }

_jaeger_fenetre() {
  # $1 : service, $2 : fenêtre en secondes. La recherche est limitée à 1 000
  # traces par le paramètre search_depth de l'API v3.
  jaeger "/api/v3/traces?query.service_name=$1&query.startTimeMin=$(date -u -d "$2 seconds ago" +%Y-%m-%dT%H:%M:%SZ)&query.startTimeMax=$(date -u +%Y-%m-%dT%H:%M:%SZ)&query.search_depth=1000"
}

traces() {
  local service="${1:?service}"; local secondes="${2:-60}"
  _jaeger_fenetre "$service" "$secondes" \
    | jq '[.result.resourceSpans[].scopeSpans[].spans[].traceId] | unique | length'
}

traces_erreur() {
  local service="${1:?service}"; local secondes="${2:-60}"
  _jaeger_fenetre "$service" "$secondes" \
    | jq '[.result.resourceSpans[].scopeSpans[].spans[] | select(.status.code == 2) | .traceId] | unique | length'
}

traces_lentes() {
  local service="${1:?service}"; local seuil_ms="${2:-1000}"; local secondes="${3:-60}"
  local seuil_ns=$((seuil_ms * 1000000))
  _jaeger_fenetre "$service" "$secondes" \
    | jq "[.result.resourceSpans[].scopeSpans[].spans[] | select(.name == \"POST /commande\") | select((.endTimeUnixNano | tonumber) - (.startTimeUnixNano | tonumber) > $seuil_ns)] | length"
}
