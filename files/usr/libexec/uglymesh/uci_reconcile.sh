#!/bin/sh
# UglyMesh UCI Reconciler for OpenWrt Subsystems

. /usr/libexec/uglymesh/common.sh

ACTION="$1" # apply or leave

if [ "$ACTION" = "leave" ]; then
    log_info "Executing uglymesh leave UCI reconciliation"
    
    # Disable mesh interfaces in wireless
    for iface in $(uci -q show wireless | grep "\.mode='mesh'" | cut -d'.' -f2); do
        uci -q delete wireless."${iface}".key
        uci -q set wireless."${iface}".disabled='1'
    done
    uci commit wireless
    
    # Set joined status to 0
    uci set uglymesh.main.joined='0'
    uci commit uglymesh

    log_info "Radio MANET credentials removed, node set to unjoined."
    exit 0
fi

if [ "$ACTION" != "apply" ]; then
    echo "Usage: uci_reconcile.sh [apply|leave]"
    exit 1
fi

# Load parameters from /etc/config/uglymesh
JOINED=$(uci -q get uglymesh.main.joined)
NODE_ID=$(uci -q get uglymesh.main.node_id)
BASE_DOMAIN=$(uci -q get uglymesh.main.base_domain)
MESH_ID=$(uci -q get uglymesh.main.mesh_id)
MESH_KEY=$(uci -q get uglymesh.main.mesh_key)
ULA_PREFIX=$(uci -q get uglymesh.main.ula_prefix)
IPV4_LAN=$(uci -q get uglymesh.main.ipv4_lan)

CHAN_2G=$(uci -q get uglymesh.radio24.channel)
CHAN_5G=$(uci -q get uglymesh.radio5.channel)

# Validate parameters
if [ -z "$NODE_ID" ] || [ -z "$BASE_DOMAIN" ] || [ -z "$MESH_ID" ] || [ -z "$MESH_KEY" ] || [ -z "$IPV4_LAN" ]; then
    log_err "Missing mandatory UglyMesh parameters during UCI reconciliation"
    echo "Error: Incomplete UglyMesh configuration."
    exit 1
fi

# 1. Update System Hostname
log_info "Reconciling system hostname to ${NODE_ID}"
uci set system.@system[0].hostname="${NODE_ID}"
uci commit system

# 2. Detect Radios
RADIOS=$(/usr/libexec/uglymesh/radio_config.sh detect)
RADIO_2G=$(echo "$RADIOS" | cut -d':' -f1)
RADIO_5G=$(echo "$RADIOS" | cut -d':' -f2)

# 3. Reconcile Wireless Configuration
log_info "Reconciling wireless interfaces (2.4GHz on ${RADIO_2G}, 5GHz on ${RADIO_5G})"

if uci -q get wireless."${RADIO_2G}" >/dev/null; then
    uci set wireless."${RADIO_2G}".channel="${CHAN_2G}"
    uci set wireless."${RADIO_2G}".disabled='0'
fi

if uci -q get wireless."${RADIO_5G}" >/dev/null; then
    uci set wireless."${RADIO_5G}".channel="${CHAN_5G}"
    uci set wireless."${RADIO_5G}".disabled='0'
fi

# Reconcile or create wifi-iface for 2.4G mesh
IF_2G=$(uci -q show wireless | grep "\.device='${RADIO_2G}'" | grep "\.mode='mesh'" | head -n1 | cut -d'.' -f2)
if [ -z "$IF_2G" ]; then
    IF_2G="uglymesh_2g"
    uci set wireless."${IF_2G}"=wifi-iface
fi
uci set wireless."${IF_2G}".device="${RADIO_2G}"
uci set wireless."${IF_2G}".mode='mesh'
uci set wireless."${IF_2G}".network='lan mesh'
uci set wireless."${IF_2G}".encryption='sae'
uci set wireless."${IF_2G}".mesh_id="${MESH_ID}"
uci set wireless."${IF_2G}".key="${MESH_KEY}"
uci set wireless."${IF_2G}".mesh_fwding='1'
uci set wireless."${IF_2G}".mesh_rssi_threshold='0'
uci set wireless."${IF_2G}".disabled='0'

# Reconcile or create wifi-iface for 5G mesh
IF_5G=$(uci -q show wireless | grep "\.device='${RADIO_5G}'" | grep "\.mode='mesh'" | head -n1 | cut -d'.' -f2)
if [ -z "$IF_5G" ]; then
    IF_5G="uglymesh_5g"
    uci set wireless."${IF_5G}"=wifi-iface
