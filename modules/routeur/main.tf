terraform {
  required_providers {
    xenorchestra = {
      source  = "vatesfr/xenorchestra"
      version = "~> 0.29.0"
    }
  }
}

# =========================================================================
# RESSOURCES XCP-ng EXISTANTES
# =========================================================================

data "xenorchestra_template" "pfsense" {
  name_label = "PfSense-Template-Base"
  pool_id    = var.pool
}

data "xenorchestra_sr" "sr_local" {
  name_label = "Local Storage"
  pool_id    = var.pool
}

# =========================================================================
# LOCALS
# =========================================================================

locals {
  nodes = { for i, h in var.hosts : tostring(i) => h }

  infra_keys = keys(var.vnets)

  # Tous les vnets sauf gestion (declare en premier : c'est la 1re patte, celle qui obtient son IP
  # du DHCP du bastion unique au premier demarrage)
  other_vnets = { for k, v in var.vnets : k => v if k != "gestion" }

  # Config de chaque routeur, passee a Ansible : IP = .(noeud+1) sur CHAQUE vnet
  router_configs = {
    for n, _ in local.nodes : n => [
      for k, v in var.vnets : {
        name = v.name
        # Description de l'interface pfSense : le module pfsense_interface n'accepte que [a-zA-Z0-9_]
        # (« DMZ VPN » avec son espace ferait echouer le playbook)
        iface  = replace(v.name, " ", "_")
        role   = v.role
        mac    = var.router_macs[n][k]
        ip     = cidrhost(v.ip, tonumber(n) + 1)
        prefix = v.prefix
        net    = v.ip
        # destinations : une regle par reseau autorise (matrice des flux)
        allow_to = [for d in var.allowed_links[k] : var.vnets[d].ip if contains(local.infra_keys, d)]
        # les VM de ce vnet utilisent le failover : le routeur doit repondre au ping
        mtu  = var.mtu
        ping = contains(var.failover_vnets, k)
        dhcp = contains(var.dhcp_vnets_keys, k)
      }
    ]
  }

  # Config commune a tous les routeurs : pfsync, passerelle par defaut (bastion)
  system_config = {
    pfsync_iface  = replace(var.vnets[var.pfsync_vnet].name, " ", "_")
    gestion_iface = replace(var.vnets["gestion"].name, " ", "_")
    bastion_ip    = var.bastion_gestion_ip
  }

  # IP du routeur sur GESTION : c'est par la que Ansible le joint (via le bastion unique)
  gestion_ips = {
    for n, _ in local.nodes : n => cidrhost(var.vnets["gestion"].ip, tonumber(n) + 1)
  }
}


# =========================================================================
# VM ROUTEUR : un pfSense par hote, une patte dans chaque vnet
# =========================================================================

resource "xenorchestra_vm" "vm_routeur" {
  for_each         = local.nodes
  name_label       = "Pfsense-${each.key}"
  name_description = "VM RouteurPfsense créée avec Terraform"
  host             = each.value

  template          = data.xenorchestra_template.pfsense.id
  cpus              = 2
  memory_max        = 1073741824
  hvm_boot_firmware = "bios"

  # 1re patte = GESTION : DHCP du bastion d'emilia, puis joignable par Ansible
  network {
    network_id  = var.network_ids["gestion"]
    mac_address = var.router_macs[each.key]["gestion"]
  }
  dynamic "network" {
    for_each = local.other_vnets
    iterator = vn
    content {
      network_id  = var.network_ids[vn.key]
      mac_address = var.router_macs[each.key][vn.key]
    }
  }

  disk {
    name_label = "PfSense-${each.key}-disk"
    sr_id      = data.xenorchestra_sr.sr_local.id
    size       = 20 * 1024 * 1024 * 1024
  }
}

# =========================================================================
# PROVISIONING ANSIBLE (via le bastion)
# =========================================================================

