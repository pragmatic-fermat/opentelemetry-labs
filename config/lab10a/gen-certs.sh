#!/usr/bin/env bash
# Génère les certificats de test du lab 10A (partie 4) : une autorité de
# certification et un certificat serveur pour client-sink, dans le
# sous-dossier certs/.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p certs
if [ -f certs/ca.crt ] && [ -f certs/server.crt ] && [ -f certs/server.key ]; then
  echo "Certificats déjà présents dans certs/."
  exit 0
fi

# Autorité de certification du lab.
openssl req -x509 -newkey rsa:2048 -nodes -days 30 \
  -keyout certs/ca.key -out certs/ca.crt \
  -subj "/CN=Lab10-CA" 2>/dev/null

# Certificat serveur de client-sink : le nom du service compose doit figurer
# dans le SAN, sinon l'exporter refuse la connexion (x509).
openssl req -newkey rsa:2048 -nodes \
  -keyout certs/server.key -out certs/server.csr \
  -subj "/CN=client-sink" 2>/dev/null
openssl x509 -req -in certs/server.csr -CA certs/ca.crt -CAkey certs/ca.key \
  -CAcreateserial -out certs/server.crt -days 30 \
  -extfile <(printf "subjectAltName=DNS:client-sink,DNS:localhost,IP:127.0.0.1") 2>/dev/null

rm -f certs/server.csr certs/ca.srl
chmod 644 certs/ca.crt certs/server.crt certs/server.key
echo "Certificats écrits dans certs/ (ca, server)."
