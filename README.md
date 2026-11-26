# Architecture du datacenter (Terraform + Ansible sur XCP-ng / Xen Orchestra)

Un pool XCP-ng de N hôtes (`hosts_name`, par défaut **emilia, jade, rem**). Tout ce qui est « par nœud » suit `length(hosts_name)` : aucun nombre d'hôtes n'est écrit en dur.

## Vue d'ensemble

| Élément | Combien | Rôle |
|---|---|---|
| Bastion | 1, sur emilia | 2 pattes : Pool-wide (WAN, DHCP) et GESTION. DHCP de gestion pour les pfSense, NAT vers Internet, SSH par rebond et relais HTTP vers les VM users |
| pfSense | 1 par hôte | Routeur et pare-feu : **une patte dans chaque vnet** (8 au total, gestion comprise). États synchronisés par pfsync |
| svc-net | 1 par hôte | bind9, Kea, NetBox (+ agent réseau, hors de ce dépôt) |
| Vnet IAAS (« IAAS / TENANTS / USERS ») | 1 pour tout le pool | Toutes les VM users, sur tous les hôtes. Isolation entre tenants par règles de trafic par VIF (`modules/iaas_acl`, à venir). IAAS et PAAS portent tous deux les projets des utilisateurs |

Les VM utilisent un **script de failover** : elles cherchent la passerelle de leur nœud (routeur `.(nœud+1)`) et basculent sur un autre routeur de la plage `.1` à `.10` si elle tombe. Détail dans `ROUTES.md`.

Plus de VM alpine ni de réseau par tenant : un seul vnet IAAS et des routeurs qui ont une patte partout.

## Réseaux (ceux des schémas d'architecture uniquement, prefixes du plan d'adressage du rapport)

| Vnet | CIDR | Rôle |
|---|---|---|
| GESTION | 10.30.0.0/24 | routeurs, bastion (`.21`), pfsync |
| STOCKAGE | 10.30.1.0/24 | DHCP Kea |
| SERVICES | 10.30.4.0/24 | svc-net (`.11`, `.12`, `.13`) |
| MONITORING | 10.30.5.0/24 | DHCP Kea |
| PAAS | 10.30.6.0/24 | VM Kubernetes des projets utilisateurs (un namespace par projet), DHCP Kea. Prend la ligne « Backend » du plan |
| TRAFFIC | 10.30.10.0/24 | cellule Traffic (adresses fixes) |
| DMZ VPN | 10.30.16.0/26 | cellule VPN : passerelles VPN et reverse proxy (`.11` à `.14`) et **clients VPN** (admin et utilisateurs), qui reçoivent leur IP ici à la connexion au portail |
| IAAS | 10.30.64.0/18 | VM users, DHCP Kea (relais pfSense) |

Dans chaque vnet : **`.1` à `.10` réservées aux routeurs** (trois utilisées, une par machine physique), pool DHCP de `.11` à la fin du vnet. L'attribution des adresses relève de la cellule Réseau (IPAM) ; ce dépôt consomme le plan.

## Arborescence

```
main.tf                  racine : identifiants, locals (vnets, matrice de flux), appels de modules, sorties
modules/vnets            réseaux privés VXLAN (SDN Controller, via xo-cli)
modules/bastion          bastion unique : dnsmasq (DHCP gestion), NAT, failover, SSH (mot de passe + rebond)
modules/routeur          VM pfSense + playbook Ansible (interfaces, relais DHCP, pfsync, règles)
modules/services         svc-net
modules/iaas_acl         (commenté) règles de trafic par VIF du vnet IAAS
modules/traffic          (commenté) VM, configuration et ACL de la cellule Traffic
modules/vpn              (commenté) VM, configuration et ACL de la cellule VPN
```

## Périmètre cible et reprise après sinistre

**Objectif final : ce dépôt contient la totalité du travail de toutes les cellules**, pour qu'une réinstallation complète (après un sinistre, ou pour repartir de zéro) se fasse par un seul `terraform apply` : réseaux, VM, configurations et ACL de chaque cellule.

| Élément | Cellule | État | Où |
|---|---|---|---|
| Réseaux VXLAN, routeurs pfSense, bastion, svc-net | Réseau / VNet | **fait** | `modules/vnets`, `routeur`, `bastion`, `services` |
| Règles de trafic par VIF du vnet IAAS | Réseau / VNet | à faire | `modules/iaas_acl` (commenté) |
| VM, configuration et ACL | Traffic | **en attente de la cellule** | `modules/traffic` (commenté), `routeur/ansible/cells_rules.yml` |
| VM, configuration et ACL | VPN | **en attente de la cellule** | `modules/vpn` (commenté), `routeur/ansible/cells_rules.yml` |

Chaque module commenté décrit ce que la cellule doit y déposer (VM, cloud-init, fichiers de configuration, règles). Pour intégrer une cellule : remplir son module, décommenter son appel dans `main.tf` et, si besoin, les flux dans `local.links`. Les ACL pfSense d'une cellule vont dans `cells_rules.yml` ; les remplir relance la configuration des routeurs.

