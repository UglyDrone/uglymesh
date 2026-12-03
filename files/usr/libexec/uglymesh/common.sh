#!/bin/sh
# UglyMesh Common Helper Utilities

TAG="uglymesh"

log_info() {
    logger -t "$TAG" -p info "$1"
}

log_warn() {
    logger -t "$TAG" -p warn "$1"
}

log_err() {
    logger -t "$TAG" -p err "$1"
}

# Ensure strings do not log sensitive data (like mesh_key)
sanitize_log() {
    local msg="$1"
    # Mask any --mesh-key argument or mesh_key UCI values if passed accidentally
    echo "$msg" | sed -E 's/(--mesh-key[[:space:]]+)[^[:space:]]+/\1[REDACTED]/g' | sed -E "s/(option mesh_key ')[^']+'/\1[REDACTED]'/g"
}

# Helper to get current OpenWrt ULA /48
get_ula_prefix() {
    local prefix
    prefix=$(uci -q get network.globals.ula_prefix)
    if [ -z "$prefix" ]; then
        # Try finding in config interface globals
        prefix=$(uci -q get network.@globals[0].ula_prefix)
    fi
    echo "$prefix"
}

# Get current system hostname
get_system_hostname() {
    local host
    host=$(uci -q get system.@system[0].hostname)
    if [ -z "$host" ]; then
        host="OpenWrt"
    fi
    echo "$host"
}

# Check domain syntax: alphanumeric, hyphens, non-empty
validate_domain() {
    local dom="$1"
    if [ -z "$dom" ]; then
        return 1
    fi
    echo "$dom" | grep -qE '^[a-zA-Z0-9.\-]+$'
}

# Check node ID syntax: alphanumeric and hyphens
validate_node_id() {
    local id="$1"
    if [ -z "$id" ]; then
        return 1
    fi
    echo "$id" | grep -qE '^[a-zA-Z0-9\-]+$'
}

# Check channel is positive integer
validate_channel() {
    local chan="$1"
    if [ -z "$chan" ]; then
        return 1
    fi
    echo "$chan" | grep -qE '^[0-9]+$'
}

# Check two-letter ISO 3166 country code (regulatory domain)
validate_country() {
    echo "$1" | grep -qE '^[A-Z0-9]{2}$'
}

# Check OpenWrt wifi-device htmode (HT20, VHT80, HE40, EHT160, NOHT ...)
validate_htmode() {
    echo "$1" | grep -qE '^((HT|VHT|HE|EHT)(20|40|80|160|320)|NOHT)$'
}

# Check link distance in metres (wifi-device 'distance': ACK timeout/slot
# time for long links), 1..100000
validate_distance() {
    echo "$1" | grep -qE '^[0-9]+$' && [ "$1" -ge 1 ] && [ "$1" -le 100000 ]
}

# Check a Babel interface cost (babeld rxcost), 1..65534
validate_rxcost() {
    echo "$1" | grep -qE '^[0-9]+$' && [ "$1" -ge 1 ] && [ "$1" -le 65534 ]
}

# ---------------------------------------------------------------------------
# IPv4 LAN helpers
# ---------------------------------------------------------------------------

# Parse an IPv4 LAN in CIDR form and print "<network>/<len> <router-ip> <len>".
#   10.1.2.64/26  -> "10.1.2.64/26 10.1.2.65 26"   (network form: router is .1)
#   192.168.2.1/24 -> "192.168.2.0/24 192.168.2.1 24" (host form: router as given)
# Prefix length must be 8..30. Returns 1 on invalid input. Per-octet maths,
# so it does not depend on 64-bit shell arithmetic.
ipv4_parse_cidr() {
    local cidr="$1" addr len
    case "$cidr" in */*) ;; *) return 1 ;; esac
    addr="${cidr%/*}"
    len="${cidr#*/}"
    echo "$len" | grep -qE '^[0-9]{1,2}$' || return 1
    [ "$len" -ge 8 ] && [ "$len" -le 30 ] || return 1
    echo "$addr" | grep -qE '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$' || return 1

    local oldifs="$IFS" o i=0 bits mask net="" bc="" host_is_net=1 host_is_bc=1
    IFS=.
    set -- $addr
    IFS="$oldifs"
    for o in "$1" "$2" "$3" "$4"; do
        bits=$((len - 8 * i))
        [ "$bits" -lt 0 ] && bits=0
        [ "$bits" -gt 8 ] && bits=8
        mask=$(( (256 - (1 << (8 - bits))) & 255 ))
        net="${net:+$net.}$((o & mask))"
        bc="${bc:+$bc.}$(( (o & mask) | (255 - mask) ))"
        [ "$o" -eq $((o & mask)) ] || host_is_net=0
        [ "$o" -eq $(( (o & mask) | (255 - mask) )) ] || host_is_bc=0
        i=$((i + 1))
    done
    [ "$host_is_bc" = "1" ] && return 1

    local router="$addr"
    if [ "$host_is_net" = "1" ]; then
        router="${net%.*}.$(( ${net##*.} + 1 ))"
    fi
    echo "${net}/${len} ${router} ${len}"
}

