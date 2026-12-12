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
# --reset doivent rester utilisables meme sans acces reseau. LAB11_FQDN permet
# de forcer le nom d'hote si la resolution sslip.io n'est pas disponible.
url_flagd() {
  local host="${LAB11_FQDN:-}"
  if [ -z "$host" ]; then
    host="otel-demo.$(curl -s https://api.ipify.org | tr '.' '-').sslip.io"
  fi
  echo "http://$host:8080/flagservice/flagd.evaluation.v1.Service"
}

FLAGS=(paymentServiceFailure cartServiceFailure adServiceFailure recommendationServiceCacheFailure)
SYMPTOMES=(
  "Des utilisateurs signalent que la validation d'une commande échoue au paiement."
  "Des utilisateurs signalent que le panier ne répond plus."
  "Des utilisateurs signalent que les encarts publicitaires ont disparu des fiches produits."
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

reset() {
  kubectl get cm "$CM" -o yaml \
    | sed -E 's/"defaultVariant": "(on|5sec|10sec)"/"defaultVariant": "off"/' \
    | kubectl apply -f - >/dev/null
}

activer() {
  local flag="$1" variant="$2"
  kubectl get cm "$CM" -o yaml \
    | sed "/\"$flag\":/,/\"defaultVariant\":/ s/\"defaultVariant\": \"off\"/\"defaultVariant\": \"$variant\"/" \
    | kubectl apply -f - >/dev/null
}

attendre_booleen() {
  local flag="$1" url res ok=0 i
  url=$(url_flagd)
  for i in $(seq 1 24); do
    res=$(curl -s -X POST "$url/ResolveBoolean" -H "Content-Type: application/json" \
      -d "{\"flagKey\":\"$flag\",\"context\":{}}")
    if echo "$res" | jq -e '.value == true' >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  [ "$ok" -eq 1 ] || { echo "Délai dépassé : le flag n'est pas encore actif" >&2; false; }
}

attendre_entier() {
  local variant="$1" url res ok=0 i
  url=$(url_flagd)
  for i in $(seq 1 24); do
    res=$(curl -s -X POST "$url/ResolveInt" -H "Content-Type: application/json" \
      -d '{"flagKey":"imageSlowLoad","context":{}}')
    if echo "$res" | jq -e --arg v "$variant" '.variant == $v' >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  [ "$ok" -eq 1 ] || { echo "Délai dépassé : la variante n'est pas encore active" >&2; false; }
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
