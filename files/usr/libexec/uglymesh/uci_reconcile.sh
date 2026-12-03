#!/bin/sh
# UglyMesh UCI Reconciler for OpenWrt Subsystems
#
# Applies /etc/config/uglymesh to the native OpenWrt configs. It only adds,
# changes or removes the entries UglyMesh owns; local additions (extra
# dnsmasq servers and rebind domains, extra babeld filters, extra LAN
# addresses, extra firewall zone members) are left alone. List values
# UglyMesh added are recorded in the 'owned' section of /etc/config/uglymesh
# so a later run can remove exactly those when they change.
#
# This script commits UCI changes but does not restart services and does no
# rollback; use `uglymesh apply` / `uglymesh join` for that.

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

fail() {
    log_err "$1"
    echo "Error: $1" >&2
    exit 1
}

# Load parameters from /etc/config/uglymesh
NODE_ID=$(uci -q get uglymesh.main.node_id)
BASE_DOMAIN=$(uci -q get uglymesh.main.base_domain)
MESH_ID=$(uci -q get uglymesh.main.mesh_id)
MESH_KEY=$(uci -q get uglymesh.main.mesh_key)
IPV4_LAN=$(uci -q get uglymesh.main.ipv4_lan)
UPSTREAM_DNS=$(uci -q get uglymesh.main.upstream_dns)
COUNTRY=$(uci -q get uglymesh.main.country)
DISTANCE=$(uci -q get uglymesh.main.distance)

CHAN_2G=$(uci -q get uglymesh.radio24.channel)
CHAN_5G=$(uci -q get uglymesh.radio5.channel)
HTMODE_2G=$(uci -q get uglymesh.radio24.htmode)
HTMODE_5G=$(uci -q get uglymesh.radio5.htmode)
# Babel base cost of a loss-free link per band; packet loss raises it. 5 GHz
# is preferred while it is clean, 2.4 GHz takes over as 5 GHz degrades.
RXCOST_2G=$(uci -q get uglymesh.radio24.babel_rxcost)
RXCOST_5G=$(uci -q get uglymesh.radio5.babel_rxcost)
RXCOST_2G=${RXCOST_2G:-384}
RXCOST_5G=${RXCOST_5G:-256}

# Validate everything before touching any config
if [ -z "$NODE_ID" ] || [ -z "$BASE_DOMAIN" ] || [ -z "$MESH_ID" ] || [ -z "$MESH_KEY" ] || [ -z "$IPV4_LAN" ]; then
    fail "Incomplete UglyMesh configuration (node_id, base_domain, mesh_id, mesh_key and ipv4_lan are required)."
fi
validate_node_id "$NODE_ID" || fail "Invalid node_id '$NODE_ID'."
validate_domain "$BASE_DOMAIN" || fail "Invalid base_domain '$BASE_DOMAIN'."

LAN_INFO=$(ipv4_parse_cidr "$IPV4_LAN") || fail "Invalid ipv4_lan '$IPV4_LAN' (expected a.b.c.d/len, len 8-30)."
LAN_NET=$(echo "$LAN_INFO" | cut -d' ' -f1)
ROUTER_IP=$(echo "$LAN_INFO" | cut -d' ' -f2)
LAN_LEN=$(echo "$LAN_INFO" | cut -d' ' -f3)
ROUTER_CIDR="${ROUTER_IP}/${LAN_LEN}"

