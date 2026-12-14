#!/usr/bin/env python3
"""Backend OTLP/HTTP simulé pour la partie 4 du lab 10AA.

Reçoit des traces OTLP/HTTP JSON sur le port 4318 (en HTTPS si TLS_CERT et
TLS_KEY sont définis), exige l'en-tête Authorization défini par REQUIRED_AUTH,
et expose les compteurs en HTTP simple sur le port 8088 (GET /stats, POST /reset).
"""

import gzip
import json
import os
import ssl
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REQUIRED_AUTH = os.environ.get("REQUIRED_AUTH", "Bearer lab10-client-token")
TLS_CERT = os.environ.get("TLS_CERT", "")
TLS_KEY = os.environ.get("TLS_KEY", "")

verrou = threading.Lock()
stats = {
    "accepted_requests": 0,
    "rejected_auth": 0,
    "spans_total": 0,
    "error_spans": 0,
    "other_spans": 0,
}


def repondre_json(handler, code, objet):
    donnees = json.dumps(objet).encode()
    handler.send_response(code)
    handler.send_header("Content-Type", "application/json")
    handler.send_header("Content-Length", str(len(donnees)))
    handler.end_headers()
    handler.wfile.write(donnees)


class OtlpHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        if REQUIRED_AUTH and self.headers.get("Authorization") != REQUIRED_AUTH:
            with verrou:
                stats["rejected_auth"] += 1
            return repondre_json(self, 401, {"error": "jeton d'authentification invalide"})

        corps = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.headers.get("Content-Encoding") == "gzip":
            corps = gzip.decompress(corps)
        try:
            charge = json.loads(corps)
        except ValueError:
            return repondre_json(self, 400, {"error": "seul OTLP JSON est accepté (encoding: json)"})

        erreurs = 0
        autres = 0
        for rs in charge.get("resourceSpans", []):
            for ss in rs.get("scopeSpans", []):
                for sp in ss.get("spans", []):
                    if sp.get("status", {}).get("code") == 2:
                        erreurs += 1
                    else:
                        autres += 1

        with verrou:
            stats["accepted_requests"] += 1
            stats["spans_total"] += erreurs + autres
            stats["error_spans"] += erreurs
            stats["other_spans"] += autres
        repondre_json(self, 200, {})

    def log_message(self, *args):
        pass


class AdminHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/stats":
            return repondre_json(self, 404, {"error": "utiliser GET /stats"})
        with verrou:
            copie = dict(stats)
        repondre_json(self, 200, copie)

    def do_POST(self):
        if self.path != "/reset":
            return repondre_json(self, 404, {"error": "utiliser POST /reset"})
        with verrou:
            for cle in stats:
                stats[cle] = 0
        repondre_json(self, 200, {"reset": True})

    def log_message(self, *args):
        pass


def main():
    admin = ThreadingHTTPServer(("0.0.0.0", 8088), AdminHandler)
    threading.Thread(target=admin.serve_forever, daemon=True).start()

    otlp = ThreadingHTTPServer(("0.0.0.0", 4318), OtlpHandler)
    mode = "HTTP"
    if TLS_CERT and TLS_KEY and os.path.exists(TLS_CERT) and os.path.exists(TLS_KEY):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=TLS_CERT, keyfile=TLS_KEY)
        otlp.socket = ctx.wrap_socket(otlp.socket, server_side=True)
        mode = "HTTPS"
    print("client-sink pret (%s :4318, admin HTTP :8088)" % mode, flush=True)
    try:
        otlp.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
