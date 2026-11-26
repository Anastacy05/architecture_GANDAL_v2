terraform {
  required_providers {
    xenorchestra = {
      source  = "vatesfr/xenorchestra"
      version = "~> 0.29.0"
    }
  }
}


# =========================================================================
# CONNEXION XEN ORCHESTRA
#   Valeurs de labo par defaut : A CHANGER (export TF_VAR_xo_password='...').
#   xo-cli (modules/vnets) a sa propre session : `xo-cli register <url> <user>` sur le meme XO.
# =========================================================================

variable "xo_url" {
  type    = string
  default = "ws://127.0.0.1:100"
}

variable "xo_username" {
  type    = string
  default = "admin@admin.net"
}

variable "xo_password" {
  type      = string
  sensitive = true
  default   = "admin"
}

provider "xenorchestra" {
  url      = var.xo_url
  username = var.xo_username
  password = var.xo_password
  insecure = true
}


# =========================================================================
# RESSOURCES XCP-ng EXISTANTES
# =========================================================================

data "xenorchestra_pool" "pool" {
  name_label = "Pool"
}


# =========================================================================
# SECRETS ET IDENTIFIANTS DES DEUX OS (jamais ecrits dans le depot)
#
#  Debian (bastion) : utilisateur du template Debian-Template-Base.
#    export TF_VAR_bastion_ssh_password='...'
#  pfSense : le MOT DE PASSE D'USINE est admin / pfsense (pas admin / admin).
#    L'utilisateur 'admin' est verrouille sur le menu console de pfSense : Ansible doit se connecter
#    en 'root' (meme compte, meme mot de passe que l'admin de l'interface web).
#    export TF_VAR_router_ssh_password='...'   # mot de passe REEL de votre PfSense-Template-Base
#
#  Verifier a la main, avant tout apply (depuis la machine Terraform, bastion deja demarre) :
#    ssh -J <bastion_ssh_user>@<IP WAN du bastion> root@10.30.0.1 id
#    -> doit afficher uid=0(root). Sinon : mauvais mot de passe, ou SSH non active sur le template.
# =========================================================================

variable "bastion_ssh_user" {
  type    = string
  default = "gandaladm"
}

variable "bastion_ssh_password" {
  type      = string
  sensitive = true
}

variable "router_ssh_user" {
  type    = string
  default = "root"
}

variable "router_ssh_password" {
  type      = string
  sensitive = true
}

# Secrets des svc-net (valeurs par defaut = placeholders de l'equipe : A CHANGER)
#   export TF_VAR_netbox_superuser_password='...'  TF_VAR_netbox_api_token='...'  TF_VAR_kea_api_password='...'
variable "netbox_superuser_password" {
  type      = string
  sensitive = true
  default   = "ChangeMeInProduction!"
}

variable "netbox_api_token" {
  type      = string
  sensitive = true
  default   = "0123456789abcdef0123456789abcdef01234567"
}

variable "kea_api_password" {
  type      = string
  sensitive = true
  default   = "ChangeMeKeaPass"
}


# =========================================================================
# VALEURS ET LISTES
# =========================================================================

