variable "pool" { type = string }

variable "hosts" {
  type = list(string)
}

variable "network_ids" {
  type = map(string)
}

# vnets : ce sont les pattes des pfSense (gestion en premier, voir main.tf)
variable "vnets" {
  type = map(object({
    ip     = string
    name   = string
    mac    = string
    ip_emi = string
    prefix = string
    role   = string
  }))
}

variable "router_macs" {
  type = map(map(string))
}

variable "bastion_wan_ip" {
  type = string
}

# --- Identifiants des deux OS (voir main.tf racine pour les valeurs d'usine et les verifications) ---

# Debian du bastion : premier saut du rebond
variable "bastion_ssh_user" { type = string }

variable "bastion_ssh_password" {
  type      = string
  sensitive = true
}

# pfSense : second saut. « root » = meme compte que l'admin web (uid 0), contrairement a « admin » qui
# est verrouille sur le menu console et casse les commandes non interactives d'Ansible.
variable "router_ssh_user" { type = string }

variable "router_ssh_password" {
  type      = string
  sensitive = true
}

variable "allowed_links" {
  type = map(list(string))
}

variable "dhcp_server_ips" { type = list(string) }

variable "dns_server_ips" { type = list(string) }

variable "dhcp_vnets_keys" { type = list(string) }

# IP du bastion sur GESTION : passerelle par defaut des pfSense (il fait le NAT vers Internet)
variable "bastion_gestion_ip" {
  type = string
}

# vnets dont les VM utilisent le failover : les routeurs doivent y repondre au ping
variable "failover_vnets" {
  type = list(string)
}

# MTU des interfaces pfSense (= MTU des vnets)
variable "mtu" {
  type = number
}

# vnet de synchronisation pfsync
variable "pfsync_vnet" {
  type = string
}