[ -z "$CHAN_2G" ] || validate_channel "$CHAN_2G" || fail "Invalid 2.4 GHz channel '$CHAN_2G'."
[ -z "$CHAN_5G" ] || validate_channel "$CHAN_5G" || fail "Invalid 5 GHz channel '$CHAN_5G'."
[ -z "$COUNTRY" ] || validate_country "$COUNTRY" || fail "Invalid country '$COUNTRY' (two-letter code, e.g. US)."
[ -z "$HTMODE_2G" ] || validate_htmode "$HTMODE_2G" || fail "Invalid 2.4 GHz htmode '$HTMODE_2G'."
[ -z "$HTMODE_5G" ] || validate_htmode "$HTMODE_5G" || fail "Invalid 5 GHz htmode '$HTMODE_5G'."
[ -z "$DISTANCE" ] || validate_distance "$DISTANCE" || fail "Invalid distance '$DISTANCE' (metres, 1-100000)."
validate_rxcost "$RXCOST_2G" || fail "Invalid 2.4 GHz babel_rxcost '$RXCOST_2G' (1-65534)."
validate_rxcost "$RXCOST_5G" || fail "Invalid 5 GHz babel_rxcost '$RXCOST_5G' (1-65534)."
for s in $UPSTREAM_DNS; do
    echo "$s" | grep -qE '^(/[^/]*/)?[0-9A-Fa-f:.]+(#[0-9]+)?$' \
        || fail "Invalid upstream_dns '$s' (expected an IP, IP#port or /domain/IP)."
done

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

reconcile_radio() {
    local radio="$1" chan="$2" htmode="$3"
    uci -q get wireless."${radio}" >/dev/null || return 0
    [ -n "$chan" ] && uci set wireless."${radio}".channel="${chan}"
    [ -n "$htmode" ] && uci set wireless."${radio}".htmode="${htmode}"
    [ -n "$COUNTRY" ] && uci set wireless."${radio}".country="${COUNTRY}"
    [ -n "$DISTANCE" ] && uci set wireless."${radio}".distance="${DISTANCE}"
    uci set wireless."${radio}".disabled='0'
}
reconcile_radio "$RADIO_2G" "$CHAN_2G" "$HTMODE_2G"
reconcile_radio "$RADIO_5G" "$CHAN_5G" "$HTMODE_5G"

# 802.11s only provides single-hop peer links (mesh_fwding=0); multi-hop
# forwarding is batman-adv's job, so the two do not route on top of each other.
#
# Each mesh wifi-iface is attached to its batadv_hardif interface (network
# meshif / meshif2), the way OpenWrt wires batman-adv over Wi-Fi: netifd then
# re-adds the radio to batman whenever the wifi interface is recreated (any
# wireless change + network reload). Older versions named the device in the
# hardif and put the wifi-iface in 'lan mesh' / 'mesh'; after a reload the
# 2.4 GHz radio ended up in br-lan and batman lost both radios until reboot.

