terraform {
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = ">= 2.8.0"
    }
  }
}

variable "do_token" {}

provider "digitalocean" {
  token = var.do_token
  ## TO BE DEFINED IN VARIABLES SETTINGS OF THE TERRAFORM WORSKPACE, AS do_token
}

# Instance du provider dédiée aux enregistrements DNS, cadencée à 1 requête/s
# (burst 1) pour éviter les deadlocks MySQL côté API DigitalOcean (HTTP 422,
# Error 1213) lors de créations ou suppressions simultanées sur la même zone.
provider "digitalocean" {
  alias               = "dns"
  token               = var.do_token
  requests_per_second = 1
}