locals {

  internal_cidr = "10.30.0.0/16"

  hosts_name = ["emilia", "jade", "rem"]

  tunnel_pif_device = "eth0"
  tunnel_pif_vlan   = -1

  # IP .1 a .10 de chaque vnet : reservees aux routeurs (pfSense .(noeud+1)) et aux candidats du failover.
  # Cette reservation est tenue par la cellule Reseau (IPAM) : trois sont utilisees (une par machine physique).
  # IP .11 et + : VM d'infra posees sur le vnet (bastion sur gestion, svc-net sur services) et pool DHCP.
  gateway_number = 10

  # 1 VM svc-net par hote (bind9 + Kea + NetBox + agent reseau) sur SERVICES : .11, .12, .13...
  svc_net_ips = [
    for n in range(length(local.hosts_name)) :
    cidrhost(local.vnets["services"].ip, local.gateway_number + n + 1)
  ]
  # DNS et DHCP tournent sur les memes VM : svc-net-0 = maitre DNS / primary Kea, svc-net-1 = standby Kea,
  # les suivants = esclaves DNS / backup Kea
  dns_ips  = local.svc_net_ips
  dhcp_ips = local.svc_net_ips

  # MTU des reseaux prives VXLAN : l'encapsulation ajoute ~50 octets, le switch physique reste a 1500.
  # Applique aux vnets (XO), aux interfaces pfSense et au DHCP (option 26) pour que tout le monde soit d'accord.
  mtu = 1450

  # Reseaux prives VXLAN du pool (un pfSense par hote a une patte dans CHACUN d'eux).
  # Seuls les reseaux des schemas d'architecture sont conserves : GESTION + 7 vnets.
  # Prefixes = plan d'adressage du rapport (tableau « Plan unifie »).
  vnets = {
    gestion = {
      ip     = "10.30.0.0/24"
      name   = "GESTION"
      mac    = "02:00:00:00:00:00"
      ip_emi = "10.30.0.1"
      prefix = "24"
      role   = "gestion"
    }
    stockage = {
      ip     = "10.30.1.0/24"
      name   = "STOCKAGE"
      mac    = "02:00:00:00:00:01"
      ip_emi = "10.30.1.1"
      prefix = "24"
      role   = "stockage"
    }
    services = {
      ip     = "10.30.4.0/24"
      name   = "SERVICES"
      mac    = "02:00:00:00:00:03"
      ip_emi = "10.30.4.1"
      prefix = "24"
      role   = "services"
    }
    monitoring = {
      ip     = "10.30.5.0/24"
      name   = "MONITORING"
      mac    = "02:00:00:00:00:04"
      ip_emi = "10.30.5.1"
      prefix = "24"
      role   = "monitoring"
    }
    # PAAS : projets utilisateurs sur une VM Kubernetes (un namespace par projet). Prend la ligne « Backend »
    # (10.30.6.0/24) du plan du rapport. DHCP Kea oui ; la correspondance namespace <-> adresse / tenant reste
    # A DEFINIR (voir README, « Points a definir »).
    paas = {
      ip     = "10.30.6.0/24"
      name   = "PAAS"
      mac    = "02:00:00:00:00:0c"
      ip_emi = "10.30.6.1"
      prefix = "24"
      role   = "paas"
    }
    traffic = {
      ip     = "10.30.10.0/24"
      name   = "TRAFFIC"
      mac    = "02:00:00:00:00:07"
      ip_emi = "10.30.10.1"
      prefix = "24"
      role   = "traffic"
    }
    # DMZ VPN : passerelles VPN, reverse proxy ET clients VPN (admin et utilisateurs : ils recoivent leur IP ici a
    # la connexion au portail). /26 = les 4 blocs /28 du plan du rapport :
    #   .1-.10 routeurs ; .11-.14 passerelles VPN / reverse proxy ; pool user .17-.30 ; pool admin .33-.46 ;
    #   pool site-a-site .49-.62. La repartition fine est a la cellule VPN. Capacite : 14 clients par pool.
    dmz-vpn = {
      ip     = "10.30.16.0/26"
      name   = "DMZ VPN"
      mac    = "02:00:00:00:00:08"
      ip_emi = "10.30.16.1"
      prefix = "26"
      role   = "dmz-vpn"
    }
    # IAAS / TENANTS / USERS : UN SEUL vnet pour toutes les VM users, sur tous les hotes. IAAS et PAAS portent
    # tous deux les projets des utilisateurs, d'ou le nom IAAS. L'isolation entre tenants n'est plus faite par
    # des routeurs mais par les regles de trafic par VIF (modules/iaas_acl, a venir).
    iaas = {
      ip     = "10.30.64.0/18"
      name   = "IAAS"
      mac    = "02:00:00:00:00:0d"
      ip_emi = "10.30.64.1"
      prefix = "18"
      role   = "iaas"
    }
  }

  # vnets pour lesquels Kea sert des baux (les routeurs relaient le DHCP ; gestion = dnsmasq du bastion,
  # services = les serveurs eux-memes, traffic et dmz-vpn = adresses fixes)
  dhcp_vnets = {
    for k, v in local.vnets : k => v
    if contains(["iaas", "stockage", "monitoring", "paas"], v.role)
  }

  # MAC unique de chaque routeur sur chaque vnet : on remplace le 5e octet de la
  # MAC du vnet par le numero de noeud (sinon 3 routeurs auraient la meme MAC
  # sur le meme vnet).
  router_macs = {
    for n in range(length(local.hosts_name)) : tostring(n) => {
      for k, v in local.vnets : k => join(":", concat(
        slice(split(":", v.mac), 0, 4),
        [format("%02x", n)],
        slice(split(":", v.mac), 5, 6)
      ))
    }
  }

  # Flux autorises sans restriction de port (l'acces a Internet, le ping des routeurs et les reponses
  # DHCP sont geres a part, dans le playbook). Entre deux VM d'un MEME vnet, le trafic ne passe pas par
  # pfSense : il est filtre par les regles de trafic par VIF.
  links = concat(
    # gestion <-> tous les vnets, SAUF que dmz-vpn ne peut pas initier vers gestion (ses clients VPN y sont)
    [for k in keys(local.vnets) : { from = k, to = "gestion" } if !contains(["gestion", "dmz-vpn"], k)],
    [for k in keys(local.vnets) : { from = "gestion", to = k } if k != "gestion"],
    # tous les vnets -> services (DNS, DHCP, NetBox...), dmz-vpn compris
    [for k in keys(local.vnets) : { from = k, to = "services" } if k != "services"],
    # monitoring et traffic surveillent tout, et tout leur repond ; la DMZ VPN n'initie pas vers eux
    [for k in keys(local.vnets) : { from = k, to = "monitoring" } if !contains(["monitoring", "dmz-vpn"], k)],
    [for k in keys(local.vnets) : { from = "monitoring", to = k } if k != "monitoring"],
    [for k in keys(local.vnets) : { from = k, to = "traffic" } if !contains(["traffic", "dmz-vpn"], k)],
    [for k in keys(local.vnets) : { from = "traffic", to = k } if k != "traffic"],

    # --- A DEFINIR avec les cellules (decommenter et adapter) -------------------------------------
    # DMZ VPN : des clients VPN (simples utilisateurs ET administrateurs) y vivent. Par defaut elle n'initie
    # rien vers l'interieur, sauf vers services. Les flux dont les clients ont besoin sont a poser avec la
    # cellule VPN, ideal par pool (user / admin) plutot que pour tout le vnet :
    # [{ from = "dmz-vpn", to = "iaas"    }, { from = "iaas",    to = "dmz-vpn" }],
    # [{ from = "dmz-vpn", to = "paas"    }, { from = "paas",    to = "dmz-vpn" }],
    # [{ from = "dmz-vpn", to = "gestion" }],     # administrateurs : a restreindre au pool admin (.33-.46)
    # Flux issus des anciens reseaux (stockage, backend, ia) : a rediscuter avec les equipes concernees.
    # [{ from = "iaas",    to = "stockage" }, { from = "stockage", to = "iaas" }],
    # [{ from = "paas",    to = "stockage" }, { from = "stockage", to = "paas" }],
  )

  # pour chaque vnet : vnets joignables sans restriction de port
  allowed_links = {
    for k in keys(local.vnets) : k => distinct([for l in local.links : l.to if l.from == k])
  }

  # vnets dont les VM utilisent le script de failover (donc doivent pouvoir pinger les routeurs).
  # Tous : y compris IAAS, dont les VM cherchent la passerelle de leur noeud.
  failover_vnets = keys(local.vnets)

  # vnet sur lequel les pfSense synchronisent leurs etats (pfsync, multicast entre tous les routeurs)
  pfsync_vnet = "gestion"
}

