#!/usr/bin/env bash
# Génère les certificats de test du lab 9 (partie 3) : une autorité de
# certification, un certificat serveur pour la gateway et un certificat client
# pour l'agent, dans le sous-dossier certs/.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p certs
if [ -f certs/ca.crt ] && [ -f certs/server.crt ] && [ -f certs/client.crt ]; then
  echo "Certificats déjà présents dans certs/."
  exit 0
fi

# Autorité de certification du lab.
openssl req -x509 -newkey rsa:2048 -nodes -days 30 \
  -keyout certs/ca.key -out certs/ca.crt \
  -subj "/CN=Lab09-CA" 2>/dev/null

# Certificat serveur de la gateway : le nom que l'agent emploie comme
# endpoint, avec ses variantes DNS, doit figurer dans le SAN.
openssl req -newkey rsa:2048 -nodes \
  -keyout certs/server.key -out certs/server.csr \
  -subj "/CN=otel-gateway" 2>/dev/null
openssl x509 -req -in certs/server.csr -CA certs/ca.crt -CAkey certs/ca.key \
  -CAcreateserial -out certs/server.crt -days 30 \
  -extfile <(printf "subjectAltName=DNS:otel-gateway.observability.svc.cluster.local,DNS:otel-gateway.observability.svc,DNS:otel-gateway.observability,DNS:otel-gateway,DNS:localhost") 2>/dev/null

# Certificat client de l'agent, vérifié par la gateway en mTLS.
openssl req -newkey rsa:2048 -nodes \
  -keyout certs/client.key -out certs/client.csr \
  -subj "/CN=otel-agent" 2>/dev/null
openssl x509 -req -in certs/client.csr -CA certs/ca.crt -CAkey certs/ca.key \
  -CAcreateserial -out certs/client.crt -days 30 2>/dev/null

rm -f certs/server.csr certs/client.csr certs/ca.srl
chmod 644 certs/ca.crt certs/server.crt certs/client.crt
chmod 600 certs/ca.key certs/server.key certs/client.key
echo "Certificats écrits dans certs/ (ca, server, client)."