# Mesh-mode wifi-ifaces on a radio
mesh_ifaces_on() {
    local sec
    for sec in $(uci -X -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-iface$/\1/p"); do
        [ "$(uci -q get wireless."$sec".device)" = "$1" ] && [ "$(uci -q get wireless."$sec".mode)" = "mesh" ] && echo "$sec"
    done
}

# The mesh wifi-iface UglyMesh manages on a radio: uglymesh_<band> if it
# exists, else the first mesh one (hand-made ones are adopted). Any other
# mesh wifi-iface on that radio is disabled: older versions failed to find
# hand-made ones and added a second mesh interface per radio.
find_mesh_iface() {
    local radio="$1" own="$2" sec keep=""
    uci -q get "wireless.$own" >/dev/null && [ "$(uci -q get "wireless.$own.device")" = "$radio" ] && keep="$own"
    [ -n "$keep" ] || keep=$(mesh_ifaces_on "$radio" | head -n1)
    for sec in $(mesh_ifaces_on "$radio"); do
        [ "$sec" = "$keep" ] && continue
        if [ "$(uci -q get wireless."$sec".disabled)" != "1" ]; then
            log_warn "Disabling duplicate mesh wifi-iface $sec on $radio (keeping ${keep})"
            uci set wireless."$sec".disabled='1'
        fi
    done
    echo "$keep"
}

# Reconcile or create wifi-iface for 2.4G mesh
IF_2G=$(find_mesh_iface "$RADIO_2G" uglymesh_2g)
if [ -z "$IF_2G" ]; then
    IF_2G="uglymesh_2g"
    uci set wireless."${IF_2G}"=wifi-iface
fi
uci set wireless."${IF_2G}".device="${RADIO_2G}"
uci set wireless."${IF_2G}".mode='mesh'
uci set wireless."${IF_2G}".network='meshif2'
uci set wireless."${IF_2G}".encryption='sae'
uci set wireless."${IF_2G}".mesh_id="${MESH_ID}"
uci set wireless."${IF_2G}".key="${MESH_KEY}"
uci set wireless."${IF_2G}".mesh_fwding='0'
uci set wireless."${IF_2G}".mesh_rssi_threshold='0'
uci set wireless."${IF_2G}".mtu='1532'
uci set wireless."${IF_2G}".disabled='0'

# Reconcile or create wifi-iface for 5G mesh
IF_5G=$(find_mesh_iface "$RADIO_5G" uglymesh_5g)
if [ -z "$IF_5G" ]; then
    IF_5G="uglymesh_5g"
    uci set wireless."${IF_5G}"=wifi-iface
fi
uci set wireless."${IF_5G}".device="${RADIO_5G}"
uci set wireless."${IF_5G}".mode='mesh'
uci set wireless."${IF_5G}".network='meshif'
uci set wireless."${IF_5G}".encryption='sae'
uci set wireless."${IF_5G}".mesh_id="${MESH_ID}"
uci set wireless."${IF_5G}".key="${MESH_KEY}"
uci set wireless."${IF_5G}".mesh_fwding='0'
uci set wireless."${IF_5G}".mesh_rssi_threshold='0'
uci set wireless."${IF_5G}".mtu='1532'
uci set wireless."${IF_5G}".disabled='0'

uci commit wireless

# 4. Reconcile Network Configuration
log_info "Reconciling network interfaces and IPv4 LAN (${LAN_NET}, router ${ROUTER_CIDR})"

uci set network.lan.proto='static'
uci set network.lan.ip6assign='60'
# IPv6 LAN sub-prefix hint (default 64 -> <ula>:60::/64); 'none' leaves the
# LAN without a hint, e.g. to keep an adopted router's existing prefix
LAN_IP6HINT=$(uci -q get uglymesh.main.lan_ip6hint)
case "${LAN_IP6HINT:-64}" in
    none) uci -q delete network.lan.ip6hint ;;
    *) uci set network.lan.ip6hint="${LAN_IP6HINT:-64}" ;;
esac

# The LAN router address is owned by UglyMesh; other addresses on the LAN
# are kept. Without a record of what we set last time (first run of this
# version), the first address is the one being replaced.
PREV_LAN_ADDR=$(uci -q get uglymesh.owned.lan_ipaddr)
KEEP_ADDRS=""
first=1
for a in $(uci -q get network.lan.ipaddr); do
    drop=0
    [ "$a" = "$ROUTER_CIDR" ] && drop=1
    [ -n "$PREV_LAN_ADDR" ] && [ "$a" = "$PREV_LAN_ADDR" ] && drop=1
    [ -z "$PREV_LAN_ADDR" ] && [ "$first" = "1" ] && drop=1
    first=0
    [ "$drop" = "0" ] && KEEP_ADDRS="$KEEP_ADDRS $a"
