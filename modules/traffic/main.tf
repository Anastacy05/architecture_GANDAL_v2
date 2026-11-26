# =========================================================================
# MODULE traffic  --  COMMENTE : en attente du travail de la cellule Traffic
#
# Perimetre cible : tout ce que la cellule Traffic deploie (sondes, collecteurs, tableaux de bord de la cellule Traffic)
# doit etre decrit ICI, pour qu'une reinstallation complete depuis ce depot les restaure sans geste manuel :
#   - les VM (une ou plusieurs par hote) sur le vnet TRAFFIC (10.30.7.0/24) ;
#   - leur configuration : cloud-init et fichiers deposes dans files/ (aucun secret en clair : variables) ;
#   - leurs ACL : regles pfSense dans modules/routeur/ansible/cells_rules.yml, et flux a ajouter a
#     local.links dans le main.tf racine ;
#   - si besoin, regles de trafic par VIF (modules/users_acl sert de modele).
#
# Adresses : .1 a .10 sont reservees aux routeurs ; les VM de la cellule commencent a .11.
# Passerelle des VM : script de failover (voir modules/services/failover.sh), meme mecanisme que svc-net.
#
# terraform {
#   required_providers { xenorchestra = { source = "vatesfr/xenorchestra", version = "~> 0.29.0" } }
# }
#
# data "xenorchestra_template" "debian" {
#   name_label = "Debian-Template-Base"
#   pool_id    = var.pool
# }
#
# data "xenorchestra_sr" "sr_local" {
#   name_label = "Local Storage"
#   pool_id    = var.pool
# }
#
# resource "xenorchestra_vm" "traffic" {
#   for_each   = { for i, h in var.hosts : tostring(i) => h }
#   name_label = "traffic-${each.key}"
#   host       = each.value
#   template   = data.xenorchestra_template.debian.id
#   cpus       = 2
#   memory_max = 2147483648
#
#   network {
#     network_id        = var.network_id
#     expected_ip_cidr  = var.vnet.ip
#   }
#
#   disk {
#     name_label = "traffic-${each.key}-disk"
#     sr_id      = data.xenorchestra_sr.sr_local.id
#     size       = 20 * 1024 * 1024 * 1024
#   }
#
#   cloud_config = templatefile("${path.module}/cloud-config.yaml.tftpl", {
#     node_id = each.key
#     # ... configuration propre a la cellule
#   })
# }
#
# output "ips" {
#   value = { for k, vm in xenorchestra_vm.traffic : k => vm.ipv4_addresses }
# }