data "xenorchestra_host" "hosts" {
  for_each   = toset(local.hosts_name)
  name_label = each.value
}

locals {
  hosts_ids = [for name in local.hosts_name : data.xenorchestra_host.hosts[name].id]

  # LE bastion unique, sur emilia
  bastion_host = data.xenorchestra_host.hosts["emilia"].id
}

check "capacity" {
  assert {
    # un pfSense (.1+) par hote dans la plage reservee aux routeurs
    condition     = length(local.hosts_name) <= local.gateway_number
    error_message = "Plus d'hotes que d'IP reservees aux routeurs (gateway_number)."
  }
}

# PIF des tunnels : celle du premier hôte (une par pool suffit, XO s'en sert pour déterminer le réseau
# physique commun à tous les hôtes)
data "xenorchestra_pif" "tunnel" {
  device  = local.tunnel_pif_device
  vlan    = local.tunnel_pif_vlan
  host_id = local.hosts_ids[0]
}

# Vérifie que cette PIF appartient bien à « Pool-wide network 0 » (avertit sans bloquer)
data "xenorchestra_network" "pool_network" {
  name_label = "Pool-wide network 0"
}

check "tunnel_pif" {
  assert {
    condition     = data.xenorchestra_pif.tunnel.network == data.xenorchestra_network.pool_network.id
    error_message = "La PIF des tunnels (device, vlan, hôte) n'appartient pas à « Pool-wide network 0 »."
  }
}


# =========================================================================
# APPEL AUX MODULES
# =========================================================================

module "vnets" {
  source  = "./modules/vnets"
  pool    = data.xenorchestra_pool.pool.id
  vnets   = { for k, v in local.vnets : k => { name = v.name } }
  pif_ids = [data.xenorchestra_pif.tunnel.id]
  mtu     = local.mtu
}

module "bastion" {
  source         = "./modules/bastion"
  pool           = data.xenorchestra_pool.pool.id
  host           = local.bastion_host
  network_id     = module.vnets.ids["gestion"]
  gateway_number = local.gateway_number
  gestion_cidr   = local.vnets["gestion"].ip
  # adresse du bastion sur GESTION : .21 comme dans le plan du rapport
  gestion_host_number = 21
  # MAC fixe de la carte WAN du bastion (reservation du bail DHCP sur le routeur du datacenter)
  wan_mac = "02:00:00:00:ff:01"
  internal_cidr  = local.internal_cidr
  # le navigateur (Pool-wide) atteint les VM des projets utilisateurs, en TCP : vnets IAAS et PAAS
  wan_access_cidrs    = [local.vnets["iaas"].ip, local.vnets["paas"].ip]
  router_gestion_macs = { for n, m in local.router_macs : n => m["gestion"] }
}