# ---------------------------------------------------------------------------
# Node identity
# ---------------------------------------------------------------------------

UGLYMESH_SYSFS_NET="${UGLYMESH_SYSFS_NET:-/sys/class/net}"
UGLYMESH_BOARD_JSON="${UGLYMESH_BOARD_JSON:-/etc/board.json}"
UGLYMESH_NODE_PREFIX="${UGLYMESH_NODE_PREFIX:-maneta}"

# MAC used for the default node ID: the label MAC (printed on the device
# sticker, from board.json), else br-lan, else the first ethernet port.
get_node_mac() {
    local mac="" dev
    if [ -r "$UGLYMESH_BOARD_JSON" ] && command -v jsonfilter >/dev/null 2>&1; then
        mac=$(jsonfilter -i "$UGLYMESH_BOARD_JSON" -e '@.system.label_macaddr' 2>/dev/null)
    fi
    if [ -z "$mac" ]; then
        for dev in br-lan eth0 lan1 lan; do
            if [ -r "$UGLYMESH_SYSFS_NET/$dev/address" ]; then
                mac=$(cat "$UGLYMESH_SYSFS_NET/$dev/address")
                [ -n "$mac" ] && [ "$mac" != "00:00:00:00:00:00" ] && break
                mac=""
            fi
        done
    fi
    echo "$mac" | tr 'A-F' 'a-f'
}

# Default node ID: <prefix>-<last 4 hex digits of the node MAC>, e.g. maneta-cccd.
# Falls back to the ULA when no MAC can be read.
default_node_id() {
    local hex
    hex=$(get_node_mac | tr -d ':-' | sed -n 's/^.*\([0-9a-f]\{4\}\)$/\1/p')
    if [ -z "$hex" ]; then
        local ula
        ula=$(get_ula_prefix)
        [ -n "$ula" ] && hex=$(printf '%s' "$ula" | sha256sum | cut -c1-4)
    fi
    [ -n "$hex" ] || return 1
    echo "${UGLYMESH_NODE_PREFIX}-${hex}"
}

# Node ID to use when join gets no --id: keep the configured one, else a
# hand-set hostname, else default_node_id (OpenWrt's stock "OpenWrt" collides).
resolve_node_id() {
    local id
    id=$(uci -q get uglymesh.main.node_id)
    [ -n "$id" ] && { echo "$id"; return 0; }
    id=$(uci -q get system.@system[0].hostname)
    case "$id" in
        ""|OpenWrt|openwrt|OPENWRT|localhost) default_node_id ;;
        *) echo "$id" ;;
    esac
}

# ---------------------------------------------------------------------------
# UCI list helpers: touch only the values we own
# ---------------------------------------------------------------------------

# uci_list_has <config.section.option> <value>
uci_list_has() {
    local v
    for v in $(uci -q get "$1"); do
        [ "$v" = "$2" ] && return 0
    done
    return 1
}

# uci_list_ensure <config.section.option> <value>: add if missing
uci_list_ensure() {
    uci_list_has "$1" "$2" || uci add_list "$1=$2"
}

# uci_owned_list <config.section.option> <owned-key> [values...]
# Make the list contain exactly our current values out of the ones we own:
# values recorded under uglymesh.owned.<owned-key> by the previous run that
# are no longer wanted are removed, new ones added, anything else is kept.
uci_owned_list() {
    local path="$1" key="$2" v old
    shift 2
    old=$(uci -q get "uglymesh.owned.$key")
    for v in $old; do
        case " $* " in *" $v "*) ;; *) uci -q del_list "$path=$v" ;; esac
    done
    for v in "$@"; do
        uci_list_ensure "$path" "$v"
    done
    uci -q get uglymesh.owned >/dev/null || uci set uglymesh.owned=owned
    uci -q delete "uglymesh.owned.$key"
    for v in "$@"; do
        uci add_list "uglymesh.owned.$key=$v"
    done
    # Drop the option entirely if it became an empty list
    [ -n "$(uci -q get "$path")" ] || uci -q delete "$path"
    return 0
}

