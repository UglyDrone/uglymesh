// Tests for files/usr/libexec/uglymesh/babeldns_lib.uc (run with ucode)

let lib = loadfile(sourcepath(0, true) + "/../files/usr/libexec/uglymesh/babeldns_lib.uc")();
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

// --- remote_prefixes -----------------------------------------------------------
let routes = {
    IPv6: [
        { address: "fdaa:1:2:60::/64", installed: true, via: "fe80::1", refmetric: 256 },
        { address: "fdbb:1:2:60::/64", installed: true, via: "fe80::2", refmetric: 512 },
        { address: "fdbb:1:2:60::/64", installed: true, via: "fe80::3", refmetric: 512 },   // duplicate
        { address: "fdcc:1:2:60::/64", installed: false, via: "fe80::4", refmetric: 256 },  // not installed
        { address: "2001:db8:0:1::/64", installed: true, via: "fe80::5", refmetric: 256 },  // not ULA
        { address: "fdc6:4151:d792:60::/64", installed: true, via: "fe80::6", refmetric: 256 }, // our /48
        { address: "fddd::/48", installed: true, via: "fe80::7", refmetric: 256 },          // not /64
    ],
};
eq("remote ULA /64s only, deduplicated, own /48 excluded",
   lib.remote_prefixes(routes, "fdc6:4151:d792::/48"),
   ["fdaa:1:2:60::/64", "fdbb:1:2:60::/64"]);
eq("array reply layout", lib.remote_prefixes([ routes.IPv6[0] ], null), ["fdaa:1:2:60::/64"]);
eq("no routes", lib.remote_prefixes(null, null), []);

// --- candidate_dns ---------------------------------------------------------------
eq("candidate dns", lib.candidate_dns("fdaa:1:2:60::/64"), "fdaa:1:2:60::1");

// --- parse_ptr ---------------------------------------------------------------------
let ns_busybox = "Server:\t\tfdaa:1:2:60::1\nAddress:\tfdaa:1:2:60::1:53\n\n1.0.0...ip6.arpa\tname = maneta-002.maneta-002.manet\n";
eq("PTR with expandhosts duplicate", lib.parse_ptr(ns_busybox, "manet", "maneta-cccd.manet"), { zone: "maneta-002.manet" });
eq("PTR plain", lib.parse_ptr("name = node1.manet.\n", "manet", ""), { zone: "node1.manet" });
eq("PTR outside base domain", lib.parse_ptr("name = evil.example.com\n", "manet", "").error != null, true);
eq("PTR base domain itself", lib.parse_ptr("name = x.manet\n", "x.manet", "").error != null, true);
eq("PTR own zone", lib.parse_ptr("name = maneta-cccd.manet\n", "manet", "maneta-cccd.manet").error != null, true);
eq("PTR junk characters", lib.parse_ptr("name = a/b.manet\n", "manet", "").error != null, true);
eq("no PTR", lib.parse_ptr("** server can't find\n", "manet", "").error, "no PTR record");

// --- update_cache: probes only new / due prefixes -------------------------------------
let probes = [];
let answers = { "fdaa:1:2:60::1": "a.manet", "fdbb:1:2:60::1": null };
function probe(server) { push(probes, server); return answers[server]; }
let opts = { retry_min: 10, retry_max: 40, refresh: 600, max_fails: 3 };
let cache = {};
let P = ["fdaa:1:2:60::/64", "fdbb:1:2:60::/64"];

eq("first pass changes", lib.update_cache(cache, P, 1000, probe, opts), true);
eq("first pass probes both", probes, ["fdaa:1:2:60::1", "fdbb:1:2:60::1"]);
eq("servers-file", lib.render_servers(cache), "server=/a.manet/fdaa:1:2:60::1\n");

probes = [];
eq("route event 1s later: nothing due", lib.update_cache(cache, P, 1001, probe, opts), false);
eq("no probes when nothing is new", probes, []);

probes = [];
lib.update_cache(cache, P, 1010, probe, opts);
eq("failed prefix retried after retry_min", probes, ["fdbb:1:2:60::1"]);
probes = [];
lib.update_cache(cache, P, 1025, probe, opts);
eq("backoff doubles (not due at +15)", probes, []);
answers["fdbb:1:2:60::1"] = "b.manet";
eq("retry at +20 succeeds and changes", lib.update_cache(cache, P, 1030, probe, opts), true);
eq("both zones", lib.render_servers(cache), "server=/a.manet/fdaa:1:2:60::1\nserver=/b.manet/fdbb:1:2:60::1\n");

probes = [];
let P3 = ["fdaa:1:2:60::/64", "fdbb:1:2:60::/64", "fdee:1:2:60::/64"];
answers["fdee:1:2:60::1"] = "e.manet";
lib.update_cache(cache, P3, 1040, probe, opts);
eq("new prefix: only it is probed", probes, ["fdee:1:2:60::1"]);

eq("prefix gone: zone dropped", lib.update_cache(cache, ["fdaa:1:2:60::/64"], 1050, probe, opts), true);
eq("only a left", lib.render_servers(cache), "server=/a.manet/fdaa:1:2:60::1\n");

probes = [];
lib.update_cache(cache, ["fdaa:1:2:60::/64"], 1000 + 600, probe, opts);
eq("known zone re-checked after refresh", probes, ["fdaa:1:2:60::1"]);

// A known zone survives transient refresh failures
answers["fdaa:1:2:60::1"] = null;
let t = 1600 + 600;
eq("1st failed refresh keeps zone", lib.update_cache(cache, ["fdaa:1:2:60::/64"], t, probe, opts), false);
t += 10;
eq("2nd failed refresh keeps zone", lib.update_cache(cache, ["fdaa:1:2:60::/64"], t, probe, opts), false);
t += 20;
eq("3rd failed refresh drops zone", lib.update_cache(cache, ["fdaa:1:2:60::/64"], t, probe, opts), true);
eq("empty servers-file", lib.render_servers(cache), "");

// Two prefixes claiming one zone: one server line
let c2 = {
    "fd02::/64": { server: "fd02::1", zone: "x.manet", next: 9e9, fails: 0 },
    "fd01::/64": { server: "fd01::1", zone: "x.manet", next: 9e9, fails: 0 },
};
eq("one line per zone", lib.render_servers(c2), "server=/x.manet/fd01::1\n");

if (failed > 0)
    exit(1);
