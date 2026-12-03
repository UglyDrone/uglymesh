#!/usr/bin/ucode
//
// BabelDNS: forward the .<base_domain> zones of other mesh nodes.
//
// Remote ULA /64 prefixes are read from babeld; each new prefix's DNS
// server (<prefix>::1) is asked for its own PTR name, which gives the
// node's zone. Results are cached per prefix, so only new prefixes are
// probed (failures are retried with backoff, known zones re-checked every
// `dns_refresh` seconds). Route events from `ip -6 monitor route` only mark
// the state dirty; reconciling happens at most once per `dns_interval`
// seconds. The zone forwarders go into a dnsmasq servers-file, written in
// place (it may be bind-mounted into dnsmasq's jail), and dnsmasq re-reads
// it on SIGHUP, so it is never restarted for a zone change.
//
// Legacy mode: until `uglymesh apply` has moved dnsmasq to the servers-file,
// dnsmasq still loads /tmp/uglymesh/babeldns.conf (conf_file) and would not
// start without it, so that file is kept and dnsmasq restarted on changes.

let fs = require("fs");
let ubus = require("ubus");

let lib = loadfile(sourcepath(0, true) + "/babeldns_lib.uc")();

let RUN_DIR = "/tmp/uglymesh";
let SERVERS_FILE = RUN_DIR + "/babeldns.servers";
let LEGACY_CONF = RUN_DIR + "/babeldns.conf";

function log_msg(msg) {
    system(["logger", "-t", "babeldns", msg]);
}

function uci_get(path) {
    let p = fs.popen("uci -q get " + path);
    if (!p) return "";
    let v = trim(p.read("all") || "");
    p.close();
    return v;
}

function int_opt(path, dflt) {
    let v = int(uci_get(path));
    return (v > 0) ? v : dflt;
}

let node_id = uci_get("uglymesh.main.node_id");
let base_domain = uci_get("uglymesh.main.base_domain") || "manet";
let ula_prefix = uci_get("network.globals.ula_prefix") || uci_get("uglymesh.main.ula_prefix");
let own_zone = node_id ? (node_id + "." + base_domain) : "";

let INTERVAL = int_opt("uglymesh.main.dns_interval", 5);      // min s between reconciles
let REFRESH = int_opt("uglymesh.main.dns_refresh", 600);      // re-check known zones
let PERIODIC = 30;                                             // reconcile even without events
// dnsmasq not yet switched to the servers-file by `uglymesh apply`
let LEGACY = uci_get("dhcp.@dnsmasq[0].serversfile") != SERVERS_FILE;
let TARGET = LEGACY ? LEGACY_CONF : SERVERS_FILE;

let cache_opts = { retry_min: 15, retry_max: 300, refresh: REFRESH, max_fails: 3 };

let cache = {};
let conn = null;

function bus() {
    if (!conn)
        conn = ubus.connect();
    return conn;
}

function probe(server) {
    let p = fs.popen(sprintf("nslookup %s %s 2>/dev/null", server, server));
    if (!p) return null;
    let out = p.read("all");
    p.close();
    let res = lib.parse_ptr(out, base_domain, own_zone);
    if (res.error) {
        log_msg(sprintf("PTR probe of %s: %s", server, res.error));
        return null;
    }
    log_msg(sprintf("Zone %s is served by %s", res.zone, server));
    return res.zone;
}

function read_file(path) {
    let f = fs.open(path, "r");
    if (!f) return null;
    let s = f.read("all");
    f.close();
    return s ?? "";
}

// Truncate and rewrite (same inode), see header
function write_in_place(path, content) {
    let f = fs.open(path, "w");
    if (!f) return false;
    f.write(content);
    f.close();
    return true;
}

function hup_dnsmasq() {
    let c = bus();
    let ok = c ? c.call("service", "signal", { name: "dnsmasq", signal: 1 }) : null;
    if (ok == null)
        system("killall -HUP dnsmasq 2>/dev/null");
}

function reconcile() {
    let c = bus();
    let routes = c ? c.call("babeld", "get_routes") : null;
    if (c && routes == null)
        conn = null;    // babeld restarted or bus gone: reconnect next time

    let prefixes = lib.remote_prefixes(routes, ula_prefix);
    lib.update_cache(cache, prefixes, time(), probe, cache_opts);

    let content = lib.render_servers(cache);
    if (content != read_file(TARGET)) {
        if (!write_in_place(TARGET, content)) {
            log_msg("Failed to write " + TARGET);
            return;
        }
        let n = (content == "") ? 0 : length(split(trim(content), "\n"));
        if (LEGACY) {
            log_msg(sprintf("Updated zone forwarders (%d zones); restarting dnsmasq (legacy config, run 'uglymesh apply')", n));
            system("/etc/init.d/dnsmasq restart 2>/dev/null");
        } else {
            log_msg(sprintf("Updated zone forwarders (%d zones); signalling dnsmasq", n));
            hup_dnsmasq();
        }
    }
}

// Startup
fs.mkdir(RUN_DIR);
if (!LEGACY && uci_get("dhcp.@dnsmasq[0].conf_file") != LEGACY_CONF)
    fs.unlink(LEGACY_CONF);
if (read_file(TARGET) == null) {
    // dnsmasq started without the file: with the servers-file its jail lacks
    // the mount, with the legacy conf_file it did not start at all. Create
    // it and restart dnsmasq once (normally /etc/init.d/uglymesh creates the
    // servers-file at boot, before dnsmasq starts).
    write_in_place(TARGET, "");
    system("/etc/init.d/dnsmasq restart 2>/dev/null");
}

log_msg(sprintf("BabelDNS started (zone %s, interval %ds%s)", own_zone || "-", INTERVAL,
                LEGACY ? ", legacy dnsmasq config: run 'uglymesh apply'" : ""));
reconcile();

// Route events and a ticker on one pipe; reconcile only on ticks
let mon = fs.popen(sprintf("ip -6 monitor route & while sleep %d; do echo babeldns-tick; done", INTERVAL));
if (!mon) {
    log_msg("Failed to start ip -6 monitor route");
    exit(1);
}

let dirty = false;
let last = time();
while (true) {
    let line = mon.read("line");
    if (line == null || line == "")
        break;
    if (trim(line) != "babeldns-tick") {
        dirty = true;
        continue;
    }
    let now = time();
    if (dirty || now - last >= PERIODIC) {
        dirty = false;
        last = now;
        reconcile();
    }
}

mon.close();
log_msg("Route monitor ended; exiting (procd respawns)");
exit(1);