Hors dépôt (prérequis à garder à jour) : les templates `Debian-Template-Base` et `PfSense-Template-Base`, et Xen Orchestra lui-même.

## Prérequis

- Terraform >= 1.5 (blocs `check`), provider `vatesfr/xenorchestra ~> 0.29.0`.
- Sur la machine qui lance Terraform : `ansible-playbook`, la collection `pfsensible.core` (`ansible-galaxy collection install pfsensible.core`), `sshpass` et `xo-cli` (enregistré : `xo-cli register <url> <user>`).
- Dans Xen Orchestra : un pool nommé `Pool`, le stockage `Local Storage`, le réseau `Pool-wide network 0` (WAN du bastion) et les templates :
  - `Debian-Template-Base` (cloud-init + ssh, accès Internet pour `apt`) : bastion, svc-net ;
  - `PfSense-Template-Base` : routeurs. **Sa première interface doit obtenir son IP par DHCP et SSH doit être activé.**

## Identifiants des deux OS (à vérifier avant le premier `apply`)

| OS | Compte | Mot de passe | Remarque |
|---|---|---|---|
| Debian (bastion) | `bastion_ssh_user` (défaut `gandaladm`) | `TF_VAR_bastion_ssh_password` | Le compte et le mot de passe sont ceux **du template** : le cloud-init du bastion ne crée aucun utilisateur. Le README précédent disait `debian` : à confirmer sur le template. |
| pfSense | `router_ssh_user` (défaut **`root`**) | `TF_VAR_router_ssh_password` | Le mot de passe **d'usine** pfSense est `admin` / `pfsense` (et non `admin` / `admin`). Utiliser le mot de passe réel du template. |

Pourquoi `root` pour pfSense : l'utilisateur `admin` y est verrouillé sur le menu console, ce qui casse les commandes non interactives et les transferts d'Ansible. `root` est le même compte (uid 0) avec le même mot de passe que l'admin web, et les modules `pfsensible.core` doivent tourner en root (pas de `sudo` par défaut, donc pas de `become`).

Vérification à la main, bastion démarré, avant tout `apply` des routeurs :

```bash
ssh -J gandaladm@<IP WAN du bastion> root@10.30.0.1 id      # doit afficher uid=0(root)
```

Le playbook refait ce contrôle (`id -u`) et s'arrête avec un message explicite si le compte n'est pas root.

## Variables et secrets

```bash
export TF_VAR_bastion_ssh_password='...'     # obligatoire
export TF_VAR_router_ssh_password='...'      # obligatoire
# comptes SSH (valeurs par défaut ci-dessous : ne les exporter que pour les changer)
export TF_VAR_bastion_ssh_user='gandaladm'   # compte du template Debian-Template-Base (toutes les VM Debian)
export TF_VAR_router_ssh_user='root'         # compte SSH de pfSense
export TF_VAR_xo_password='...'              # défaut de labo : à changer
# valeurs par défaut = placeholders de l'équipe, à changer :
export TF_VAR_netbox_superuser_password='...'
export TF_VAR_netbox_api_token='...'          # 40 caractères
export TF_VAR_kea_api_password='...'
```

Aucun mot de passe n'est écrit dans l'inventaire Ansible ni dans la ligne de commande : le mot de passe du bastion passe par un fichier temporaire `0600`, celui du routeur par l'environnement.

| Variable (`main.tf`) | Effet |
|---|---|
| `hosts_name` | liste des hôtes ; ajouter un hôte ajoute un pfSense et un svc-net |
| `vnets` | les 8 réseaux ; `role` décide du DHCP (`dhcp_vnets`) |
| `pfsync_vnet` | vnet qui porte la synchronisation pfsync (`gestion`) |
| `failover_vnets` | vnets dont les VM utilisent le failover (les routeurs y répondent au ping) |
| `links` | matrice des flux autorisés entre vnets, sans restriction de port |
| `mtu` (`local.mtu`) | 1450 : VXLAN ajoute ~50 octets et le switch reste à 1500. Appliqué aux vnets, aux interfaces pfSense et annoncé aux clients DHCP (option 26) |
| `wan_access_cidrs` / `wan_access_dports` (module bastion) | réseaux et ports joignables depuis le Pool-wide par le navigateur |

## Déploiement

```bash
terraform init
terraform plan
terraform apply
```

