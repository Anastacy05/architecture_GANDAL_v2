variable pool { type = string }

# Hote du bastion unique (emilia)
variable host { 
  type = string
  default = "emilia" 
}

# Reseau GESTION
variable network_id { type = string }

variable gateway_number { type = number }

# MAC de la carte WAN (Pool-wide) du bastion : fixe, pour reserver son bail DHCP sur le routeur du datacenter
variable "wan_mac" { type = string }

# Numero d'hote du bastion sur GESTION (doit etre > gateway_number : .1 a .gateway_number sont aux routeurs)
variable "gestion_host_number" {
  type = number
  validation {
    condition     = var.gestion_host_number > var.gateway_number
    error_message = "gestion_host_number doit etre superieur a gateway_number (plage des routeurs)."
  }
}

variable gestion_cidr { type = string }

variable internal_cidr { type = string }

# MAC de chaque routeur pfSense sur GESTION (cle = numero de noeud)
variable "router_gestion_macs" {
  type = map(string)
}

# Reseaux internes joignables depuis le Pool-wide (navigateur vers les VM des projets utilisateurs : vnets IAAS et PAAS, sans SSH).
# Le bastion les traduit (masquerade) : les VM voient l'IP du bastion sur gestion.
variable "wan_access_cidrs" {
  type    = list(string)
  default = []
}

# Ports TCP de destination ouverts vers ces reseaux (syntaxe nftables : "1-65535" ou "{ 80, 443, 8000-8999 }")
variable "wan_access_dports" {
  type    = string
  default = "1-65535"
}
