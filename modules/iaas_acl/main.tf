# =========================================================================
# MODULE iaas_acl  --  COMMENTE : a activer quand la cellule Reseau / VNet livre ses regles
#
# Regles de trafic par VIF du vnet IAAS (SDN Controller de Xen Orchestra, via xo-cli).
# Entre deux VM d'un meme vnet, le trafic ne passe pas par pfSense : ces regles sont la SEULE barriere
# entre tenants. Elles doivent donc etre posees des la creation de la VIF (sinon la VM est presumee
# permissive). Voir le rapport (sections « Compromis » et « Automatisation par Terraform »).
#
# Jeu de regles d'une VIF de tenant (ordre logique ; l'arbitrage allow/deny est a valider par le scenario V10) :
#   1. autoriser DHCP (UDP 67/68) vers les adresses des svc-net
#   2. autoriser DNS (53) et NTP (123) vers le vnet SERVICES
#   3. autoriser le trafic vers les routeurs (passerelles, .1 a .10 du vnet IAAS)
#   4. autoriser SSH (22) et HTTP depuis le bastion : 10.30.0.21 (adresse du bastion sur GESTION, apres
#      masquerade ; voir modules/bastion)
#   5. autoriser le trafic de et vers le prefixe du tenant
#   6. refuser tout autre flux Est-Ouest
#
# terraform {
#   required_providers { xenorchestra = { source = "vatesfr/xenorchestra", version = "~> 0.29.0" } }
# }
#
# # Les VM users sont creees hors de ce depot (ou par le module d'une cellule) : on recoit leurs VIF.
# # var.users_vms = { "<nom-vm>" = { vif_id = "...", tenant_cidr = "10.30.64.0/24" } }
#
# resource "terraform_data" "rules" {
#   for_each = var.users_vms
#   input    = { vif = each.value.vif_id }            # conserve pour le provisioner de destruction
#   triggers_replace = {
#     vif    = each.value.vif_id
#     tenant = each.value.tenant_cidr
#   }
#
#   provisioner "local-exec" {
#     interpreter = ["/bin/bash", "-c"]
#     command     = <<-EOT
#       set -euo pipefail
#       # Les noms de parametres de sdnController.addRule sont a verifier :
#       #   xo-cli --list-commands | grep sdnController
#       xo-cli sdnController.addRule vifId=${each.value.vif_id} allow=true  direction=from protocol=UDP port=67 ipRange=...
#       # ... une commande par regle du jeu ci-dessus, la regle de refus en dernier
#     EOT
#   }
#   provisioner "local-exec" {
#     when        = destroy
#     interpreter = ["/bin/bash", "-c"]
#     command     = "xo-cli sdnController.deleteRule vifId=${self.input.vif} ..."
#   }
# }