# ---------------------------------------------------------------------------
# Service restarts and apply-with-rollback
# ---------------------------------------------------------------------------

UGLYMESH_CONFIG_DIR="${UGLYMESH_CONFIG_DIR:-/etc/config}"
UGLYMESH_ROLLBACK_DIR="${UGLYMESH_ROLLBACK_DIR:-/etc/uglymesh/rollback}"
UGLYMESH_RUN_DIR="${UGLYMESH_RUN_DIR:-/tmp/uglymesh}"
UGLYMESH_SERVERS_FILE="${UGLYMESH_RUN_DIR}/babeldns.servers"
# Configs that join/apply touch (snapshot set for rollback)
UGLYMESH_MANAGED_CONFIGS="uglymesh system wireless network babeld dhcp firewall"
UGLYMESH_DEFAULT_ROLLBACK_TIMEOUT=120

# The dnsmasq servers-file must exist before dnsmasq starts: with procd-ujail
# it is bind-mounted into the jail, so it is also always written in place.
ensure_runtime_files() {
    mkdir -p "$UGLYMESH_RUN_DIR"
    [ -f "$UGLYMESH_SERVERS_FILE" ] || : > "$UGLYMESH_SERVERS_FILE"
}

restart_mesh_services() {
    log_info "Restarting network, wireless, dnsmasq, babeld, firewall and babeldns"
    /etc/init.d/network reload 2>/dev/null || /etc/init.d/network restart 2>/dev/null
    /etc/init.d/dnsmasq restart 2>/dev/null
    /etc/init.d/babeld restart 2>/dev/null
    /etc/init.d/firewall restart 2>/dev/null
    if [ "$(uci -q get uglymesh.main.joined)" = "1" ]; then
        /etc/init.d/babeldns enable 2>/dev/null
        /etc/init.d/babeldns restart 2>/dev/null
    else
        /etc/init.d/babeldns stop 2>/dev/null
    fi
    return 0
}

rollback_pending() {
    [ -f "$UGLYMESH_ROLLBACK_DIR/pending" ]
}

# Copy the managed configs aside. Configs that do not exist are recorded so a
# rollback removes them again.
rollback_snapshot() {
    local c
    rm -rf "$UGLYMESH_ROLLBACK_DIR"
    mkdir -p "$UGLYMESH_ROLLBACK_DIR/config" || return 1
    for c in $UGLYMESH_MANAGED_CONFIGS; do
        if [ -f "$UGLYMESH_CONFIG_DIR/$c" ]; then
            cp -p "$UGLYMESH_CONFIG_DIR/$c" "$UGLYMESH_ROLLBACK_DIR/config/$c" || return 1
        else
            : > "$UGLYMESH_ROLLBACK_DIR/config/$c.absent"
        fi
    done
    date +%s > "$UGLYMESH_ROLLBACK_DIR/created"
}

# Put the snapshot back (files only, no service restarts)
rollback_restore_files() {
    local c
    [ -d "$UGLYMESH_ROLLBACK_DIR/config" ] || return 1
    for c in $UGLYMESH_MANAGED_CONFIGS; do
        uci -q revert "$c" 2>/dev/null
        if [ -f "$UGLYMESH_ROLLBACK_DIR/config/$c" ]; then
            cp -p "$UGLYMESH_ROLLBACK_DIR/config/$c" "$UGLYMESH_CONFIG_DIR/$c"
        elif [ -f "$UGLYMESH_ROLLBACK_DIR/config/$c.absent" ]; then
            rm -f "$UGLYMESH_CONFIG_DIR/$c"
        fi
    done
    return 0
}

# Mark the applied state as pending; it is rolled back at <deadline> (epoch s)
rollback_mark_pending() {
    local timeout="$1"
    echo "$(( $(date +%s) + timeout ))" > "$UGLYMESH_ROLLBACK_DIR/pending"
}

rollback_clear() {
    rm -rf "$UGLYMESH_ROLLBACK_DIR"
}
