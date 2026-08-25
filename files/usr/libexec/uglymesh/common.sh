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