fi
uci set wireless."${IF_5G}".device="${RADIO_5G}"
uci set wireless."${IF_5G}".mode='mesh'
uci set wireless."${IF_5G}".network='mesh'
uci set wireless."${IF_5G}".encryption='sae'
uci set wireless."${IF_5G}".mesh_id="${MESH_ID}"
uci set wireless."${IF_5G}".key="${MESH_KEY}"
uci set wireless."${IF_5G}".mesh_fwding='1'
uci set wireless."${IF_5G}".mesh_rssi_threshold='0'
uci set wireless."${IF_5G}".mtu='1532'
uci set wireless."${IF_5G}".disabled='0'

uci commit wireless

# 4. Reconcile Network Configuration
log_info "Reconciling network interfaces and IPv4 LAN (${IPV4_LAN})"

# Extract router IP (first IP in /26)
ROUTER_IP=$(echo "$IPV4_LAN" | awk -F'[/.]' '{print $1"."$2"."$3"."($4+1)}')
ROUTER_CIDR="${ROUTER_IP}/26"

# Configure LAN interface with derived IPv4
uci set network.lan.proto='static'
uci set network.lan.ip6assign='60'
uci set network.lan.ip6hint='64'

# Replace existing ipaddr or set it cleanly
uci -q delete network.lan.ipaddr
uci add_list network.lan.ipaddr="${ROUTER_CIDR}"

# Derive hardif mesh device names based on radio phys
PHY_5G=$(echo "$RADIO_5G" | sed 's/radio/phy/')
DEV_5G_HARDIF="${PHY_5G}-mesh0"

PHY_2G=$(echo "$RADIO_2G" | sed 's/radio/phy/')
DEV_2G_HARDIF="${PHY_2G}-mesh0"

# Ensure batmesh & batmesh2 and their batadv_hardif bindings exist
uci set network.mesh=interface
uci set network.mesh.proto='none'
uci set network.mesh.device='batmesh'
uci -q delete network.mesh.type
uci set network.mesh.multipath='off'

uci set network.batmesh=interface
uci set network.batmesh.proto='batadv'
uci set network.batmesh.routing_algo='BATMAN_V'
uci set network.batmesh.bridge_loop_avoidance='0'
uci set network.batmesh.distributed_arp_table='1'
uci set network.batmesh.gw_mode='off'
uci set network.batmesh.hop_penalty='30'

uci set network.meshif=interface
uci set network.meshif.proto='batadv_hardif'
uci set network.meshif.master='batmesh'
uci set network.meshif.device="${DEV_5G_HARDIF}"
uci set network.meshif.mtu='1532'
uci set network.meshif.multipath='off'

uci set network.mesh2=interface
uci set network.mesh2.proto='none'
uci set network.mesh2.device='batmesh2'
uci -q delete network.mesh2.type
uci set network.mesh2.multipath='off'

uci set network.batmesh2=interface
uci set network.batmesh2.proto='batadv'
uci set network.batmesh2.routing_algo='BATMAN_V'
uci set network.batmesh2.bridge_loop_avoidance='0'
uci set network.batmesh2.distributed_arp_table='1'
uci set network.batmesh2.gw_mode='off'
uci set network.batmesh2.hop_penalty='30'

uci set network.meshif2=interface
uci set network.meshif2.proto='batadv_hardif'
uci set network.meshif2.master='batmesh2'
uci set network.meshif2.device="${DEV_2G_HARDIF}"
uci set network.meshif2.mtu='1532'
uci set network.meshif2.multipath='off'

uci commit network

# 5. Reconcile Babeld Configuration
log_info "Reconciling babeld routing config"

# Reset babeld config to clean state
cat <<EOF > /etc/config/babeld
config general
	option local_port '33123'
	option ubus_bindings 'true'

config interface
	option ifname 'batmesh'
	option type 'wired'

config interface
	option ifname 'batmesh2'
	option type 'wireless'

config filter
	option type 'redistribute'
	option ip '::/0'
	option ge '64'
	option le '64'
	option action 'allow'

config filter
	option type 'redistribute'
	option ip '${IPV4_LAN}'
	option action 'allow'

config filter
	option type 'redistribute'
	option ip '0.0.0.0/0'
	option le '0'
	option proto '4'
	option metric '512'
	option action 'allow'

config filter
	option type 'redistribute'
	option local 'true'
	option action 'deny'
EOF

# 6. Reconcile DHCP / Dnsmasq / Odhcpd Configuration
FULL_DOMAIN="${NODE_ID}.${BASE_DOMAIN}"
log_info "Reconciling dnsmasq domain to ${FULL_DOMAIN}"

uci set dhcp.@dnsmasq[0].local="/${FULL_DOMAIN}/"
uci set dhcp.@dnsmasq[0].domain="${FULL_DOMAIN}"
uci set dhcp.@dnsmasq[0].expandhosts='1'
uci set dhcp.@dnsmasq[0].localservice='0'
uci set dhcp.@dnsmasq[0].rebind_protection='1'

