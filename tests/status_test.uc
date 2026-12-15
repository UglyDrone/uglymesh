// Tests for files/usr/libexec/uglymesh/status_lib.uc (run with ucode)

let lib = loadfile(sourcepath(0, true) + "/../files/usr/libexec/uglymesh/status_lib.uc")();
let failed = 0;

function eq(name, got, want) {
    let g = sprintf("%J", got), w = sprintf("%J", want);
    if (g == w) {
        print("ok   ", name, "\n");
    } else {
        failed++;
        print("FAIL ", name, "\n       got:      ", g, "\n       expected: ", w, "\n");
    }
}

// --- lan_ula_prefix: own /48 first, even when a delegated ULA comes first -----
let assign = [
    { address: "fdaa:1:2:8::", mask: 62 },     // delegated over the WAN by an upstream router
    { address: "2001:db8:0:10::", mask: 60 },  // not a ULA
    { address: "fdbb:3:4:60::", mask: 60 },    // our own /48
];
eq("own ULA prefix chosen over a delegated one", lib.lan_ula_prefix(assign, "fdbb:3:4::/48"), "fdbb:3:4:60::/60");
eq("first ULA when none is from our /48", lib.lan_ula_prefix(assign, "fdcc:5:6::/48"), "fdaa:1:2:8::/62");
eq("first ULA without an own ULA", lib.lan_ula_prefix(assign, null), "fdaa:1:2:8::/62");
eq("no ULA assignment", lib.lan_ula_prefix([ assign[1] ], "fdbb:3:4::/48"), null);
eq("no assignments", lib.lan_ula_prefix(null, "fdbb:3:4::/48"), null);

// --- authority: <prefix>::1 for any prefix length ------------------------------------
eq("authority of a /60 (was \"…/601\")", lib.authority("fdbb:3:4:60::/60"), "fdbb:3:4:60::1");
eq("authority of a /64", lib.authority("fdbb:3:4:60::/64"), "fdbb:3:4:60::1");
eq("authority of a /48", lib.authority("fdbb:3:4::/48"), "fdbb:3:4::1");
eq("authority of nothing", lib.authority(null), null);

// --- first_host ------------------------------------------------------------------------
eq("first host of a /24", lib.first_host("192.168.2.0/24"), "192.168.2.1");
eq("first host of a /26", lib.first_host("10.4.77.128/26"), "10.4.77.129");
eq("first host of an unaligned prefix", lib.first_host("10.4.77.130/26"), "10.4.77.129");
eq("no router address in a /32", lib.first_host("10.0.0.5/32"), null);

// --- parse_servers --------------------------------------------------------------------
eq("servers-file", lib.parse_servers("# babeldns\nserver=/node-a.manet/fdaa:1:2::1\nserver=/node-b.manet/fdbb:3:4:60::1\nnot a server line\n"),
   { "fdaa:1:2::1": "node-a.manet", "fdbb:3:4:60::1": "node-b.manet" });

// --- mesh_routers ------------------------------------------------------------------------
// Shapes as babeld's ubus get_routes gives them: several routes per prefix
// (one per neighbour), only the selected one installed.
let routes = {
    IPv4: [
        { address: "192.168.1.0/24", id: "aa:aa", via: "fe80::1", installed: true, route_metric: 256, refmetric: 0 },
        { address: "192.168.1.0/24", id: "aa:aa", via: "fe80::2", installed: false, route_metric: 832, refmetric: 256 },
        { address: "0.0.0.0/0", id: "aa:aa", via: "fe80::1", installed: true, route_metric: 256, refmetric: 0 },
        { address: "10.4.77.128/26", id: "bb:bb", via: "fe80::2", installed: true, route_metric: 576, refmetric: 0 },
        { address: "10.9.9.0/24", id: "cc:cc", via: "fe80::2", installed: true, route_metric: 900, refmetric: 324 },
        { address: "10.8.8.0/24", id: "dd:dd", installed: true, route_metric: 0 },  // our own: no via
    ],
    IPv6: [
        { address: "fdaa:1:2::/64", id: "aa:aa", via: "fe80::1", installed: true, route_metric: 256, refmetric: 0 },
        { address: "fdbb:3:4:60::/64", id: "bb:bb", via: "fe80::2", installed: true, route_metric: 512, refmetric: 0 },
        { address: "fdee:7:8:60::/64", id: "cc:cc", via: "fe80::2", installed: true, route_metric: 900, refmetric: 324 },
    ],
};
let zones = { "fdaa:1:2::1": "node-a.manet", "fdbb:3:4:60::1": "node-b.manet" };
let list = lib.mesh_routers(routes, zones);
eq("one entry per other router, named ones first", map(list, e => e.zone || e.id), ["node-a.manet", "node-b.manet", "cc:cc"]);
eq("router LAN and address", list[1].ipv4, [{ prefix: "10.4.77.128/26", router: "10.4.77.129" }]);
eq("installed route only, no duplicate", list[0].ipv4, [{ prefix: "192.168.1.0/24", router: "192.168.1.1" }]);
eq("default route marks a gateway", [ list[0].gateway, list[1].gateway ], [ true, false ]);
eq("best metric", map(list, e => e.metric), [ 256, 512, 900 ]);
eq("rendered", lib.render_routers(list),
   "    - node-a.manet: 192.168.1.1 (LAN 192.168.1.0/24), default gateway, metric 256\n" +
   "    - node-b.manet: 10.4.77.129 (LAN 10.4.77.128/26), metric 512\n" +
   "    - router ID cc:cc: 10.9.9.1 (LAN 10.9.9.0/24), metric 900\n");
eq("no routes", lib.render_routers(lib.mesh_routers(null, {})), "    (none)\n");
eq("array reply layout", map(lib.mesh_routers([ routes.IPv4[3] ], null), e => e.id), [ "bb:bb" ]);

if (failed)
    exit(1);