module "routeur" {
  source      = "./modules/routeur"
  pool        = data.xenorchestra_pool.pool.id
  hosts       = local.hosts_ids
  network_ids = module.vnets.ids
  # pfSense : une patte dans chacun des vnets (gestion en premiere)
  vnets                = local.vnets
  router_macs          = local.router_macs
  bastion_wan_ip       = module.bastion.wan_ip
  bastion_gestion_ip   = module.bastion.gestion_ip
  failover_vnets       = local.failover_vnets
  pfsync_vnet          = local.pfsync_vnet
  bastion_ssh_user     = var.bastion_ssh_user
  bastion_ssh_password = var.bastion_ssh_password
  router_ssh_user      = var.router_ssh_user
  router_ssh_password  = var.router_ssh_password
  allowed_links        = local.allowed_links
  dhcp_server_ips      = local.dhcp_ips
  dns_server_ips       = local.dns_ips
  dhcp_vnets_keys      = keys(local.dhcp_vnets)
  mtu                  = local.mtu
}

module "services" {
  source                    = "./modules/services"
  pool                      = data.xenorchestra_pool.pool.id
  hosts                     = local.hosts_ids
  network_id                = module.vnets.ids["services"]
  dhcp_vnets                = local.dhcp_vnets
  all_vnets                 = local.vnets
  gateway_number            = local.gateway_number
  gateways_cidr             = local.vnets["services"].ip
  svc_net_ips               = local.svc_net_ips
  netbox_superuser_password = var.netbox_superuser_password
  netbox_api_token          = var.netbox_api_token
  kea_api_password          = var.kea_api_password
  mtu                       = local.mtu
}


# =========================================================================
# CELLULES A INTEGRER (perimetre cible : tout reinstaller depuis ce depot apres un sinistre)
#   Decommenter au fur et a mesure que chaque cellule livre son travail. Voir README.md,
#   section « Perimetre cible et reprise apres sinistre ».
# =========================================================================

# module "iaas_acl" {        # regles de trafic par VIF du vnet IAAS (SDN Controller) : cellule Reseau / VNet
#   source = "./modules/iaas_acl"
#   ...
# }

# module "traffic" {         # VM, configuration et ACL de la cellule Traffic
#   source = "./modules/traffic"
#   pool       = data.xenorchestra_pool.pool.id
#   hosts      = local.hosts_ids
#   network_id = module.vnets.ids["traffic"]
#   vnet       = local.vnets["traffic"]
#   gateway_number = local.gateway_number
#   ...
# }

# module "vpn" {             # VM, configuration et ACL de la cellule VPN (dans DMZ VPN)
#   source = "./modules/vpn"
#   pool       = data.xenorchestra_pool.pool.id
#   hosts      = local.hosts_ids
#   network_id = module.vnets.ids["dmz-vpn"]
#   vnet       = local.vnets["dmz-vpn"]
#   gateway_number = local.gateway_number
#   ...
# }


# =========================================================================
# SORTIES
# =========================================================================

# Ou creer les VM users : un seul vnet IAAS pour tous les hotes. Chaque VM utilise le script de failover
# (passerelle de son noeud = routeur .(noeud+1), puis les autres routeurs de .1 a .gateway_number).
output "iaas_vnet" {
  value = {
    network = local.vnets["iaas"].name
    cidr    = local.vnets["iaas"].ip
    mtu     = local.mtu
    gateways        = [for n in range(length(local.hosts_name)) : cidrhost(local.vnets["iaas"].ip, n + 1)]
    gateway_by_host = { for n, h in local.hosts_name : h => cidrhost(local.vnets["iaas"].ip, n + 1) }
    dhcp     = "relais pfSense vers Kea (pool .11 a la fin du vnet)"
    failover = "oui : /etc/failover/gateways-list = .1 a .${local.gateway_number}, node-id = numero du noeud"
  }
}

# Adresse a donner comme passerelle aux machines du Pool-wide pour joindre les VM IAAS et PAAS (voir ROUTES.md)
output "bastion" {
  value = {
    wan_ip     = module.bastion.wan_ip
    wan_mac    = "02:00:00:00:ff:01"
    gestion_ip = module.bastion.gestion_ip
    routes     = [for k in ["iaas", "paas"] : "${local.vnets[k].ip} via ${module.bastion.wan_ip}"]
  }
}
