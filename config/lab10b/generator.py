#!/usr/bin/env python3
"""Trafic de demonstration du lab 10B.

Envoie au collector agent, en OTLP/HTTP JSON et sans dependance externe,
des traces de deux services : un span racine dans boutique, deux spans
enfants dans paiement, tous partageant le meme trace_id. Quelques traces
sont en erreur, quelques autres sont lentes.

Variables d'environnement :

  OTLP_ENDPOINT  adresse de base du receiver OTLP/HTTP
                 (defaut : http://127.0.0.1:4318)
  RATE           nombre de traces emises par seconde (defaut : 2)
"""

import json
import os
import random
import time
import urllib.request

ENDPOINT = os.environ.get("OTLP_ENDPOINT", "http://127.0.0.1:4318").rstrip("/")
RATE = float(os.environ.get("RATE", "2"))

PART_ERREUR = 0.10
PART_LENTE = 0.10
ROUTES = ("/commande", "/sante", "/catalogue")


def attributs(donnees):
    """Convertit un dictionnaire en liste d'attributs OTLP."""
    resultat = []
    for cle, valeur in donnees.items():
        if isinstance(valeur, bool):
            valeur_otlp = {"boolValue": valeur}
        elif isinstance(valeur, int):
            valeur_otlp = {"intValue": str(valeur)}
        else:
            valeur_otlp = {"stringValue": str(valeur)}
        resultat.append({"key": cle, "value": valeur_otlp})
    return resultat


def identifiant(octets):
    """Identifiant de trace (16 octets) ou de span (8 octets) en hexadecimal."""
    return "%0*x" % (octets * 2, random.getrandbits(octets * 8))


def span(trace_id, nom, kind, debut, fin, parent=None, champs=None, erreur=None):
    element = {
        "traceId": trace_id,
        "spanId": identifiant(8),
        "name": nom,
        "kind": kind,
        "startTimeUnixNano": str(debut),
        "endTimeUnixNano": str(fin),
        "attributes": attributs(champs or {}),
        "status": {"code": 2, "message": erreur} if erreur else {"code": 0},
    }
    if parent:
        element["parentSpanId"] = parent["spanId"]
    return element


def ressource(service):
    return {
        "attributes": attributs({
            "service.name": service,
            "service.version": "1.0.0",
            "deployment.environment.name": "lab10b",
        })
    }


def trace():
    """Construit une trace de trois spans repartis sur deux services."""
    tirage = random.random()
    echec = tirage < PART_ERREUR
    lente = not echec and tirage < PART_ERREUR + PART_LENTE
    duree_ms = random.randint(1200, 1800) if lente else random.randint(30, 120)
    maintenant = time.time_ns()
    depart = maintenant - duree_ms * 1_000_000
    trace_id = identifiant(16)
    route = random.choice(ROUTES)

    racine = span(trace_id, "GET " + route, 2, depart, maintenant,
                  champs={"http.request.method": "GET", "http.route": route,
                          "http.response.status_code": 502 if echec else 200},
                  erreur="paiement refuse" if echec else None)
    appel = span(trace_id, "POST /paiement", 3, depart + 1_000_000,
                 maintenant - 1_000_000, parent=racine,
                 champs={"http.request.method": "POST", "server.address": "paiement"},
                 erreur="502" if echec else None)
    serveur = span(trace_id, "POST /paiement", 2, depart + 2_000_000,
                   maintenant - 2_000_000, parent=appel,
                   champs={"http.request.method": "POST", "http.route": "/paiement"},
                   erreur="carte refusee" if echec else None)

    return [
        {"resource": ressource("boutique"),
         "scopeSpans": [{"scope": {"name": "generateur-lab10b"},
                         "spans": [racine, appel]}]},
        {"resource": ressource("paiement"),
         "scopeSpans": [{"scope": {"name": "generateur-lab10b"},
                         "spans": [serveur]}]},
    ]


def main():
    print("envoi d'environ %g traces/s vers %s" % (RATE, ENDPOINT), flush=True)
    while True:
        tick = time.time()
        charge = []
        for _ in range(max(1, round(RATE))):
            charge.extend(trace())
        requete = urllib.request.Request(
            ENDPOINT + "/v1/traces",
            data=json.dumps({"resourceSpans": charge}).encode(),
            headers={"Content-Type": "application/json"},
        )
        try:
            urllib.request.urlopen(requete, timeout=5).read()
        except Exception as erreur:
            # L'agent peut etre redemarre pendant un exercice : on continue.
            print("envoi impossible : %s" % erreur, flush=True)
        time.sleep(max(0.0, 1.0 - (time.time() - tick)))


if __name__ == "__main__":
    main()
