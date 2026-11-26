# Routes et failover

Nombre d'hôtes = `length(hosts_name)` (N). Un pfSense par hôte, **une patte dans chaque vnet**. Plus d'alpine : les VM users sont toutes dans le vnet IAAS (10.30.64.0/18).

| Équipement | IP | Route / rôle |
|---|---|---|
| Bastion (emilia, unique) | gestion `.21`, WAN DHCP | DHCP de gestion (baux fixes des N pfSense par MAC). `internal_cidr` via le pfSense de gestion, **failover** (base = pfSense 0) |
| pfSense n | `.(n+1)` sur **chaque** vnet | Routeur de tous les vnets. Passerelle par défaut = bastion. États synchronisés par pfsync |
| VM infra (services...) | sur leur vnet | passerelle = pfSense du vnet, **failover** |
| VM users | vnet IAAS | passerelle = pfSense de leur nœud (`.(n+1)`), **failover** vers les autres routeurs de `.1` à `.10` |

La plage `.1` à `.10` de chaque vnet est réservée aux routeurs ; trois sont utilisées pour trois machines physiques.

Chemins :
- VM -> autre vnet : VM -> pfSense de son nœud (ou un autre si le sien est tombé) -> vnet cible
- Retour : le routeur du nœud de l'autre VM peut être différent de celui de l'aller. pfsync partage les états : le routeur du retour retrouve l'état de l'échange. Délai de synchronisation et comportement à valider (V03 du rapport).
- VM users d'un même vnet : le trafic ne passe pas par pfSense (Open vSwitch). Il est filtré par les règles de trafic par VIF (`modules/iaas_acl`, à venir).
- DHCP : le DISCOVER est un broadcast, donc il atteint les trois pfSense du vnet (le failover ne choisit que la passerelle des paquets routés). Chacun relaie (`giaddr` = son IP) vers Kea via SERVICES : voir README.

## svc-net (une VM par hôte, vnet SERVICES)

| Élément | Détail |
|---|---|
| IP | `.(11+n)` sur services, passerelle initiale = pfSense n, **failover** vers les pfSense (script existant) |
| bind9 | svc-net-0 = maître, tous les autres = esclaves ; zone `gandal.internal` (DDNS Kea -> maître) |
| Kea | svc-net-0 = primary, svc-net-1 = standby (hot-standby, listener HA :8001), svc-net-2+ = backup. API Control Agent :8000. Pool de chaque vnet : de `.11` à la dernière adresse utilisable |
| NetBox | docker (netbox-docker), `http://<ip svc-net>:8081`, indépendant sur chaque nœud |
| Relais | les pfSense relaient le DHCP vers **tous** les svc-net ; seul le primary (ou le standby si le primary tombe) répond |

## pfSense : synchronisation, Internet, règles

- **pfsync** : multicast sur GESTION entre tous les routeurs. Les noms d'interfaces doivent être identiques sur tous les routeurs : c'est le cas car les VIF sont créées dans le même ordre.
- **Internet** : passerelle par défaut des pfSense = bastion (`BASTION`, gestion `.21`). Pas de NAT sur pfSense ; le bastion fait le masquerade vers son WAN. Règle sur chaque vnet vers `INTERNET_NETS` = IPv4 publique.
- **Matrice** (`local.links`) :
  - gestion -> tous ; tous -> gestion, sauf la DMZ VPN
  - tous -> services (DMZ VPN comprise)
  - monitoring et traffic -> tous ; tous -> monitoring et traffic, sauf la DMZ VPN
  - **la DMZ VPN n'initie rien vers l'intérieur, sauf vers services** (les clients VPN y vivent) ; gestion, monitoring et traffic peuvent lui parler
  - à redéfinir avec les cellules : iaas/paas <-> stockage, dmz-vpn <-> iaas/paas, administrateurs VPN -> gestion (lignes commentées dans `main.tf`)
- **Ping des routeurs** : depuis tous les vnets (toutes les VM utilisent le failover).
- **DHCP** : les réponses de Kea vont à l'IP du relais (`giaddr`), pas à l'IP source de la requête : règles dédiées en entrée de SERVICES et en entrée de chaque vnet relayé (réponse qui arrive par un autre routeur).
- **ACL des cellules** : à déposer dans `modules/routeur/ansible/cells_rules.yml` (inclus par la phase 8 du playbook, ligne commentée).

## Accès depuis le Pool-wide

Le bastion est **un routeur** (routage IP + NAT avec nftables), pas un reverse proxy HTTP. Une machine branchée sur le réseau physique (Pool-wide network 0) ne sait pas, d'elle-même, que les adresses `10.30.x.x` existent : il faut lui dire que le chemin passe par le bastion.

- **SSH** : aucune route nécessaire. Le poste se connecte à l'IP WAN du bastion et rebondit (`ssh -J gandaladm@<IP WAN du bastion> utilisateur@<IP de la VM>`).
- **Navigateur / HTTP** : le poste envoie sa requête à l'IP de la VM, donc il lui faut une **route** vers les préfixes IAAS (`10.30.64.0/18`) et PAAS (`10.30.6.0/24`) via l'IP WAN du bastion.

Chemin : poste (Pool-wide) -> bastion (enX0) -> masquerade sur gestion -> pfSense (gestion -> iaas / paas) -> VM. Le bastion remplace l'adresse source par la sienne sur GESTION (`.21`) : la VM répond au bastion, qui renvoie au poste. **Aucune route de retour n'est nécessaire sur les VM.** Seuls sont routés le TCP et les destinations de `wan_access_cidrs` (IAAS et PAAS), sur `wan_access_dports` : un `ping` vers une VM ne passe pas, c'est normal (tester avec `curl`).

