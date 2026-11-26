variable pool { type = string }

variable vnets {
    type = map(object({
        name = string
    }))
} 

variable "pif_ids" {
  description = "PIF sur laquelle passent les tunnels (physique, VLAN ou bond, avec une IP). Une par pool."
  type        = list(string)
}

# MTU des reseaux prives. VXLAN ajoute ~50 octets d'en-tete et le switch physique reste a 1500 : 1450.
# (symptome d'un MTU trop grand : le ping passe, SSH ou les transferts bloquent). Valeur fixee par le main.tf racine.
variable "mtu" {
  type    = number
  default = 1450
}
