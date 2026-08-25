#!/usr/bin/ucode

let fs = require("fs");
let ubus = require("ubus");

// Configuration directory and file paths
let CONF_DIR = "/tmp/uglymesh";
let CONF_FILE = CONF_DIR + "/babeldns.conf";
let CONF_TMP = CONF_DIR + "/babeldns.conf.tmp";

// Read local node configuration from UCI
let node_id = "";
let base_domain = "";
let ula_prefix = "";

function load_node_config() {
    let p1 = fs.popen("uci -q get uglymesh.main.node_id");
    if (p1) { node_id = trim(p1.read("all")); p1.close(); }
    
    let p2 = fs.popen("uci -q get uglymesh.main.base_domain");
    if (p2) { base_domain = trim(p2.read("all")); p2.close(); }
    
    let p3 = fs.popen("uci -q get network.globals.ula_prefix");
    if (p3) { ula_prefix = trim(p3.read("all")); p3.close(); }

    if (!base_domain) base_domain = "manet";
}

load_node_config();
let own_zone = node_id ? (node_id + "." + base_domain) : "";

function log_msg(msg) {
    fs.popen(sprintf("logger -t babeldns '%s'", msg));
}

// Direct reverse DNS lookup (PTR probe) against remote candidate server
function probe_dns_zone(server_ip) {
    if (!server_ip) return null;
    
    let cmd = sprintf("nslookup %s %s 2>/dev/null", server_ip, server_ip);
    let p = fs.popen(cmd);
    if (!p) return null;
    
    let out = p.read("all");
    p.close();
    
    if (!out) return null;

    // Parse nslookup output for name
    // Format line: "name = maneta-002.maneta-002.manet" or "maneta-002.manet."
    let host = null;
    for (let line in split(out, "\n")) {
        line = trim(line);
        if (index(line, "name =") >= 0) {
            host = trim(split(line, "=")[1]);
            break;
        } else if (index(line, "name:") >= 0) {
            host = trim(split(line, ":")[1]);
            break;
        }
    }

    if (!host) {
        log_msg(sprintf("PTR probe to %s returned no PTR record or failed", server_ip));
        return null;
    }

    // Strip trailing dot if present
    if (substr(host, -1) == ".") {
        host = substr(host, 0, length(host) - 1);
    }

    // Extract remote zone
    // Example host: maneta-002.maneta-002.manet -> zone: maneta-002.manet
    // Example host: node1.manet -> zone: node1.manet
    let parts = split(host, ".");
    if (length(parts) < 2) {
        log_msg(sprintf("PTR response %s from %s is not a valid domain name", host, server_ip));
        return null;
    }

    let derived_zone = "";
    if (length(parts) >= 3 && parts[0] == parts[1]) {
        // Duplicated prefix pattern: maneta-002.maneta-002.manet
        derived_zone = join(".", slice(parts, 1));
    } else {
        derived_zone = host;
    }

    // Validation rules:
    // 1. Syntactically valid zone below base domain
    let suffix = "." + base_domain;
    if (substr(derived_zone, -length(suffix)) != suffix) {
        log_msg(sprintf("Validation failed for PTR response %s from %s: does not end with base domain %s", derived_zone, server_ip, suffix));
        return null;
    }

    // 2. Zone is not the local node's own zone
    if (own_zone && derived_zone == own_zone) {
        log_msg(sprintf("Ignoring PTR response %s from %s: matches local node zone", derived_zone, server_ip));
        return null;
    }

    log_msg(sprintf("Successfully discovered remote zone %s via candidate DNS %s", derived_zone, server_ip));
    return derived_zone;
}

// Reconcile DNS forwarding configuration from Babel routes
function reconcile_dns() {
    load_node_config();
    
    let discovered_servers = {};
    let conn = ubus.connect();
    
    if (conn) {
        let b_routes = conn.call("babeld", "get_routes");
        let r_list = [];
        if (b_routes) {
            if (b_routes.IPv6) { for (let r in b_routes.IPv6) push(r_list, r); }
            if (b_routes.routes) { for (let r in b_routes.routes) push(r_list, r); }
            if (type(b_routes) == "array") { for (let r in b_routes) push(r_list, r); }
        }

        for (let r in r_list) {
            let pfix = r.address || r.prefix;
            // Look for remote IPv6 /64 routes (installed routes with via hop or remote origin)
            if (r.installed && pfix && (r.via || r.refmetric > 0 || !r.installed_locally)) {
                let parts = split(pfix, "/");
                if (length(parts) == 2 && parts[1] == "64") {
                    let prefix_addr = parts[0];
                    // Ignore non-ULA or local prefixes
                    let p_low = lc(prefix_addr);
                    if (substr(p_low, 0, 2) == "fd" || substr(p_low, 0, 2) == "fc") {
                        // Construct candidate DNS IP prefix::1
                        let cand_dns = prefix_addr;
                        if (substr(cand_dns, -2) == "::") {
                            cand_dns = cand_dns + "1";
                        } else if (substr(cand_dns, -1) == ":") {
                            cand_dns = cand_dns + "1";
                        } else {
                            cand_dns = cand_dns + "::1";
                        }

                        log_msg(sprintf("Inspecting remote IPv6 /64 prefix %s -> candidate DNS %s", pfix, cand_dns));

                        // Probe PTR for remote zone
                        let zone = probe_dns_zone(cand_dns);
                        if (zone) {
                            discovered_servers[zone] = cand_dns;
                        }
                    }
                }
            }
        }
        conn.disconnect();
    }

    // Prepare temporary file content
    fs.mkdir(CONF_DIR);
    let tmp_file = fs.open(CONF_TMP, "w");
    if (!tmp_file) {
        log_msg("Failed to open temporary babeldns config file for writing");
        return;
    }

    tmp_file.write("# Automatically generated by BabelDNS service - DO NOT EDIT\n");
    for (let zone, dns_ip in discovered_servers) {
        tmp_file.write(sprintf("server=/%s/%s\n", zone, dns_ip));
    }
    tmp_file.close();

    // Atomic compare and swap
    let old_content = "";
    let f_old = fs.open(CONF_FILE, "r");
    if (f_old) {
        old_content = f_old.read("all");
        f_old.close();
    }

    let f_new = fs.open(CONF_TMP, "r");
    let new_content = f_new ? f_new.read("all") : "";
    if (f_new) f_new.close();

    if (old_content != new_content) {
        fs.rename(CONF_TMP, CONF_FILE);
        log_msg(sprintf("Updated BabelDNS forwarding rules (%d zones discovered). Restarting dnsmasq.", length(keys(discovered_servers))));
        fs.popen("/etc/init.d/dnsmasq restart 2>/dev/null");
    } else {
        fs.unlink(CONF_TMP);
    }
}

// Initial reconciliation at service start
log_msg("BabelDNS service started. Performing initial reconciliation.");
reconcile_dns();

// Event Loop: Monitor kernel IPv6 route events with 1-second debounce
let p_mon = fs.popen("ip -6 monitor route");
if (!p_mon) {
    log_msg("Failed to start ip -6 monitor route");
    exit(1);
}

let last_trigger = 0;
while (true) {
    let line = p_mon.read("line");
    if (line == null) break;
    
    // Simple 1-second debounce logic
    // In ucode, read loop triggers on route lines; pause brief window before reconciling
    fs.popen("sleep 1");
    reconcile_dns();
}

p_mon.close();