resource "terraform_data" "ansible_provisioning" {
  for_each   = local.nodes
  depends_on = [xenorchestra_vm.vm_routeur]

  triggers_replace = {
    vm      = xenorchestra_vm.vm_routeur[each.key].id
    configs = sha1(jsonencode(local.router_configs[each.key]))
    system  = sha1(jsonencode(local.system_config))
    dhcp    = join(",", var.dhcp_server_ips)
    dns     = join(",", var.dns_server_ips)
    # le contenu du playbook et des modeles : une modification relance la configuration
    playbook = sha1(join("", [
      file("${path.module}/ansible/playbook.yml"),
      file("${path.module}/ansible/templates/enable_dhcp_relay.php.j2"),
      file("${path.module}/ansible/templates/configure_router_system.php.j2"),
      file("${path.module}/ansible/cells_rules.yml"),
    ]))
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    # Un inventaire par noeud : les runs tournent en parallele dans le meme dossier.
    #
    # REBOND (equivalent de ProxyJump) : Terraform -> bastion (Debian, mot de passe A) -> pfSense (mot de passe B).
    # Les deux mots de passe sont differents : on ne peut pas utiliser « ssh -J » (sshpass repondrait le meme
    # mot de passe aux deux sauts). Le saut du bastion est donc un ProxyCommand avec SON sshpass, et le mot
    # de passe du routeur est fourni par Ansible (sshpass, voir playbook).
    #  - « env -u SSH_ASKPASS... » : ansible-core >= 2.19 fournit le mot de passe via SSH_ASKPASS ; sans cette
    #    precaution, le ssh interne herite de cette variable et envoie le mot de passe du ROUTEUR au bastion
    #    (echec : « Connection closed by UNKNOWN port 65535 »).
    #  - le mot de passe du bastion est ecrit dans un fichier 0600 temporaire, jamais dans la ligne de commande.
    #  - ni mot de passe ni secret dans l'inventaire.
    command = <<-EOT
      set -euo pipefail
      umask 077
      PASSFILE=$(mktemp)
      trap 'rm -f "$PASSFILE" inventory-${each.key}.ini' EXIT
      printf '%s' "$BASTION_SSH_PASSWORD" > "$PASSFILE"

      # Verification du 1er saut AVANT Ansible : Ansible masque la cause d'un echec du rebond
      # (« Connection closed by UNKNOWN port 65535 » quel que soit le probleme).
      BASTION_OPTS="-o LogLevel=ERROR -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 -o ConnectTimeout=15"
      if ! env -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE sshpass -f "$PASSFILE" ssh $BASTION_OPTS "$BASTION_SSH_USER@$BASTION_IP" true; then
        echo "ERREUR : connexion SSH impossible au bastion ($BASTION_SSH_USER@$BASTION_IP)." >&2
        echo "  - verifier TF_VAR_bastion_ssh_user et TF_VAR_bastion_ssh_password (compte du template Debian-Template-Base)" >&2
        echo "  - le template doit autoriser l'authentification SSH par mot de passe" >&2
        exit 1
      fi

      PROXY="env -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE sshpass -f $PASSFILE ssh -W %h:%p -o LogLevel=ERROR -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 $BASTION_SSH_USER@$BASTION_IP"
      printf '[pfsense]\nrouter ansible_host=%s ansible_user=%s ansible_ssh_common_args=%s\n' \
        "$ROUTER_IP" "$ROUTER_SSH_USER" "'-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ProxyCommand=\"$PROXY\"'" > inventory-${each.key}.ini
      ansible-playbook -i inventory-${each.key}.ini playbook.yml
    EOT

    working_dir = "${path.module}/ansible"

    environment = {
      ROUTER_IP                     = local.gestion_ips[each.key]
      VNET_CONFIGS_JSON             = jsonencode(local.router_configs[each.key])
      SYSTEM_CONFIG_JSON            = jsonencode(local.system_config)
      DHCP_SERVER_IP                = join(",", var.dhcp_server_ips)
      DNS_SERVERS                   = join(",", var.dns_server_ips)
      BASTION_IP                    = var.bastion_wan_ip
      BASTION_SSH_USER              = var.bastion_ssh_user
      BASTION_SSH_PASSWORD          = var.bastion_ssh_password
      ROUTER_SSH_USER               = var.router_ssh_user
      ROUTER_SSH_PASSWORD           = var.router_ssh_password
      ANSIBLE_SSH_PASSWORD_MECHANISM = "sshpass"
    }
  }
}

# =========================================================================
# SORTIES
# =========================================================================

output "ids" {
  value = { for k, vm in xenorchestra_vm.vm_routeur : k => vm.id }
}

output "gestion_ips" {
  value = local.gestion_ips
}
