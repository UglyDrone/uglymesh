// BabelDNS logic without side effects, shared by babeldns_daemon.uc and the
// tests. Load with: let lib = loadfile(dir + "/babeldns_lib.uc")();

// Flatten babeld's get_routes reply (layout differs between versions)
function route_list(b_routes) {
    let r_list = [];
    if (!b_routes)
        return r_list;
    if (type(b_routes) == "array") {
        for (let r in b_routes) push(r_list, r);
        return r_list;
    }
    for (let k in ["IPv6", "routes"])
        if (type(b_routes[k]) == "array")
            for (let r in b_routes[k]) push(r_list, r);
    return r_list;
}

// First 48 bits of an IPv6 prefix as a string, or null
function prefix48(addr) {
    let a = iptoarr(addr);
    if (!a || length(a) != 16)
        return null;
    return join(",", slice(a, 0, 6));
}

// Remote ULA /64 prefixes that are installed and not inside our own /48
function remote_prefixes(b_routes, own_ula) {
    let own48 = own_ula ? prefix48(split(own_ula, "/")[0]) : null;
    let seen = {};
    let out = [];
    for (let r in route_list(b_routes)) {
        let pfix = r.address || r.prefix;
        if (!r.installed || !pfix)
            continue;
        if (!(r.via || r.refmetric > 0 || !r.installed_locally))
            continue;
        let parts = split(pfix, "/");
        if (length(parts) != 2 || parts[1] != "64")
            continue;
        let a = iptoarr(parts[0]);
        if (!a || length(a) != 16 || (a[0] & 0xfe) != 0xfc)
            continue;   // not a ULA (fc00::/7)
        if (own48 && prefix48(parts[0]) == own48)
            continue;   // our own LAN
        let key = arrtoip(a) + "/64";
        if (!seen[key]) {
            seen[key] = true;
            push(out, key);
        }
    }
    return sort(out);
}

// Candidate DNS server of a remote /64: <prefix>::1
function candidate_dns(prefix) {
    let a = iptoarr(split(prefix, "/")[0]);
    if (!a || length(a) != 16)
        return null;
    for (let i = 8; i < 15; i++) a[i] = 0;
    a[15] = 1;
    return arrtoip(a);
}

// Parse nslookup output for the PTR name and turn it into a zone below
// base_domain. Returns { zone } or { error }.
function parse_ptr(out, base_domain, own_zone) {
    let host = null;
    for (let line in split(out || "", "\n")) {
        line = trim(line);
        if (index(line, "name =") >= 0) {
            host = trim(split(line, "=")[1]);
            break;
        } else if (index(line, "name:") >= 0) {
            host = trim(split(line, ":")[1]);
            break;
        }
    }
    if (!host)
        return { error: "no PTR record" };

    host = lc(host);
    if (substr(host, -1) == ".")
        host = substr(host, 0, length(host) - 1);

    let parts = split(host, ".");
    if (length(parts) < 2)
        return { error: sprintf("PTR name %s is not a domain name", host) };

    // maneta-002.maneta-002.manet (expandhosts) -> maneta-002.manet
    let zone = (length(parts) >= 3 && parts[0] == parts[1]) ? join(".", slice(parts, 1)) : host;

    if (!match(zone, /^[a-z0-9-]+(\.[a-z0-9-]+)+$/))
        return { error: sprintf("PTR name %s has invalid characters", host) };

    let suffix = "." + lc(base_domain);
    if (length(zone) <= length(suffix) || substr(zone, -length(suffix)) != suffix)
        return { error: sprintf("zone %s is not below %s", zone, base_domain) };

    if (own_zone && zone == lc(own_zone))
        return { error: sprintf("zone %s is our own", zone) };

    return { zone: zone };
}

// Update the prefix -> zone cache. Probes only prefixes that are new or
// whose retry/refresh time has come. probe(server) returns a zone or null.
// A known zone survives up to opts.max_fails failed refreshes in a row.
// Returns true when the set of zones changed.
function update_cache(cache, prefixes, now, probe, opts) {
    let retry_min = opts?.retry_min ?? 15;
    let retry_max = opts?.retry_max ?? 300;
    let refresh = opts?.refresh ?? 600;
    let max_fails = opts?.max_fails ?? 3;
    let changed = false;

    let want = {};
    for (let p in prefixes) want[p] = true;

    for (let p in keys(cache)) {
        if (!want[p]) {
            if (cache[p].zone) changed = true;
            delete cache[p];
        }
    }

    for (let p in prefixes) {
        let e = cache[p];
        if (!e) {
            let server = candidate_dns(p);
            if (!server) continue;
            e = cache[p] = { server: server, zone: null, next: 0, fails: 0 };
        }
        if (now < e.next)
            continue;

        let zone = probe(e.server);
        if (zone) {
            if (zone != e.zone) changed = true;
            e.zone = zone;
            e.fails = 0;
            e.next = now + refresh;
        } else {
            e.fails++;
            if (e.zone && e.fails >= max_fails) {
                e.zone = null;
                changed = true;
            }
            let backoff = retry_min;
            for (let i = 1; i < e.fails && backoff < retry_max; i++) backoff *= 2;
            e.next = now + (backoff < retry_max ? backoff : retry_max);
        }
    }
    return changed;
}

// dnsmasq servers-file content (only server= lines are allowed there).
// One server per zone; ties go to the lowest prefix.
function render_servers(cache) {
    let by_zone = {};
    for (let p in sort(keys(cache))) {
        let e = cache[p];
        if (e.zone && !by_zone[e.zone])
            by_zone[e.zone] = e.server;
    }
    let out = "";
    for (let z in sort(keys(by_zone)))
        out += sprintf("server=/%s/%s\n", z, by_zone[z]);
    return out;
}

return {
    route_list: route_list,
    remote_prefixes: remote_prefixes,
    candidate_dns: candidate_dns,
    parse_ptr: parse_ptr,
    update_cache: update_cache,
    render_servers: render_servers,
};