# Rebind protection exception for base domain and node domain
uci -q delete dhcp.@dnsmasq[0].rebind_domain
uci add_list dhcp.@dnsmasq[0].rebind_domain="${BASE_DOMAIN}"
uci add_list dhcp.@dnsmasq[0].rebind_domain="/${BASE_DOMAIN}/"
uci add_list dhcp.@dnsmasq[0].rebind_domain="${FULL_DOMAIN}"
uci add_list dhcp.@dnsmasq[0].rebind_domain="/${FULL_DOMAIN}/"

# Add confdir /tmp/uglymesh and conf_file for dynamic BabelDNS server entries
uci set dhcp.@dnsmasq[0].confdir="/tmp/uglymesh"
uci set dhcp.@dnsmasq[0].conf_file="/tmp/uglymesh/babeldns.conf"

# Odhcpd router advertisement setup
uci set dhcp.lan.ra='server'
uci set dhcp.lan.ra_default='2'
uci set dhcp.lan.dhcpv4='server'
uci set dhcp.lan.dhcpv6='server'

uci commit dhcp

# 7. Reconcile Firewall
log_info "Reconciling firewall rules and zones for MANET"

# Ensure mesh zone exists without creating duplicate sections
MESH_ZONE=$(uci -q show firewall | grep "\.name='mesh'" | head -n1 | cut -d'.' -f2)
if [ -z "$MESH_ZONE" ]; then
    MESH_ZONE=$(uci -q show firewall | grep "\.network='mesh'" | head -n1 | cut -d'.' -f2)
fi
if [ -z "$MESH_ZONE" ]; then
    MESH_ZONE=$(uci add firewall zone)
fi
uci set firewall."${MESH_ZONE}".name='mesh'
uci set firewall."${MESH_ZONE}".input='ACCEPT'
uci set firewall."${MESH_ZONE}".output='ACCEPT'
uci set firewall."${MESH_ZONE}".forward='ACCEPT'
uci set firewall."${MESH_ZONE}".masq='1'

# Set network and device list to mesh, mesh2, batmesh, batmesh2
uci -q delete firewall."${MESH_ZONE}".network
uci add_list firewall."${MESH_ZONE}".network='mesh'
uci add_list firewall."${MESH_ZONE}".network='mesh2'

uci -q delete firewall."${MESH_ZONE}".device
uci add_list firewall."${MESH_ZONE}".device='batmesh'
uci add_list firewall."${MESH_ZONE}".device='batmesh2'

# Ensure forwardings exist (lan <-> mesh, mesh -> wan)
F_LM=$(uci -q show firewall | grep "\.src='lan'" | grep "\.dest='mesh'" | head -n1 | cut -d'.' -f2)
if [ -z "$F_LM" ]; then
    F_LM=$(uci add firewall forwarding)
fi
uci set firewall."${F_LM}".src='lan'
uci set firewall."${F_LM}".dest='mesh'

F_ML=$(uci -q show firewall | grep "\.src='mesh'" | grep "\.dest='lan'" | head -n1 | cut -d'.' -f2)
if [ -z "$F_ML" ]; then
    F_ML=$(uci add firewall forwarding)
fi
uci set firewall."${F_ML}".src='mesh'
uci set firewall."${F_ML}".dest='lan'

F_MW=$(uci -q show firewall | grep "\.src='mesh'" | grep "\.dest='wan'" | head -n1 | cut -d'.' -f2)
if [ -z "$F_MW" ]; then
    F_MW=$(uci add firewall forwarding)
fi
uci set firewall."${F_MW}".src='mesh'
uci set firewall."${F_MW}".dest='wan'

# Accept all incoming traffic from mesh zone (Babel, DNS, ICMPv6, etc.)
RULE_ALL=$(uci -q show firewall | grep "\.name='Allow-Mesh-All'" | head -n1 | cut -d'.' -f2)
if [ -z "$RULE_ALL" ]; then
    RULE_ALL=$(uci add firewall rule)
fi
uci set firewall."${RULE_ALL}".name='Allow-Mesh-All'
uci set firewall."${RULE_ALL}".src='mesh'
uci set firewall."${RULE_ALL}".target='ACCEPT'

uci commit firewall

# Ensure IPv6 link-local is enabled on sysctl
sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.batmesh.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.batmesh2.disable_ipv6=0 >/dev/null 2>&1

# Ensure runtime directory for dynamic BabelDNS config exists
mkdir -p /tmp/uglymesh

log_info "UCI reconciliation completed successfully."
exit 0
