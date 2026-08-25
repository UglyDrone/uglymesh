#!/usr/bin/ucode

let fs = require("fs");
let ubus = require("ubus");

// Get argument (ULA prefix) or read from network config
let ula_prefix = ARGV[0];

if (!ula_prefix) {
    let p = fs.popen("uci -q get network.globals.ula_prefix");
    if (p) {
        ula_prefix = trim(p.read("all"));
        p.close();
    }
}

if (!ula_prefix || ula_prefix == "") {
    warn("Error: No ULA prefix found in OpenWrt configuration.\n");
    exit(1);
}

// Normalize ULA string: lowercase, trim whitespace
let norm_ula = lc(trim(ula_prefix));

// Compute SHA-256 hash using digest module or sha256 command fallback
let hash_hex = "";
try {
    let digest = require("digest");
    if (digest && digest.sha256) {
        hash_hex = digest.sha256(norm_ula);
    }
} catch (e) {
    // Fallback to sha256sum binary if digest module unavailable
}

if (!hash_hex) {
    let p = fs.popen("printf '%s' '" + norm_ula + "' | sha256sum");
    if (p) {
        let out = p.read("all");
        p.close();
        if (out) {
            hash_hex = split(trim(out), "%s+")[0];
        }
    }
}

if (!hash_hex || length(hash_hex) < 8) {
    warn("Error: Failed to compute SHA-256 hash of ULA prefix.\n");
    exit(1);
}

// Take first 8 hex characters (32 bits) and convert to integer
let sub_hex = substr(hash_hex, 0, 8);
let val = hex(sub_hex);
if (val == null) {
    val = 0;
}

// 10.0.0.0/8 has 262144 /26 subnets (2^18)
let subnets_count = 262144;
let idx = val % subnets_count;

// Calculate octets
let octet2 = (idx >> 10) & 0xff;
let octet3 = (idx >> 2) & 0xff;
let octet4 = (idx & 3) * 64;

let derived_subnet = sprintf("10.%d.%d.%d/26", octet2, octet3, octet4);
let router_ip = sprintf("10.%d.%d.%d", octet2, octet3, octet4 + 1);

// Read existing configured IPv4 LAN from uglymesh or network config
let existing_ipv4_lan = "";
let p_existing = fs.popen("uci -q get uglymesh.main.ipv4_lan");
if (p_existing) {
    existing_ipv4_lan = trim(p_existing.read("all"));
    p_existing.close();
}

if (!existing_ipv4_lan) {
    let p_net = fs.popen("uci -q get network.lan.ipaddr");
    if (p_net) {
        let net_ip = trim(p_net.read("all"));
        p_net.close();
        if (net_ip) {
            let parts = split(net_ip, "/");
            let ip_parts = split(parts[0], ".");
            if (length(ip_parts) == 4) {
                let oct4 = (int(ip_parts[3]) / 64) * 64;
                existing_ipv4_lan = sprintf("%s.%s.%s.%d/26", ip_parts[0], ip_parts[1], ip_parts[2], oct4);
            }
        }
    }
}

// Check for collisions with active Babel routes
let collision_found = false;

// If existing local config already matches derived subnet, this node is rejoining with its own subnet
if (!existing_ipv4_lan || existing_ipv4_lan != derived_subnet) {
    let conn = ubus.connect();
    if (conn) {
        let b_routes = conn.call("babeld", "get_routes");
        let r_list = [];
        if (b_routes) {
            if (b_routes.IPv4) { for (let r in b_routes.IPv4) push(r_list, r); }
            if (b_routes.routes) { for (let r in b_routes.routes) push(r_list, r); }
            if (type(b_routes) == "array") { for (let r in b_routes) push(r_list, r); }
        }
        for (let r in r_list) {
            let pfix = r.address || r.prefix;
            // Collision occurs only if prefix matches AND route is received from a remote via hop with refmetric > 0
            if (pfix == derived_subnet && r.installed && r.via && r.via != "" && r.refmetric > 0) {
                collision_found = true;
                break;
            }
        }
        conn.disconnect();
    }

    // Fallback collision check via ip route (must contain 'via' indicating a remote gateway)
    if (!collision_found) {
        let p = fs.popen("ip -4 route show proto babel");
        if (p) {
            let routes_txt = p.read("all");
            p.close();
            if (routes_txt) {
                for (let line in split(routes_txt, "\n")) {
                    if (index(line, derived_subnet) >= 0 && index(line, "via") >= 0) {
                        collision_found = true;
                        break;
                    }
                }
            }
        }
    }
}

if (collision_found) {
    warn(sprintf("IPv4 Derivation Collision Error: Derived subnet %s is already advertised by another Babel node!\n", derived_subnet));
    exit(2);
}

print(sprintf("%s %s\n", derived_subnet, router_ip));
exit(0);
