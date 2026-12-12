#!/usr/bin/env bash
# Déclenche un incident de la Demo OpenTelemetry pour le lab 11.
#
# Usage :
#   ./injecter-incident.sh 1              incident tiré au sort (flags booléens)
#   ./injecter-incident.sh 2              images lentes
#   ./injecter-incident.sh 1 --afficher   affiche le tirage sans rien activer
#   ./injecter-incident.sh --reset        remet tous les flags à "off"
#
# Le tirage est déterministe : il dépend de LAB_ID par une empreinte SHA-256,
# donc un même groupe rejoue toujours le même incident, et deux groupes
# différents obtiennent en général des incidents différents. Le script ne dit
# jamais au participant quel flag il a activé : il affiche seulement le
# symptôme remonté par les utilisateurs. L'animateur dispose de --afficher.
set -euo pipefail

CM=my-otel-demo-flagd-config

# L'URL de la boutique n'est utile qu'aux fonctions d'attente : --afficher et
# --reset doivent rester utilisables même sans accès réseau. LAB11_FQDN permet
# de forcer le nom d'hôte si la résolution sslip.io n'est pas disponible.
url_flagd() {
  local host="${LAB11_FQDN:-}" ip
  if [ -z "$host" ]; then
    ip=$(curl -sf --connect-timeout 3 --max-time 5 https://api.ipify.org) || return 1
    host="otel-demo.$(echo "$ip" | tr '.' '-').sslip.io"
  fi
  echo "http://$host:8080/flagservice/flagd.evaluation.v1.Service"
}

# adServiceFailure est écarté : son targeting.fractional (10 % on, 90 % off)
# rend la panne intermittente sur le trafic réel de la Demo.
FLAGS=(paymentServiceFailure cartServiceFailure recommendationServiceCacheFailure)
SYMPTOMES=(
  "Des utilisateurs signalent que la validation d'une commande échoue au paiement."
  "Des utilisateurs signalent que le panier ne répond plus."
  "Des utilisateurs signalent que les recommandations de produits sont absentes ou incohérentes."
)
VARIANTES=(5sec 10sec)
SYMPTOME_IMAGES="Des utilisateurs signalent que les images des produits mettent plusieurs secondes à apparaître."

# Tirage reproductible : empreinte du libellé et du LAB_ID, réduite modulo n.
tirage() {
  local n="$1" cle="$2" h
  h=$(printf '%s' "$cle-${LAB_ID:-0}" | sha256sum | cut -c1-8)
  echo $((16#$h % n))
}

attendre_off() {
  local url="$1" f res ok=0 i
  for i in $(seq 1 24); do
    ok=1
    for f in "${FLAGS[@]}"; do
      res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveBoolean" -H "Content-Type: application/json" \
        -d "{\"flagKey\":\"$f\",\"context\":{}}") || res=""
      echo "$res" | jq -e '.value == false' >/dev/null 2>&1 || { ok=0; break; }
    done
    if [ "$ok" -eq 1 ]; then
      res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveInt" -H "Content-Type: application/json" \
        -d '{"flagKey":"imageSlowLoad","context":{}}') || res=""
      echo "$res" | jq -e '.variant == "off"' >/dev/null 2>&1 || ok=0
    fi
    [ "$ok" -eq 1 ] && break
    sleep 5
  done
  if [ "$ok" -ne 1 ]; then
    echo "Délai dépassé : les flags ne sont pas tous à off" >&2
    return 1
  fi
}

reset() {
  local url
  kubectl get cm "$CM" -o yaml \
    | sed -E 's/"defaultVariant": "(on|5sec|10sec)"/"defaultVariant": "off"/' \
    | kubectl apply -f - >/dev/null
  # La propagation est asynchrone : attendre le retour à off avant d'activer
  # l'incident suivant, pour ne jamais laisser deux pannes simultanées.
  if url=$(url_flagd); then
    attendre_off "$url" || return 1
  else
    echo "Propagation non vérifiée : réseau indisponible, le ConfigMap est à off." >&2
  fi
}

activer() {
  local flag="$1" variant="$2"
  kubectl get cm "$CM" -o yaml \
    | sed "/\"$flag\":/,/\"defaultVariant\":/ s/\"defaultVariant\": \"off\"/\"defaultVariant\": \"$variant\"/" \
    | kubectl apply -f - >/dev/null
}

attendre_booleen() {
  local flag="$1" url res ok=0 i
  url=$(url_flagd) || { echo "Boutique injoignable" >&2; return 1; }
  for i in $(seq 1 24); do
    res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveBoolean" -H "Content-Type: application/json" \
      -d "{\"flagKey\":\"$flag\",\"context\":{}}") || res=""
    if echo "$res" | jq -e '.value == true' >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  if [ "$ok" -ne 1 ]; then
    echo "Délai dépassé : le flag n'est pas encore actif" >&2
    return 1
  fi
}

attendre_entier() {
  local variant="$1" url res ok=0 i
  url=$(url_flagd) || { echo "Boutique injoignable" >&2; return 1; }
  for i in $(seq 1 24); do
    res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveInt" -H "Content-Type: application/json" \
      -d '{"flagKey":"imageSlowLoad","context":{}}') || res=""
    if echo "$res" | jq -e --arg v "$variant" '.variant == $v' >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  if [ "$ok" -ne 1 ]; then
    echo "Délai dépassé : la variante n'est pas encore active" >&2
    return 1
  fi
}

case "${1:-}" in
  1)
    i=$(tirage "${#FLAGS[@]}" incident)
    flag="${FLAGS[$i]}"
    if [ "${2:-}" = "--afficher" ]; then echo "$flag"; exit 0; fi
    reset
    activer "$flag" on
    attendre_booleen "$flag"
    echo "Symptôme : ${SYMPTOMES[$i]}"
    ;;
  2)
    i=$(tirage "${#VARIANTES[@]}" images)
    variant="${VARIANTES[$i]}"
    if [ "${2:-}" = "--afficher" ]; then echo "imageSlowLoad=$variant"; exit 0; fi
    reset
    activer imageSlowLoad "$variant"
    attendre_entier "$variant"
    echo "Symptôme : $SYMPTOME_IMAGES"
    ;;
  --reset)
    reset
    echo "Tous les flags sont remis à off."
    ;;
  *)
    echo "Usage : $0 {1|2} [--afficher] | --reset" >&2
    exit 1
    ;;
esac
