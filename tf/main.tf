variable "region_name" {
  type = string
}
variable "domain_name" {
  type = string
}
variable "clt_size" {
  type = string
}
variable "srv_size" {
  type = string
}
variable "droplet_image" {
  type = string
}
variable "tag_name" {
  type = string
}

variable "ssh_keys" {
  default = []
}

variable "root_password" {
  type      = string
  sensitive = true
}

# Mot de passe du webshell (ttyd), communiqué aux participants.
variable "webshell_password" {
  type      = string
  sensitive = true
}

variable "group_count" {
  type = number
}

# Groupe sans serveur : seuls les droplets clt-N (et leurs enregistrements DNS,
# leur VPC et le tag) sont crees, sans aucun droplet srv-N ni enregistrement
# DNS srv-N. Utile pour les journees qui ne deploient que des labs sur clt-N
# (labs 10A, 10B et 11). Variable saisie dans le workspace Terraform Cloud.
variable "only-clt" {
  type        = bool
  default     = false
  description = "Si vrai, ne cree que les machines clientes clt-N, sans les serveurs srv-N"
}

# Plage IP dont chaque groupe tire son /24 (10.x.N.0/24 pour le groupe N).
variable "vpc_base_range" {
  type = string
}

resource "digitalocean_tag" "tag" {
  name = var.tag_name
}

# Un VPC par groupe : clt-N et srv-N d'un même groupe se voient sur le réseau
# privé, les groupes restent cloisonnés entre eux. Chaque groupe reçoit un
# /24 découpé depuis vpc_base_range (256 groupes au maximum).
resource "digitalocean_vpc" "group" {
  count    = var.group_count
  name     = "vpc-${count.index}"
  region   = var.region_name
  ip_range = cidrsubnet(var.vpc_base_range, 8, count.index)
}

# Machine clt-N : poste de travail des labs. Le cluster Kubernetes des labs
# suivants sera un cluster KinD sur cette machine, d'où 8 Go de RAM et un swap.
resource "digitalocean_droplet" "clt" {
  count      = var.group_count
  image      = var.droplet_image
  name       = "clt-${count.index}"
  region     = var.region_name
  size       = var.clt_size
  tags       = [digitalocean_tag.tag.id]
  vpc_uuid   = digitalocean_vpc.group[count.index].id
  monitoring = true
  ssh_keys   = var.ssh_keys
  user_data = templatefile("${path.module}/cloud-init-clt.yaml", {
    root_password         = var.root_password
    webshell_password     = var.webshell_password
    lab_id                = count.index
    lab_domain            = var.domain_name
    clt_machine           = "clt-${count.index}"
    srv_machine           = "srv-${count.index}"
  })
}

# Machine srv-N : serveur cible des labs (minimal, sans Docker). Aucune
# machine serveur n'est creee lorsque only-clt vaut true.
resource "digitalocean_droplet" "srv" {
  count      = var.only-clt ? 0 : var.group_count
  image      = var.droplet_image
  name       = "srv-${count.index}"
  region     = var.region_name
  size       = var.srv_size
  tags       = [digitalocean_tag.tag.id]
  vpc_uuid   = digitalocean_vpc.group[count.index].id
  monitoring = true
  ssh_keys   = var.ssh_keys
  user_data = templatefile("${path.module}/cloud-init-srv.yaml", {
    root_password         = var.root_password
    webshell_password     = var.webshell_password
    lab_id                = count.index
    lab_domain            = var.domain_name
    clt_machine           = "clt-${count.index}"
    srv_machine           = "srv-${count.index}"
  })
}

resource "digitalocean_record" "clt_dns" {
  provider = digitalocean.dns
  count    = var.group_count
  domain   = var.domain_name
  type     = "A"
  name     = "clt-${count.index}"
  value    = digitalocean_droplet.clt[count.index].ipv4_address
  # TTL court : les machines sont éphémères.
  ttl = 60
}

resource "digitalocean_record" "srv_dns" {
  provider   = digitalocean.dns
  depends_on = [digitalocean_record.clt_dns]
  count      = var.only-clt ? 0 : var.group_count
  domain     = var.domain_name
  type       = "A"
  name       = "srv-${count.index}"
  value      = digitalocean_droplet.srv[count.index].ipv4_address
  # TTL court : les machines sont éphémères.
  ttl = 60
}

resource "digitalocean_project" "training" {
  name        = "training"
  description = "Labs OpenTelemetry"
  environment = "Development"
  # Les VPC ne sont pas assignables à un projet (type de ressource non
  # accepté par l'API) ; seuls les droplets sont regroupés ici.
  resources = flatten([
    [for droplet in digitalocean_droplet.clt : droplet.urn],
    [for droplet in digitalocean_droplet.srv : droplet.urn],
  ])
}

output "clt_hosts" {
  value = [for i in range(var.group_count) : "clt-${i}.${var.domain_name}"]
}

output "srv_hosts" {
  value = var.only-clt ? [] : [for i in range(var.group_count) : "srv-${i}.${var.domain_name}"]
}
