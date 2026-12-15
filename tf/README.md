# Infrastructure des labs (Terraform)

Ce dossier décrit les machines des labs sur DigitalOcean. Il est prévu pour être exécuté par Terraform Cloud (TFC).

## Ressources créées

Pour chaque numéro N de 0 à `group_count - 1` (le numéro 0 est celui de l'animateur) :

- un droplet `clt-N` (machine cliente : Docker et Compose, Ansible, net-tools, kubectl, helm, kind) et un droplet `srv-N` (machine serveur : Docker et Compose, jq, net-tools, sans les outils Kubernetes), initialisés par les fichiers `cloud-init-clt.yaml` et `cloud-init-srv.yaml` ;
- sauf lorsque `only-clt` vaut `true` : dans ce cas seuls les droplets `clt-N` sont créés, sans aucun droplet `srv-N` (et sans les enregistrements DNS `srv-N` correspondants) ;
- un VPC `vpc-N` (plage `10.20.N.0/24`, découpée depuis `vpc_base_range`) dans lequel sont placés les droplets du groupe : les machines d'un même groupe se voient sur le réseau privé, les groupes restent cloisonnés entre eux ;
- deux enregistrements DNS `clt-N` et `srv-N` dans la zone `domain_name` (seul `clt-N` avec `only-clt = true`) ;
- un tag commun (`tag_name`) et un projet DigitalOcean `training` qui regroupe les droplets (les VPC ne sont pas assignables à un projet, ils restent en dehors).

Chaque machine expose un terminal web (ttyd derrière Caddy) sur `https://clt-N.<domaine>` et `https://srv-N.<domaine>`, protégé par le mot de passe `webshell_password` (compte `stagiaire` dans la basic auth). Le terminal ouvre des sessions directement en root (machines éphémères), le dépôt des labs est cloné dans `/root/opentelemetry-labs` en HTTPS anonyme. Le cluster Kubernetes est un cluster KinD sur `clt-N` (4 vCPU, 8 Go de RAM et 2 Go de swap) ; `srv-N` dispose de 2 vCPU, 2 Go de RAM et 2 Go de swap.

Le gabarit `s-2vcpu-2gb` de `srv-N` fournit 50 Go de disque, au lieu des 80 Go du gabarit précédent. Cela reste suffisant pour les images Docker des labs 1, 3 et 4 et pour les chaînes de compilation du lab 6 (Java 21, Python, SDK .NET, extension PHP compilée par PECL), mais la marge est plus étroite : en cas d'ajout d'images lourdes, surveiller l'espace avec `df -h` sur `srv-N`.

## Utilisation avec TFC

Créez un workspace relié à ce dépôt (workflow par gestion de versions) et indiquez `tf` comme répertoire de travail Terraform (Terraform Working Directory). Définissez ensuite les variables dans le workspace :

| Variable | Type | Rôle |
|---|---|---|
| `do_token` | Terraform, sensible | Jeton d'API DigitalOcean |
| `root_password` | Terraform, sensible | Mot de passe du compte root, injecté dans les fichiers cloud-init |
| `webshell_password` | Terraform, sensible | Mot de passe du webshell (ttyd), communiqué aux participants |
| `domain_name` | Terraform | Zone DNS DigitalOcean qui reçoit les enregistrements |
| `tag_name` | Terraform | Nom du tag appliqué aux droplets |
| `group_count` | Terraform | Nombre d'environnements, animateur compris |
| `only-clt` | Terraform (booléen) | Si `true`, crée uniquement les machines clientes `clt-N`, sans les serveurs `srv-N` ni leurs enregistrements DNS. Convient aux journées qui ne déploient que des labs tenant sur `clt-N` (labs 10A, 10B et 11) |

La variable `only-clt` s'applique à tous les groupes du workspace : un même déploiement crée soit `clt-N` et `srv-N` pour chaque groupe (`false`, valeur par défaut), soit uniquement `clt-N` pour chaque groupe (`true`). Pour passer d'un mode à l'autre, changez la valeur dans le workspace puis appliquez : les serveurs `srv-N` et leurs enregistrements DNS sont alors créés ou détruits, les `clt-N` restent en place.

Les autres variables (`region_name`, `clt_size`, `srv_size`, `droplet_image`, `ssh_keys`, `vpc_base_range`) ont leur valeur dans `common.auto.tfvars`, que TFC charge automatiquement. Aucun secret ne doit être écrit dans ce dossier : le jeton et le mot de passe se saisissent uniquement dans les variables du workspace.

Les fichiers `cloud-init-clt.yaml` et `cloud-init-srv.yaml` restent en ASCII pur : les commentaires n'utilisent ni accents ni guillemets français. Un passage par TFC puis par l'API DigitalOcean a déjà réencodé ces fichiers en Latin-1, transformant `œ` en caractère de contrôle interdit par YAML et faisant échouer cloud-init. La règle évite de reproduire l'incident.

## Versions (vérifiées le 2026-11-19)

Les paquets apt (Docker, Ansible, Caddy, net-tools) sont installés sans épinglage de version : la dernière version des dépôts est utilisée à chaque création de machine. Les binaires téléchargés hors apt restent épinglés.

| Composant | Version vérifiée | Source |
|---|---|---|
| Image de droplet | Ubuntu 24.04 LTS (`ubuntu-24-04-x64`) | DigitalOcean |
| Docker Engine | 29.8.1 | dépôt officiel Docker |
| Ansible | core 2.16.3 | dépôt Ubuntu noble |
| ttyd | `1.7.7` | GitHub releases |
| Caddy | 2.11.9 | dépôt officiel Caddy |
| yq | `4.54.3` | GitHub releases |
| kubectl | `1.37.2` | dl.k8s.io |
| helm | `4.3.2` | get.helm.sh |
| kind | `0.33.0` | kind.sigs.k8s.io |

## Contrôle en local

```bash
cd tf
terraform init -backend=false
terraform validate
```