done
uci -q delete network.lan.ipaddr
uci add_list network.lan.ipaddr="${ROUTER_CIDR}"
NEED_NETMASK=0
for a in $KEEP_ADDRS; do
    uci add_list network.lan.ipaddr="$a"
    case "$a" in */*) ;; *) NEED_NETMASK=1 ;; esac
done
[ "$NEED_NETMASK" = "0" ] && uci -q delete network.lan.netmask
uci -q get uglymesh.owned >/dev/null || uci set uglymesh.owned=owned
uci set uglymesh.owned.lan_ipaddr="${ROUTER_CIDR}"

# Mesh interfaces. Policy options an operator may have changed on an adopted
# router (proto of mesh/mesh2, batman gw_mode) are only set when missing.
set_if_unset() {
    [ -n "$(uci -q get "$1")" ] || uci set "$1=$2"
}

uci set network.mesh=interface
set_if_unset network.mesh.proto 'none'
uci set network.mesh.device='batmesh'
uci -q delete network.mesh.type
uci set network.mesh.multipath='off'

uci set network.batmesh=interface
uci set network.batmesh.proto='batadv'
uci set network.batmesh.routing_algo='BATMAN_V'
uci set network.batmesh.bridge_loop_avoidance='0'
uci set network.batmesh.distributed_arp_table='1'
set_if_unset network.batmesh.gw_mode 'off'
uci set network.batmesh.hop_penalty='30'

# The 5 GHz radio joins via wireless network='meshif' (no device here)
uci set network.meshif=interface
uci set network.meshif.proto='batadv_hardif'
uci set network.meshif.master='batmesh'
uci -q delete network.meshif.device
uci set network.meshif.mtu='1532'
uci set network.meshif.multipath='off'

uci set network.mesh2=interface
set_if_unset network.mesh2.proto 'none'
uci set network.mesh2.device='batmesh2'
uci -q delete network.mesh2.type
uci set network.mesh2.multipath='off'

uci set network.batmesh2=interface
uci set network.batmesh2.proto='batadv'
uci set network.batmesh2.routing_algo='BATMAN_V'
uci set network.batmesh2.bridge_loop_avoidance='0'
uci set network.batmesh2.distributed_arp_table='1'
set_if_unset network.batmesh2.gw_mode 'off'
uci set network.batmesh2.hop_penalty='30'

# The 2.4 GHz radio joins via wireless network='meshif2' (no device here)
uci set network.meshif2=interface
uci set network.meshif2.proto='batadv_hardif'
uci set network.meshif2.master='batmesh2'
uci -q delete network.meshif2.device
uci set network.meshif2.mtu='1532'
uci set network.meshif2.multipath='off'

uci commit network

# 5. Reconcile Babeld Configuration
#
# UglyMesh owns named sections uglymesh_*; everything else in
# /etc/config/babeld is local and kept. Order: general, our interfaces, the
# local sections, our allow filters, and our final "deny other local routes"
# filter last (babeld uses the first matching filter, so local filters win).
log_info "Reconciling babeld routing config"

[ -f "$UGLYMESH_CONFIG_DIR/babeld" ] || : > "$UGLYMESH_CONFIG_DIR/babeld"

# Sorted one-line signature of a section: "=type .opt='val' ..."
babeld_sig() {
    uci -X -q show "babeld.$1" | sed "s/^babeld\.$1//" | LC_ALL=C sort | tr '\n' ' '
}
sig_of() {
    printf '%s\n' "$@" | LC_ALL=C sort | tr '\n' ' '
}
babeld_sections() {
    uci -X -q show babeld | sed -n "s/^babeld\.\([^.=]*\)=\(.*\)$/\1 \2/p"
}

# Adopt an unnamed section written by older UglyMesh versions (which rewrote
# /etc/config/babeld wholesale) by renaming it to its owned name, so it is
# not duplicated. $1 = owned name, $2 = section type, $3 = matcher function.
babeld_adopt() {
    local owned="$1" stype="$2" match="$3" name type
    uci -q get "babeld.$owned" >/dev/null && return 0
    babeld_sections | while read -r name type; do
        case "$name" in uglymesh_*) continue ;; esac
        [ "$type" = "$stype" ] || continue
        if $match "$name"; then
            uci rename "babeld.$name=$owned"
            uci commit babeld
            break
        fi
    done
    uci -q get "babeld.$owned" >/dev/null || uci set "babeld.$owned=$stype"
}

match_if_batmesh() { [ "$(uci -q get "babeld.$1.ifname")" = "batmesh" ]; }
match_if_batmesh2() { [ "$(uci -q get "babeld.$1.ifname")" = "batmesh2" ]; }
match_ula64() {
    [ "$(babeld_sig "$1")" = "$(sig_of "=filter" ".type='redistribute'" ".ip='::/0'" ".ge='64'" ".le='64'" ".action='allow'")" ]
}
match_lan4() {
    local ip
    ip=$(uci -q get "babeld.$1.ip")
    [ "$(babeld_sig "$1")" = "$(sig_of "=filter" ".type='redistribute'" ".ip='$ip'" ".action='allow'")" ] || return 1
    # Old versions always wrote the derived 10.x /26 here
    [ "$ip" = "$LAN_NET" ] || echo "$ip" | grep -qE '^10\.[0-9]+\.[0-9]+\.[0-9]+/26$'
}
match_default4() {
    [ "$(babeld_sig "$1")" = "$(sig_of "=filter" ".type='redistribute'" ".ip='0.0.0.0/0'" ".le='0'" ".proto='4'" ".metric='512'" ".action='allow'")" ]
}
match_deny_local() {
    [ "$(babeld_sig "$1")" = "$(sig_of "=filter" ".type='redistribute'" ".local='true'" ".action='deny'")" ]
}

# general: our options go on the first general section, whoever made it
GENERAL=$(babeld_sections | awk '$2 == "general" { print $1; exit }')
if [ -z "$GENERAL" ]; then
    GENERAL="uglymesh_general"
    uci set babeld.$GENERAL=general
fi
[ -n "$(uci -q get babeld.$GENERAL.local_port)" ] || uci set babeld.$GENERAL.local_port='33123'
uci set babeld.$GENERAL.ubus_bindings='true'
uci commit babeld

babeld_adopt uglymesh_batmesh interface match_if_batmesh
uci set babeld.uglymesh_batmesh.ifname='batmesh'
# Both bands are radio links: 'wireless' makes babeld estimate the cost from
# hello loss. ('wired' would keep a fading 5 GHz link at a fixed cost and
# preferred until it dropped completely.)
uci set babeld.uglymesh_batmesh.type='wireless'
uci set babeld.uglymesh_batmesh.rxcost="$RXCOST_5G"

babeld_adopt uglymesh_batmesh2 interface match_if_batmesh2
uci set babeld.uglymesh_batmesh2.ifname='batmesh2'
uci set babeld.uglymesh_batmesh2.type='wireless'
uci set babeld.uglymesh_batmesh2.rxcost="$RXCOST_2G"

babeld_adopt uglymesh_ula64 filter match_ula64
uci set babeld.uglymesh_ula64.type='redistribute'
uci set babeld.uglymesh_ula64.ip='::/0'
uci set babeld.uglymesh_ula64.ge='64'
uci set babeld.uglymesh_ula64.le='64'
uci set babeld.uglymesh_ula64.action='allow'

babeld_adopt uglymesh_lan4 filter match_lan4
uci set babeld.uglymesh_lan4.type='redistribute'
uci set babeld.uglymesh_lan4.ip="${LAN_NET}"
uci set babeld.uglymesh_lan4.action='allow'

babeld_adopt uglymesh_default4 filter match_default4
uci set babeld.uglymesh_default4.type='redistribute'
uci set babeld.uglymesh_default4.ip='0.0.0.0/0'
uci set babeld.uglymesh_default4.le='0'
uci set babeld.uglymesh_default4.proto='4'
uci set babeld.uglymesh_default4.metric='512'
uci set babeld.uglymesh_default4.action='allow'

babeld_adopt uglymesh_deny_local filter match_deny_local
uci set babeld.uglymesh_deny_local.type='redistribute'
uci set babeld.uglymesh_deny_local.local='true'
uci set babeld.uglymesh_deny_local.action='deny'

uci commit babeld

# Reorder in one uci process so unnamed section ids stay consistent
OWNED_HEAD="uglymesh_batmesh uglymesh_batmesh2"
OWNED_TAIL="uglymesh_ula64 uglymesh_lan4 uglymesh_default4 uglymesh_deny_local"
ALL_SECTIONS=$(babeld_sections)
{
    i=0
    for s in $(echo "$ALL_SECTIONS" | awk '$2 == "general" { print $1 }') $OWNED_HEAD; do
        echo "reorder babeld.$s=$i"; i=$((i + 1))
    done
    for s in $(echo "$ALL_SECTIONS" | awk '$2 != "general" { print $1 }'); do
        case " $OWNED_HEAD $OWNED_TAIL " in *" $s "*) continue ;; esac
        echo "reorder babeld.$s=$i"; i=$((i + 1))
    done
    for s in $OWNED_TAIL; do
        echo "reorder babeld.$s=$i"; i=$((i + 1))
    done
    echo "commit babeld"
} | uci -X batch >/dev/null

# 6. Reconcile DHCP / Dnsmasq / Odhcpd Configuration
FULL_DOMAIN="${NODE_ID}.${BASE_DOMAIN}"
log_info "Reconciling dnsmasq domain to ${FULL_DOMAIN}"

uci set dhcp.@dnsmasq[0].local="/${FULL_DOMAIN}/"
uci set dhcp.@dnsmasq[0].domain="${FULL_DOMAIN}"
uci set dhcp.@dnsmasq[0].expandhosts='1'
uci set dhcp.@dnsmasq[0].localservice='0'
uci set dhcp.@dnsmasq[0].rebind_protection='1'

# Rebind protection exceptions for the mesh domains (local entries are kept)
uci_owned_list "dhcp.@dnsmasq[0].rebind_domain" rebind_domain \
    "${BASE_DOMAIN}" "/${BASE_DOMAIN}/" "${FULL_DOMAIN}" "/${FULL_DOMAIN}/"

# Upstream resolvers for nodes without a WAN (local server entries are kept)
uci_owned_list "dhcp.@dnsmasq[0].server" dns_server $UPSTREAM_DNS

# BabelDNS zone forwarders: a servers-file, re-read by dnsmasq on SIGHUP.
# Older versions pointed confdir/conf_file at /tmp/uglymesh instead.
[ "$(uci -q get dhcp.@dnsmasq[0].confdir)" = "/tmp/uglymesh" ] && uci -q delete dhcp.@dnsmasq[0].confdir
[ "$(uci -q get dhcp.@dnsmasq[0].conf_file)" = "/tmp/uglymesh/babeldns.conf" ] && uci -q delete dhcp.@dnsmasq[0].conf_file
uci set dhcp.@dnsmasq[0].serversfile="${UGLYMESH_SERVERS_FILE}"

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
    uci set firewall."${MESH_ZONE}".masq='1'
fi
uci set firewall."${MESH_ZONE}".name='mesh'
uci set firewall."${MESH_ZONE}".input='ACCEPT'
uci set firewall."${MESH_ZONE}".output='ACCEPT'
uci set firewall."${MESH_ZONE}".forward='ACCEPT'

# Mesh zone members (local additions are kept)
uci_list_ensure firewall."${MESH_ZONE}".network 'mesh'
uci_list_ensure firewall."${MESH_ZONE}".network 'mesh2'
uci_list_ensure firewall."${MESH_ZONE}".device 'batmesh'
uci_list_ensure firewall."${MESH_ZONE}".device 'batmesh2'

# Ensure forwardings exist (lan <-> mesh, mesh -> wan), without duplicates
ensure_forwarding() {
    local src="$1" dest="$2" sec
    for sec in $(uci -X -q show firewall | sed -n "s/^firewall\.\([^.=]*\)=forwarding$/\1/p"); do
        if [ "$(uci -q get firewall."$sec".src)" = "$src" ] && [ "$(uci -q get firewall."$sec".dest)" = "$dest" ]; then
            return 0
        fi
    done
    sec=$(uci add firewall forwarding)
    uci set firewall."$sec".src="$src"
    uci set firewall."$sec".dest="$dest"
}
ensure_forwarding lan mesh
ensure_forwarding mesh lan
ensure_forwarding mesh wan

# Accept all incoming traffic from mesh zone (Babel, DNS, ICMPv6, etc.)
RULE_ALL=$(uci -q show firewall | grep "\.name='Allow-Mesh-All'" | head -n1 | cut -d'.' -f2)
if [ -z "$RULE_ALL" ]; then
    RULE_ALL=$(uci add firewall rule)
fi
uci set firewall."${RULE_ALL}".name='Allow-Mesh-All'
uci set firewall."${RULE_ALL}".src='mesh'
uci set firewall."${RULE_ALL}".target='ACCEPT'

uci commit firewall

# Record what we own
uci commit uglymesh

# Ensure IPv6 link-local is enabled on sysctl
sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.batmesh.disable_ipv6=0 >/dev/null 2>&1
sysctl -w net.ipv6.conf.batmesh2.disable_ipv6=0 >/dev/null 2>&1

# Runtime directory and (empty) servers-file for BabelDNS
ensure_runtime_files

log_info "UCI reconciliation completed successfully."
exit 0
