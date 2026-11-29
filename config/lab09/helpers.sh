# Fonctions d'aide du lab 9. À charger dans chaque terminal :
#   source ~/lab09/helpers.sh
#
#   jaeger '/api/v3/services'     appelle l'API de Jaeger sur srv-N
#
# Les backends écoutent sur srv-N : SRV_HOST est le nom complet de la machine
# serveur, fourni par l'environnement de la machine.
: "${SRV_HOST:?SRV_HOST non défini : ouvrez un nouveau terminal}"

jaeger() { curl -s "http://${SRV_HOST}:16686$1"; }
