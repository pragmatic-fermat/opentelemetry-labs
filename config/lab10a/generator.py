#!/usr/bin/env python3
"""Trafic de démonstration du lab 10A.

Envoie au collector, en OTLP/HTTP JSON et sans dépendance externe :

- des traces de sondes de santé et des traces de commande, sur deux services ;
- des logs qui portent le trace_id et le span_id du span associé ;
- une métrique cumulative de commandes, répartie par statut.

Le bruit est volontaire : sondes nombreuses, identifiant de client propre à
chaque commande (user.id), adresse électronique en clair (user.email), attribut
volontairement hors convention (app_tier), segment client recopié du baggage
(customer.tier), quelques commandes en échec et quelques commandes lentes. Il
sert à exercer les processors du collector et à donner des valeurs à ses
métriques internes.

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
PRENOMS = ("alice", "bruno", "camille", "david", "elise", "farid", "gia", "hugo")
NIVEAUX = {"DEBUG": 5, "INFO": 9, "ERROR": 17}
SEGMENTS = ("gold", "silver", "bronze")

compteurs = {"ok": 0, "error": 0}
debut = time.time_ns()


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


def log(severite, message, trace_id=None, span_id=None):
    enregistrement = {
        "timeUnixNano": str(time.time_ns()),
        "severityNumber": NIVEAUX[severite],
        "severityText": severite,
        "body": {"stringValue": message},
    }
    if trace_id:
        enregistrement["traceId"] = trace_id
        enregistrement["spanId"] = span_id
    return enregistrement


def ressource(service):
    return {
        "attributes": attributs({
            "service.name": service,
            "service.version": "1.0.0",
            "deployment.environment.name": "lab10a",
        })
    }


def trace_sante(spans, logs):
    maintenant = time.time_ns()
    trace_id = identifiant(16)
    racine = span(trace_id, "GET /sante", 2, maintenant - 2_000_000, maintenant,
                  champs={"http.request.method": "GET", "http.route": "/sante",
                          "http.response.status_code": 200})
    spans["boutique"].append(racine)
    logs["boutique"].append(log("DEBUG", "sonde de santé OK", trace_id, racine["spanId"]))


def trace_commande(spans, logs):
    tirage = random.random()
    echec = tirage < PART_ERREUR
    lente = not echec and tirage < PART_ERREUR + PART_LENTE
    duree_ms = random.randint(1200, 1800) if lente else random.randint(30, 120)

    maintenant = time.time_ns()
    depart = maintenant - duree_ms * 1_000_000
    trace_id = identifiant(16)
    client = random.randint(100000, 999999)
    prenom = random.choice(PRENOMS)
    commande = random.randint(10000, 99999)
    segment = random.choice(SEGMENTS)
    statut = 502 if echec else 200

    racine = span(trace_id, "POST /commande", 2, depart, maintenant,
                  champs={"http.request.method": "POST", "http.route": "/commande",
                          "http.response.status_code": statut,
                          "user.id": "u-%d" % client,
                          "user.email": "%s.%d@example.com" % (prenom, client),
                          "app_tier": "standard",
                          "customer.tier": segment},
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
                   maintenant - 1_500_000, parent=appel,
                   champs={"http.request.method": "POST", "http.route": "/paiement",
                           "http.response.status_code": statut},
                   erreur="carte refusée par l'émetteur" if echec else None)

    spans["boutique"] += [racine, lecture, appel]
    spans["paiement"].append(serveur)

    logs["boutique"].append(log("DEBUG", "panier %d absent du cache" % commande,
                                trace_id, racine["spanId"]))
    if echec:
        logs["paiement"].append(log("ERROR", "paiement échoué : carte refusée",
                                    trace_id, serveur["spanId"]))
        compteurs["error"] += 1
    else:
        logs["boutique"].append(log("INFO", "commande %d enregistrée" % commande,
                                    trace_id, racine["spanId"]))
        compteurs["ok"] += 1


def envoyer(chemin, charge):
    requete = urllib.request.Request(
        ENDPOINT + chemin,
        data=json.dumps(charge).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        urllib.request.urlopen(requete, timeout=5).read()
    except Exception as erreur:
        # Le collector peut être redémarré pendant un exercice : on continue.
        print("envoi %s impossible : %s" % (chemin, erreur), flush=True)


def envoyer_signaux(spans, logs):
    envoyer("/v1/traces", {"resourceSpans": [
        {"resource": ressource(service),
         "scopeSpans": [{"scope": {"name": "generateur-lab10a"}, "spans": elements}]}
        for service, elements in spans.items() if elements]})
    envoyer("/v1/logs", {"resourceLogs": [
        {"resource": ressource(service),
         "scopeLogs": [{"scope": {"name": "generateur-lab10a"}, "logRecords": entrees}]}
        for service, entrees in logs.items() if entrees]})


def envoyer_metrique():
    maintenant = str(time.time_ns())
    points = [
        {"attributes": attributs({"status": statut}),
         "startTimeUnixNano": str(debut),
         "timeUnixNano": maintenant,
         "asInt": str(valeur)}
        for statut, valeur in compteurs.items()
    ]
    envoyer("/v1/metrics", {"resourceMetrics": [
        {"resource": ressource("boutique"),
         "scopeMetrics": [{"scope": {"name": "generateur-lab10a"}, "metrics": [
             {"name": "commandes.total", "unit": "{commande}",
              "description": "Commandes enregistrées",
              "sum": {"aggregationTemporality": 2, "isMonotonic": True,
                      "dataPoints": points}}]}]}]})


def main():
    print("envoi d'environ %g traces/s vers %s" % (RATE, ENDPOINT), flush=True)
    derniere_metrique = 0.0
    try:
        while True:
            tick = time.time()
            spans = {service: [] for service in SERVICES}
            logs = {service: [] for service in SERVICES}
            for _ in range(max(1, round(RATE))):
                (trace_sante if random.random() < PART_SANTE else trace_commande)(spans, logs)
            envoyer_signaux(spans, logs)
            if tick - derniere_metrique >= 10:
                envoyer_metrique()
                derniere_metrique = tick
            time.sleep(max(0.0, 1.0 - (time.time() - tick)))
    except KeyboardInterrupt:
        print("arrêt du générateur.", flush=True)


if __name__ == "__main__":
    main()
