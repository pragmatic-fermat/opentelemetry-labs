#!/usr/bin/env python3
"""Trafic de démonstration du lab 9.

Envoie au collector, en OTLP/HTTP JSON et sans dépendance externe, des traces
de deux services : des sondes de santé, et des commandes dont certaines
échouent (6 %) et d'autres sont lentes (6 %). Ce mélange alimente les
politiques du tail sampling : erreurs, lenteurs, et une fraction du reste.

Variables d'environnement :

  OTLP_ENDPOINT  adresse de base du receiver OTLP/HTTP
                 (défaut : http://127.0.0.1:4318)
  RATE           nombre de traces émises par seconde (défaut : 5)
"""

import json
import os
import random
import time
import urllib.request

ENDPOINT = os.environ.get("OTLP_ENDPOINT", "http://127.0.0.1:4318").rstrip("/")
RATE = float(os.environ.get("RATE", "5"))

PART_SANTE = 0.40
PART_ERREUR = 0.06
PART_LENTE = 0.06

SERVICES = ("boutique", "paiement")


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
    """Identifiant de trace (16 octets) ou de span (8 octets) en hexadécimal."""
    return "%0*x" % (octets * 2, random.getrandbits(octets * 8))


def span(trace_id, nom, kind, start, end, parent=None, champs=None, erreur=None):
    element = {
        "traceId": trace_id,
        "spanId": identifiant(8),
        "name": nom,
        "kind": kind,
        "startTimeUnixNano": str(start),
        "endTimeUnixNano": str(end),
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
            "deployment.environment.name": "lab09",
        })
    }


def trace_sante(spans):
    maintenant = time.time_ns()
    trace_id = identifiant(16)
    racine = span(trace_id, "GET /sante", 2, maintenant - 2_000_000, maintenant,
                  champs={"http.request.method": "GET", "http.route": "/sante",
                          "http.response.status_code": 200})
    spans["boutique"].append(racine)


def trace_commande(spans):
    tirage = random.random()
    echec = tirage < PART_ERREUR
    lente = not echec and tirage < PART_ERREUR + PART_LENTE
    duree_ms = random.randint(1200, 1800) if lente else random.randint(30, 120)

    maintenant = time.time_ns()
    depart = maintenant - duree_ms * 1_000_000
    trace_id = identifiant(16)
    statut = 502 if echec else 200

    racine = span(trace_id, "POST /commande", 2, depart, maintenant,
                  champs={"http.request.method": "POST", "http.route": "/commande",
                          "http.response.status_code": statut},
                  erreur="paiement refusé" if echec else None)
    lecture = span(trace_id, "SELECT commandes", 3, depart + 1_000_000,
                   depart + 9_000_000, parent=racine,
                   champs={"db.system.name": "postgresql",
                           "db.operation.name": "SELECT"})
    appel = span(trace_id, "POST /paiement", 3, depart + 9_500_000,
                 maintenant - 1_000_000, parent=racine,
                 champs={"http.request.method": "POST", "server.address": "paiement"},
                 erreur="502" if echec else None)
    serveur = span(trace_id, "POST /paiement", 2, depart + 10_000_000,
                   maintenant - 1_000_000, parent=appel,
                   champs={"http.request.method": "POST", "http.route": "/paiement",
                           "http.response.status_code": statut},
                   erreur="carte refusée par l'émetteur" if echec else None)

    spans["boutique"] += [racine, lecture, appel]
    spans["paiement"].append(serveur)


def envoyer(spans):
    charge = {"resourceSpans": [
        {"resource": ressource(service),
         "scopeSpans": [{"scope": {"name": "generateur-lab09"}, "spans": elements}]}
        for service, elements in spans.items() if elements]}
    requete = urllib.request.Request(
        ENDPOINT + "/v1/traces",
        data=json.dumps(charge).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        urllib.request.urlopen(requete, timeout=5).read()
    except Exception as erreur:
        # Le collector peut être redémarré pendant un exercice : on continue.
        print("envoi /v1/traces impossible : %s" % erreur, flush=True)


def main():
    print("envoi d'environ %g traces/s vers %s" % (RATE, ENDPOINT), flush=True)
    try:
        while True:
            tick = time.time()
            spans = {service: [] for service in SERVICES}
            for _ in range(max(1, round(RATE))):
                (trace_sante if random.random() < PART_SANTE else trace_commande)(spans)
            envoyer(spans)
            time.sleep(max(0.0, 1.0 - (time.time() - tick)))
    except KeyboardInterrupt:
        print("arrêt du générateur.", flush=True)


if __name__ == "__main__":
    main()
