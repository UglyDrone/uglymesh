// Live data for `uglymesh status` (the logic is in status_lib.uc).
//   ucode status.uc lan-prefix <own ULA /48>   the LAN's own ULA prefix, e.g. fd27:7458:fbcd:60::/60
//   ucode status.uc routers <servers-file>     one line per other mesh router

let fs = require("fs");
let ubus = require("ubus");
let lib = loadfile(sourcepath(0, true) + "/status_lib.uc")();

let conn = ubus.connect();
let cmd = ARGV[0];

if (cmd == "lan-prefix") {
    let st = conn ? conn.call("network.interface.lan", "status") : null;
    let p = lib.lan_ula_prefix(st?.["ipv6-prefix-assignment"], ARGV[1]);
    if (p)
        print(p, "\n");
} else if (cmd == "routers") {
    let routes = conn ? conn.call("babeld", "get_routes") : null;
    let zones = lib.parse_servers(ARGV[1] ? fs.readfile(ARGV[1]) : "");
    print(lib.render_routers(lib.mesh_routers(routes, zones)));
} else {
    warn("usage: status.uc lan-prefix <ula> | routers <servers-file>\n");
    exit(1);
}