L'IP WAN du bastion vient du DHCP du Pool-wide : `terraform output bastion`. **Réserver ce bail par la MAC fixe de sa carte WAN** (`02:00:00:00:ff:01`), sinon les routes cassent si l'IP change.

### Poser la route

Remplacer `<IP_BASTION>` par l'IP WAN du bastion. Pourquoi : sans route, le poste envoie ces paquets à sa passerelle habituelle (Internet), qui ne connaît pas `10.30.x.x`.

| Système | Commande | Interface graphique |
|---|---|---|
| Linux (temporaire, perdu au redémarrage) | `sudo ip route add 10.30.64.0/18 via <IP_BASTION>` puis `sudo ip route add 10.30.6.0/24 via <IP_BASTION>` | – |
| Linux (permanent, NetworkManager) | `nmcli connection modify "<nom de la connexion>" +ipv4.routes "10.30.64.0/18 <IP_BASTION>" +ipv4.routes "10.30.6.0/24 <IP_BASTION>"` puis `nmcli connection up "<nom de la connexion>"` | Paramètres -> Réseau -> roue dentée de la connexion -> onglet IPv4 -> section Routes -> Ajouter |
| Windows (PowerShell en administrateur ; `-p` = permanent) | `route -p add 10.30.64.0 mask 255.255.192.0 <IP_BASTION>` puis `route -p add 10.30.6.0 mask 255.255.255.0 <IP_BASTION>` | pas d'interface simple pour les routes statiques |
| macOS (temporaire) | `sudo route -n add -net 10.30.64.0/18 <IP_BASTION>` puis `sudo route -n add -net 10.30.6.0/24 <IP_BASTION>` | – |

Vérifier : `ip route get 10.30.64.10` (Linux) doit afficher `via <IP_BASTION>`, puis `curl -v http://10.30.64.10` (adresse d'une VM IAAS).

### Pour tout le monde d'un coup : le DHCP du réseau physique pousse la route

Pourquoi : poser la route machine par machine ne passe pas à l'échelle, et elle serait à refaire à chaque nouvelle machine. Si le serveur DHCP du réseau physique annonce la route avec l'**option 121** (« routes statiques sans classe »), chaque machine la reçoit avec son bail et envoie directement au bastion.

Un commutateur simple (de niveau 2, sans étiquettes 802.1Q) ne peut pas porter de route : il faut le routeur du datacenter, un commutateur de niveau 3 ou le serveur DHCP.

1. **Réserver le bail du bastion.** Pourquoi : le prochain saut de la route est l'IP WAN du bastion ; si elle change (recréation après un sinistre), la route pointe dans le vide. La MAC de sa carte WAN est fixée par Terraform (`02:00:00:00:ff:01`, `terraform output bastion`). Où : interface du routeur -> DHCP -> baux statiques / réservations (le nom varie selon le modèle).
2. **Déclarer l'option 121 sur le serveur DHCP** avec deux routes (`10.30.64.0/18` et `10.30.6.0/24`) et pour prochain saut l'IP réservée. Où : interface du routeur -> DHCP -> options avancées (« classless static routes » / option 121). Avec dnsmasq : `dhcp-option=option:classless-static-route,10.30.64.0/18,<IP_BASTION>,10.30.6.0/24,<IP_BASTION>` puis `sudo systemctl restart dnsmasq`.
3. **Récupérer la route.** Chaque machine la reçoit à son prochain bail : redémarrage, ou renouvellement (Linux : `sudo nmcli connection up "<nom de la connexion>"` ; Windows, invite en administrateur : `ipconfig /renew`). Vérifier avec `ip route get 10.30.64.10`.

**Hôtes emilia, jade, rem.** Si leur interface de gestion obtient son adresse par DHCP, ils reçoivent la route de la même façon. Un redémarrage coupe leurs VM : le faire un hôte à la fois, VM migrées avant ; redémarrer emilia arrête le bastion. Si leur IP est fixe, le DHCP ne peut rien : poser la route dans XCP-ng, qui la rend persistante (la commande `ip route add` seule est perdue au redémarrage) :

```bash
xe network-list name-label="Pool-wide network 0"          # relever l'UUID du réseau
xe network-param-set uuid=<UUID> other-config:static-routes=10.30.64.0/18/<IP_BASTION>,10.30.6.0/24/<IP_BASTION>
xe-toolstack-restart                                       # sur chaque hôte : sans cela la route n'est pas prise en compte
```

Pourquoi pas une simple route statique sur le routeur : le client envoie alors son trafic au routeur, qui le renvoie au bastion (même segment), alors que la réponse revient directement du bastion au client. Simulé : cela passe avec un routeur simple ou si les redirections ICMP sont actives, mais **échoue avec un routeur à états sans redirections ICMP** (il voit l'aller mais pas le retour). Avec l'option 121, le client envoie directement au bastion et cela passe dans tous les cas simulés. Une route statique sur le routeur reste un secours pour les machines qui ignorent l'option 121.

Une seule route `10.30.0.0/16 via <IP_BASTION>` fonctionne aussi et simplifie la configuration : le bastion jette (`policy drop`) tout ce qui n'est pas dans `wan_access_cidrs`.