Ordre logique (géré par les dépendances) : réseaux, bastion, pfSense (le playbook attend que le routeur obtienne son IP du bastion, jusqu'à 15 min), svc-net.

`terraform output bastion` donne l'IP WAN du bastion et les routes à poser sur les machines du Pool-wide. `terraform output iaas_vnet` donne le vnet IAAS, les passerelles (une par nœud) et la configuration du failover à appliquer dans les VM users.

## Points à vérifier au premier lancement

- **Hooks Kea** : `libdhcp_ha.so` et `libdhcp_lease_cmds.so` sont chargés par leur nom. Si le paquet Debian ne les fournit pas, Kea ne démarre pas en HA.
- **Rebond bastion → pfSense** : testé en local avec deux serveurs SSH simulés (un bastion et un routeur), pas encore sur le pool réel ni avec un vrai pfSense. Pare-feu pfSense : si la première interface est une « WAN » dans le template, ses règles par défaut bloquent SSH entrant ; le template doit l'autoriser.
- **Version d'Ansible** : depuis ansible-core 2.19 le mot de passe SSH passe par `ssh_askpass` par défaut. Le code impose `sshpass` et isole le saut du bastion (`env -u SSH_ASKPASS`). Sans cela le rebond échoue (`Connection closed by UNKNOWN port 65535`).
- **Module `pfsensible.core`** : la passerelle par défaut utilise `pfsense_default_gateway` (le module `pfsense_gateway` n'a pas de paramètre `defaultgw`) et les règles DHCP utilisent `source_port` / `destination_port` (la syntaxe `alias:port` est dépréciée).
- **Python sur pfSense** : `/usr/local/bin/python3.11` est supposé (`ansible_python_interpreter`).
- **pfsync** : multicast sur le vnet choisi ; les noms d'interfaces doivent être identiques sur tous les routeurs (VIF créées dans le même ordre). Le vnet porteur de pfsync (GESTION) est une hypothèse à confirmer.
- **DHCP relayé par trois routeurs** : le script de failover ne choisit que la passerelle des paquets routés. Un `DHCPDISCOVER` est un broadcast de niveau 2 : il atteint les trois pfSense du vnet, qui relaient tous vers Kea (une copie par routeur, avec leur `giaddr`). Ce n'est pas bloquant (le client prend la première offre) mais il faut l'observer sur le pool (décision D10 du rapport).
- **Accès Pool-wide** : une route vers les vnets IAAS et PAAS via l'IP WAN du bastion, de préférence poussée par le DHCP du réseau physique (option 121). Réserver le bail du bastion par sa MAC WAN fixe `02:00:00:00:ff:01` (`terraform output bastion`). Détail dans `ROUTES.md`.
- **Dépendances externes au démarrage** : `apt`, `get.docker.com` et GitHub (NetBox) nécessitent l'accès Internet via pfSense puis le bastion.
- **Flux à redéfinir** : les flux vers/depuis les anciens pools VPN, backend et ia ont disparu de `links`, et la DMZ VPN n'initie que vers SERVICES ; des lignes commentées montrent où les rétablir avec les cellules concernées.

## Points à définir

- **PAAS et Kubernetes** : une VM porte un conteneur Kubernetes pour les projets des utilisateurs, un namespace par projet. Le vnet a un pool DHCP (la VM en a besoin), mais la **correspondance namespace ↔ adresse / tenant** n'est pas définie : ni l'adressage des pods ou services, ni les règles de trafic par projet. Rien n'est codé tant que ce n'est pas décidé (décision D14 du rapport).
- **Accès navigateur** : `wan_access_cidrs` contient IAAS et PAAS (projets utilisateurs). Les machines du Pool-wide doivent avoir une route vers ces deux préfixes via le bastion : voir `ROUTES.md`, section « Joindre les VM depuis le réseau physique ».
- **Migration à chaud et failover** : `/etc/failover/node-id` est écrit à la création de la VM. Si la VM migre vers un autre hôte, il ne change pas : la VM continue de préférer le routeur de son hôte d'origine. Le routage reste correct (si ce routeur tombe, le failover bascule) mais le premier saut n'est plus local. Piste : classer les routeurs par temps de réponse au lieu de l'identifiant de nœud (non faite).
- **DMZ VPN et clients VPN** : le /26 reprend les quatre blocs du plan du rapport : `.1`-`.10` routeurs, `.11`-`.14` passerelles VPN / reverse proxy, pool utilisateurs `.17`-`.30`, pool admin `.33`-`.46`, site-à-site `.49`-`.62` (14 clients par pool ; élargir le préfixe si ce n'est pas assez). **Par défaut, la DMZ VPN n'initie aucun flux vers l'intérieur, sauf vers SERVICES** : les clients VPN y vivent, la matrice ne doit donc pas leur ouvrir GESTION, MONITORING ni TRAFFIC. Les flux dont les clients ont besoin (vers IAAS, PAAS ; vers GESTION pour le seul pool admin) sont à poser avec la cellule VPN : exemples commentés dans `main.tf`.
- **Adresses du plan non reprises** : le plan du rapport place DNS `.10`/`.11`, Kea `.20`/`.21`, NTP, IPAM... sur des VM séparées dans SERVICES ; ici un svc-net par hôte (`.11` à `.13`) porte DNS, Kea et NetBox. Même chose pour le collecteur `.10` de TRAFFIC (dans la plage des routeurs).
