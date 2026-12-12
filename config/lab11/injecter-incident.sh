#!/usr/bin/env bash
# Déclenche un incident de la Demo OpenTelemetry pour le lab 11.
#
# Usage :
#   ./injecter-incident.sh             passe au scénario suivant (alternance déterministe)
#   ./injecter-incident.sh 1           incident sur le paiement
#   ./injecter-incident.sh 2           images lentes (10 s)
#   ./injecter-incident.sh --afficher  annonce le prochain tirage sans rien activer
#   ./injecter-incident.sh --reset     remet tous les flags à "off"
#
# Deux scénarios seulement, tous deux rejoués sur clt-0 : paymentServiceFailure
# et imageSlowLoad=10sec. Chaque lancement désactive l'incident précédent et
# attend la propagation avant d'activer le suivant. Le premier tirage dépend de
# LAB_ID par une empreinte SHA-256, les suivants alternent : relancer le script
# donne donc toujours un scénario différent du précédent. Le script ne dit
# jamais au participant quel flag il a activé : il affiche seulement le
# symptôme remonté par les utilisateurs. L'animateur dispose de --afficher.
set -euo pipefail

CM=my-otel-demo-flagd-config
COMPTEUR="$HOME/lab11/.incident-dernier"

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

SYMPTOME_PAIEMENT="Des utilisateurs signalent que la validation d'une commande échoue au paiement."
SYMPTOME_IMAGES="Des utilisateurs signalent que les images des produits mettent plusieurs secondes à apparaître."

# Premier tirage reproductible : empreinte du LAB_ID, réduite modulo 2.
premier_tirage() {
  local h
  h=$(printf '%s' "incident-${LAB_ID:-0}" | sha256sum | cut -c1-8)
  echo $((16#$h % 2))
}

prochain_tirage() {
  local dernier
  if [ -f "$COMPTEUR" ]; then
    dernier=$(cat "$COMPTEUR")
    [[ "$dernier" =~ ^[01]$ ]] || dernier=-1
  else
    dernier=-1
  fi
  if [ "$dernier" -ge 0 ]; then
    echo $((1 - dernier))
  else
    premier_tirage
  fi
}

memoriser() {
  umask 077
  printf '%s\n' "$1" > "$COMPTEUR"
}

attendre_off() {
  local url="$1" res ok=0 i
  for i in $(seq 1 24); do
    ok=1
    res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveBoolean" \
      -H "Content-Type: application/json" \
      -d '{"flagKey":"paymentServiceFailure","context":{}}') || res=""
    echo "$res" | jq -e '.value == false' >/dev/null 2>&1 || ok=0
    if [ "$ok" -eq 1 ]; then
      res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveInt" \
        -H "Content-Type: application/json" \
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
    res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveBoolean" \
      -H "Content-Type: application/json" -d "{\"flagKey\":\"$flag\",\"context\":{}}") || res=""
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
    res=$(curl -s --connect-timeout 3 --max-time 5 -X POST "$url/ResolveInt" \
      -H "Content-Type: application/json" -d '{"flagKey":"imageSlowLoad","context":{}}') || res=""
    if echo "$res" | jq -e --arg v "$variant" '.variant == $v' >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  if [ "$ok" -ne 1 ]; then
    echo "Délai dépassé : la variante n'est pas encore active" >&2
    return 1
  fi
}

if [ "${1:-}" = "--afficher" ]; then
  case "$(prochain_tirage)" in
    0) echo "paiement (paymentServiceFailure)" ;;
    1) echo "images lentes (imageSlowLoad=10sec)" ;;
  esac
  exit 0
fi

if [ "${1:-}" = "--reset" ]; then
  reset
  echo "Tous les flags sont remis à off."
  exit 0
fi

case "${1:-}" in
  "") choix=$(prochain_tirage) ;;
  1) choix=0 ;;
  2) choix=1 ;;
  *) echo "Usage : $0 [1|2|--afficher|--reset]" >&2; exit 1 ;;
esac

reset

case "$choix" in
  0)
    activer paymentServiceFailure on
    attendre_booleen paymentServiceFailure
    echo "Symptôme : $SYMPTOME_PAIEMENT"
    ;;
  1)
    activer imageSlowLoad 10sec
    attendre_entier 10sec
    echo "Symptôme : $SYMPTOME_IMAGES"
    ;;
esac

memoriser "$choix"
