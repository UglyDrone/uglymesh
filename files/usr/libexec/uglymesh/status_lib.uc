// `uglymesh status` logic without side effects, shared by mesh_routers.uc,
// the status command and the tests. Load with:
//   let lib = loadfile(dir + "/status_lib.uc")();

// Flatten babeld's get_routes reply, both families (layout differs between versions)
function all_routes(b_routes) {
    let out = [];
    if (!b_routes)
        return out;
    if (type(b_routes) == "array")
        return [ ...b_routes ];
    for (let k in ["IPv4", "IPv6", "routes"])
        if (type(b_routes[k]) == "array")
            for (let r in b_routes[k]) push(out, r);
    return out;
}

function same48(a, b) {
    return a && b && length(a) == 16 && length(b) == 16 &&
        join(",", slice(a, 0, 6)) == join(",", slice(b, 0, 6));
}

// The IPv6 prefix this node serves its LAN from: the ULA prefix assigned from
// its own /48. A LAN can also hold ULA prefixes delegated from upstream: on
// 2026-12-15 maneta-d4be's LAN got maneta-001's fd27:22a5:eda3:8::/62 over
// its WAN first, and status showed that instead of its own. Falls back to the
// first ULA assignment. `assignments` is netifd's "ipv6-prefix-assignment".
function lan_ula_prefix(assignments, own_ula) {
    let own = own_ula ? iptoarr(split(own_ula, "/")[0]) : null;
    let first = null;
    for (let p in assignments || []) {
        let a = p ? iptoarr(p.address) : null;
        if (!a || length(a) != 16 || (a[0] & 0xfe) != 0xfc)
            continue;
        let s = sprintf("%s/%d", p.address, p.mask);
        if (same48(a, own))
            return s;
        first ??= s;
    }
    return first;
}

// The node's DNS authority, <prefix>::1, for an IPv6 prefix of any length up
// to /64. (Status used to strip a literal "/64" and append "1", which turned
// maneta-002's /60 into "fdd1:e616:cb3a:60::/601".)
function authority(prefix) {
    let a = prefix ? iptoarr(split(prefix, "/")[0]) : null;
    if (!a || length(a) != 16)
        return null;
    for (let i = 8; i < 15; i++) a[i] = 0;
    a[15] = 1;
    return arrtoip(a);
}

// UglyMesh puts a router on the first address of its IPv4 LAN (`--ipv4-lan`
// in network form, the derived /26, and every hand-set LAN so far:
// 192.168.1.1/24, 192.168.2.1/24). Null for /31 and /32.
function first_host(prefix) {
    let parts = split(prefix, "/");
    let a = iptoarr(parts[0]), len = +parts[1];
    if (!a || length(a) != 4 || len > 30)
        return null;
    // ucode integers are 64-bit, so no sign trouble at 2^31
    let n = a[0] * 16777216 + a[1] * 65536 + a[2] * 256 + a[3];
    let size = 1 << (32 - len);
    let host = n - n % size + 1;
    return arrtoip([ (host >> 24) & 255, (host >> 16) & 255, (host >> 8) & 255, host & 255 ]);
}

// Zone of each DNS server, from babeldns' dnsmasq servers-file
// ("server=/maneta-001.manet/fd27:22a5:eda3::1").
function parse_servers(text) {
    let out = {};
    for (let line in split(text || "", "\n")) {
        let m = match(line, /^server=\/([^\/]+)\/([^\/#\s]+)/);
        if (m)
            out[m[2]] = m[1];
    }
    return out;
}

// The other routers in the mesh, one entry per Babel router ID, from the
// routes this node installed: each router's IPv4 LANs (with the router
// address an operator can reach it at), whether it offers a default route,
// its DNS zone (if babeldns found it) and the best metric to it. Routes this
// node originates have no `via` and are skipped.
function mesh_routers(b_routes, zones) {
    let by_id = {};
    for (let r in all_routes(b_routes)) {
        let pfx = r.address || r.prefix;
        if (!r.installed || !r.via || !r.id || !pfx)
            continue;
        let e = by_id[r.id] ??= { id: r.id, zone: null, ipv4: [], gateway: false, metric: null };
        if (r.route_metric != null && (e.metric == null || r.route_metric < e.metric))
            e.metric = r.route_metric;
        let parts = split(pfx, "/");
        let a = iptoarr(parts[0]);
        if (!a)
            continue;
        if (+parts[1] == 0) {
            e.gateway = true;
        } else if (length(a) == 4) {
            if (!length(filter(e.ipv4, x => x.prefix == pfx)))
                push(e.ipv4, { prefix: pfx, router: first_host(pfx) });
        } else if ((a[0] & 0xfe) == 0xfc && !e.zone) {
            e.zone = zones?.[authority(pfx)] || null;
        }
    }
    let out = [];
    for (let id in sort(keys(by_id))) {
        let e = by_id[id];
        sort(e.ipv4, (x, y) => x.prefix < y.prefix ? -1 : (x.prefix > y.prefix ? 1 : 0));
        push(out, e);
    }
    return sort(out, (x, y) => {
        let kx = x.zone || ("~" + x.id), ky = y.zone || ("~" + y.id);
        return kx < ky ? -1 : (kx > ky ? 1 : 0);
    });
}

// One status line per router
function render_routers(list) {
    if (!length(list))
        return "    (none)\n";
    let out = "";
    for (let e in list) {
        let lans = map(e.ipv4, x => x.router ? sprintf("%s (LAN %s)", x.router, x.prefix) : x.prefix);
        out += sprintf("    - %s: %s%s, metric %s\n",
            e.zone || ("router ID " + e.id),
            length(lans) ? join(", ", lans) : "no IPv4 LAN",
            e.gateway ? ", default gateway" : "",
            e.metric ?? "?");
    }
    return out;
}

return {
    lan_ula_prefix: lan_ula_prefix,
    authority: authority,
    first_host: first_host,
    parse_servers: parse_servers,
    mesh_routers: mesh_routers,
    render_routers: render_routers,
};
