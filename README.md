# UglyMesh V0 — Self-Configuring OpenWrt MANET

UglyMesh V0 turns a stock OpenWrt router into a self-configuring dual-radio Level 3 MANET node with minimal operator input.

It operates completely independently without requiring Internet connectivity, MQTT brokers, FleetManager, or any centralized controller.

---

## 1. Architecture & Networking Stack

UglyMesh enforces a strict bottom-up network dependency direction:

```
802.11s (Dual-radio 5GHz + 2.4GHz) / batman-adv
       ↓
IPv6 Link-Local transit addresses
       ↓
Babel Routing Daemon (Babeld)
       ↓
IPv4 LAN (/26 derived, or set) + IPv6 ULA /64 routed prefixes
       ↓
BabelDNS Service & local dnsmasq
       ↓
Ordinary IP Applications
```

### Core Architectural Principles
* **UCI as Single Source of Truth**: All persistent configuration resides in `/etc/config/uglymesh`. Native OpenWrt packages (`/etc/config/network`, `/etc/config/wireless`, `/etc/config/babeld`, `/etc/config/dhcp`, `/etc/config/firewall`, `/etc/config/system`) are reconciled cleanly: only the entries UglyMesh owns are added, changed or removed, so local additions survive a re-apply (see [Owned entries](#owned-entries)).
* **One routing layer per job**: 802.11s only forms single-hop peer links (`mesh_fwding '0'`); batman-adv does multi-hop forwarding inside each band (`batmesh` on 5 GHz, `batmesh2` on 2.4 GHz); Babel routes IP between the nodes' LAN prefixes and chooses between the two bands, each of which looks like a single link to it. Both are Babel `wireless` interfaces, so packet loss raises a band's cost and traffic moves to 2.4 GHz as 5 GHz fades at range (base costs: `babel_rxcost`).
* **Reload-safe radio wiring**: each mesh `wifi-iface` is attached to its batman-adv hard interface (`network 'meshif'` on 5 GHz, `'meshif2'` on 2.4 GHz), and the `batadv_hardif` interfaces name no device, the standard OpenWrt way. netifd then re-adds a radio to batman-adv whenever the Wi-Fi interface is recreated. (Earlier versions put the radios in `mesh` / `lan mesh` and named the device in the hardif; after any `network reload` that touched the radios, batman-adv lost both radios and the 2.4 GHz one landed in `br-lan`, until a reboot.)
* **IPv6 Transit**: MANET transit uses standard IPv6 link-local addresses (`fe80::...`). No IPv4 transit addresses (such as `10.10.10.0/24`) are assigned to transit interfaces.
* **Deterministic IPv4 Derivation**: On first join, a unique IPv4 `/26` subnet is deterministically derived from the node's OpenWrt ULA `/48` using a SHA-256 hash modulo 262,144 (providing 262,144 possible subnets in `10.0.0.0/8`). Once `ipv4_lan` is set it is never changed by `join` unless you pass `--renumber`; infrastructure nodes (e.g. a GCS router) can use any LAN with `--ipv4-lan`.
* **BabelDNS Federation**: Procd-managed service (`babeldns`) reads the remote IPv6 LAN `/64` prefixes from Babeld, asks each new prefix's DNS server (`prefix::1`) for its PTR name, validates the zone, and writes `server=/<zone>/<ip>` lines to a dnsmasq servers-file (`/tmp/uglymesh/babeldns.servers`). Prefix→zone results are cached, so only new prefixes are probed (failures retried with backoff, known zones re-checked every 10 min). Kernel route events (`ip -6 monitor route`) only mark the state dirty; it reconciles at most every `dns_interval` seconds (default 5) and dnsmasq re-reads the file on SIGHUP instead of being restarted.
* **Apply with rollback**: `join` and `apply` snapshot the configs they touch and restore them automatically unless `uglymesh confirm` runs within the timeout (default 120 s), like LuCI's apply/rollback. Most nodes are only reachable over the mesh, so a bad apply would otherwise mean a site visit.

---

## 2. Package Installation

`uglymesh` is packaged for OpenWrt as `uglymesh.apk` (or `uglymesh.ipk`).

### Building from Source
In your OpenWrt SDK or buildroot:

```bash
# Copy package source directory to package/uglymesh
cp -r uglymesh package/uglymesh

# Select package in menuconfig or build directly
make package/uglymesh/compile V=s
```

### Installation on Router
```bash
# Using OpenWrt package manager (apk / opkg)
apk add ./uglymesh.apk
# or on opkg-based releases:
opkg install ./uglymesh_0.1.0-1_all.ipk
```

All package dependencies (`babeld`, `kmod-batman-adv`, `batctl`, `wpad-mesh-mbedtls`, `ucode`, `jsonfilter`, `ip-full`, `dnsmasq`) will be installed automatically.

---

## 3. CLI Usage

### Command Syntax
```bash
uglymesh join --domain <base-domain> \
              --mesh-id <802.11s-network-name> \
              --mesh-key <key> \
              --2g-channel <channel> \
              --5g-channel <channel> \
              [--id <node-id>] \
              [--ipv4-lan <cidr> | --renumber] \
              [--country <CC>] [--2g-htmode <mode>] [--5g-htmode <mode>] \
              [--distance <metres>] \
              [--upstream-dns <ip>]... \
              [--timeout <seconds> | --no-rollback]

uglymesh apply [--timeout <seconds> | --no-rollback]
uglymesh confirm
uglymesh rollback
uglymesh leave
uglymesh status
uglymesh --help
```

| Command | What it does |
|---|---|
| `join` | Writes `/etc/config/uglymesh` from the options and applies it. Every option defaults to the value already configured, so re-running `uglymesh join` with no options re-applies the current config. |
| `apply` | Applies `/etc/config/uglymesh` after you edited it with `uci` (e.g. `upstream_dns`, `country`, `ipv4_lan`). |
| `confirm` | Keeps the configuration of the last `join`/`apply`. |
| `rollback` | Restores the configuration from before the last unconfirmed `join`/`apply` now. |
| `leave` | Disables the mesh radios; LAN identity is kept. |
| `status` | Node, radio, Babel, DNS and client status. |

### `join` options

| Option | Meaning |
|---|---|
| `--domain` | Base MANET domain, e.g. `manet`. |
| `--mesh-id`, `--mesh-key` | 802.11s mesh name and SAE key. |
| `--2g-channel`, `--5g-channel` | Mesh channels. |
| `--id <node-id>` | Node ID, also the hostname. Default: the configured `node_id`, else a hand-set hostname, else `maneta-<last 4 hex digits of the label MAC>` (the MAC on the sticker, from `/etc/board.json`; falls back to `br-lan`/`eth0`). Stock OpenWrt's hostname `OpenWrt` is never used, as it collides. |
| `--ipv4-lan <cidr>` | Use this IPv4 LAN instead of a derived one. Network form (`10.1.2.64/26`) puts the router on the first address; host form (`192.168.2.1/24`) gives the router address. Prefix length 8–30. |
| `--renumber` | Re-derive the `/26` from the ULA even though `ipv4_lan` is set. **Changes the LAN addresses.** |
| `--country <CC>` | Wi-Fi regulatory country for both radios. |
| `--2g-htmode`, `--5g-htmode` | Radio `htmode`, e.g. `HE20`, `HE40`, `HE80`. For range, use 20 MHz (`HE20`): each doubling of the width costs 3 dB. |
| `--distance <m>` | Longest expected link in metres, for both radios' ACK timing (OpenWrt `distance`), e.g. `6000` for 2–3 mile air links. |
| `--upstream-dns <ip>` | Upstream DNS server for public names, repeatable (`IP`, `IP#port` or `/domain/IP`). For nodes without a WAN; replaces the configured list. |
| `--timeout <s>` | Rollback timeout (default `rollback_timeout`, 120 s). |
| `--no-rollback` | Apply without the rollback safety net. |

### How the IPv4 LAN is chosen

`join` picks the first of:

1. `--ipv4-lan <cidr>`;
2. `uglymesh.main.ipv4_lan`, if already set (unless `--renumber`);
3. the current `network.lan` address, if it is not OpenWrt's default `192.168.1.1` (a hand-set LAN is kept, not renumbered);
4. a `/26` derived from the ULA (with a Babel collision check).

`network.lan.ipaddr` and the Babel redistribute filter use the prefix length of `ipv4_lan`, so a `/24` stays a `/24`.

### Apply and rollback

```text
root@maneta-cccd:~# uglymesh apply
Applied /etc/config/uglymesh.

Rollback armed: run 'uglymesh confirm' within 120s (e.g. from a new
SSH session, to prove the node is still reachable) or the previous
configuration is restored automatically.
```

* Before changing anything, `join`/`apply` copy `uglymesh`, `system`, `wireless`, `network`, `babeld`, `dhcp` and `firewall` from `/etc/config` to `/etc/uglymesh/rollback/`.
* The rollback timer runs as a procd instance of `/etc/init.d/uglymesh`, so it survives the SSH session dropping when the network restarts.
* On a terminal, `join`/`apply` ask you to type `yes` after the restart: if you can still type, the node is still reachable. Over a non-interactive SSH command, confirm from a second connection: `ssh node uglymesh confirm`.
* Without a confirmation the snapshot is restored and the node **rebooted**: nobody could confirm, so the node is presumably unreachable, and a reboot is the reset that reliably brings back the radios and batman-adv. If the node reboots for any other reason before confirming, `/etc/init.d/uglymesh` restores the snapshot at boot, before networking starts. `uglymesh rollback` (by hand) restores and restarts the services without a reboot.
* If reconciling fails part-way, the snapshot is restored immediately.
* While a join/apply is unconfirmed, `uglymesh status` shows `rollback: PENDING` and further `join`/`apply` are refused.
* `--timeout 0`, `--no-rollback` or `option rollback_timeout '0'` disable it.

### Infrastructure node example (GCS router)

A router whose LAN must stay as it is (here `192.168.2.0/24`, router `192.168.2.1`), forwarding public names to its own upstreams:

```bash
uglymesh join --id maneta-002 --ipv4-lan 192.168.2.1/24 \
    --domain manet --mesh-id uglymesh --mesh-key 'secretpassphrase' \
    --2g-channel 1 --5g-channel 165 --country US
# from a second SSH session within 120 s:
uglymesh confirm
```

A node without a WAN that resolves public names through the GCS router over the mesh:

```bash
uci add_list uglymesh.main.upstream_dns='192.168.2.1'
uci commit uglymesh
uglymesh apply        # then: uglymesh confirm
```

### Adopting a hand-configured router

A router set up by hand (e.g. a lab gateway with its own WAN) can be put under UglyMesh without renumbering it. Its existing mesh `wifi-iface`s, batman-adv and babeld sections are adopted, and its own firewall, NAT, babeld filters and dnsmasq entries stay:

```bash
uci set uglymesh.main.lan_ip6hint='none'     # keep its IPv6 LAN prefix
uci commit uglymesh
uglymesh join --id maneta-001 --ipv4-lan 192.168.1.1/24 \
    --domain manet --mesh-id uglymesh --mesh-key '...' \
    --2g-channel 1 --5g-channel 165 --country US --2g-htmode HE40 --5g-htmode HE20
```

### Upgrading a node that runs older UglyMesh scripts

Older versions always re-derived `ipv4_lan`, hardcoded `/26`, replaced `/etc/config/babeld` wholesale and deleted all dnsmasq `rebind_domain` entries. After copying in the new files:

1. Check `uci get uglymesh.main.ipv4_lan` against the LAN you want to keep. If it differs (a hand-set LAN), set it first: `uci set uglymesh.main.ipv4_lan='192.168.2.1/24'; uci commit uglymesh`.
2. Run `uglymesh apply` and confirm from a second session. It adopts the babeld sections the old version wrote (renamed to `uglymesh_*`, no duplicates), keeps other babeld sections and dnsmasq entries, removes the old `confdir`/`conf_file` pointing at `/tmp/uglymesh`, and switches dnsmasq to the servers-file.
3. Until then, the new `babeldns` keeps working with the old dnsmasq config (it writes `/tmp/uglymesh/babeldns.conf` and restarts dnsmasq on changes, as before) and logs a reminder to run `uglymesh apply`.


---

## 4. CLI Command Examples & Sample Output

### Example 1: `uglymesh join`

```bash
root@maneta-002:~# uglymesh join \
    --domain manet \
    --mesh-id uglymesh \
    --mesh-key 'secretpassphrase' \
    --2g-channel 6 \
    --5g-channel 149
```

**Output:**
```text
Successfully joined UglyMesh MANET.
  Node ID:     maneta-002
  Domain:      maneta-002.manet
  IPv6 ULA:    fdd1:e616:cb3a::/48
  IPv4 LAN:    10.137.42.64/26 (Router: 10.137.42.65)

Still connected? Type 'yes' within 120s to keep this configuration
(anything else rolls back now): yes
Configuration confirmed; rollback cancelled.
```

---

### Example 2: `uglymesh status`

```bash
root@maneta-002:~# uglymesh status
```

**Output:**
```text
UglyMesh
  joined:                yes (configured successfully)
  node ID:               maneta-002
  domain / auth zone:    maneta-002.manet
  ULA /48:               fdd1:e616:cb3a::/48
  IPv6 LAN prefix:       fdd1:e616:cb3a:60::/64
  IPv4 LAN /26:          10.137.42.64/26 (router 10.137.42.65)

Radios
  5 GHz interface (radio1, phy1-mesh0):
    channel:             149
    htmode / country:    HE80 / US
    distance:            6000
    mesh status:         joined
    peer count:          2
    batman neighbors:
      - 96:83:c4:89:d8:66 (speed: 250.6 Mbit/s, last seen: 0.280s)
      - 96:83:c4:6d:14:56 (speed: 250.6 Mbit/s, last seen: 0.020s)
  2.4 GHz interface (radio0, phy0-mesh0):
    channel:             6
    htmode / country:    HE20 / US
    distance:            6000
    mesh status:         joined
    peer count:          1
    batman neighbors:
      - 94:83:c4:6d:14:58 (speed: 30.0 Mbit/s, last seen: 0.110s)

Babel
  daemon running:        yes
  router ID:             02:e0:4c:68:1e:56
  neighbours count:      2
  local / advertised:    2 routes
  received routes:       3 routes
  selected / installed:  5 routes
  mesh routers:
    - drone003.manet: 10.212.9.129 (LAN 10.212.9.128/26), metric 256
    - rover004.manet: 10.77.3.1 (LAN 10.77.3.0/26), metric 640

DNS
  local DNS authority:   fdd1:e616:cb3a:60::1
  babeldns running:      yes
  discovered remote zones:
    - zone: drone003.manet -> DNS: fd91:8274:aa31:60::1
    - zone: rover004.manet -> DNS: fda7:2391:100c:60::1

LAN clients
  IPv4 DHCP leases:
    - 10.137.42.100 (00:e0:4c:68:1e:56, fleet-laptop)
  IPv6 DHCPv6 leases:
    - (none)
  observed IPv6 NDP neighbours:
    - fdd1:e616:cb3a:60:2e0:4cff:fe68:1e56 (00:e0:4c:68:1e:56)
```

`mesh routers` lists every other router whose routes this node installed, one per Babel router ID: the IPv4 address an operator can reach it at (the first address of its LAN, where UglyMesh puts the router), its LAN, `default gateway` when this node's default route goes through it, and the best metric. Its name is the zone babeldns found for its ULA prefix; until babeldns finds one, the router shows by its router ID (e.g. a router with nothing plugged into its LAN: its LAN addresses stay tentative, so it cannot answer the PTR probe). `local DNS authority` is `<LAN prefix>::1`, from the ULA prefix assigned out of this node's own /48, not one delegated over a WAN.

---

### Example 3: `uglymesh leave`

```bash
root@maneta-002:~# uglymesh leave
```

**Output:**
```text
Successfully left UglyMesh radio MANET.
```

*(Note: ULA `/48`, derived IPv4 LAN `/26`, local DNS zone, and LAN configuration are preserved for seamless future rejoin.)*

---

## 5. Persistent Configuration (`/etc/config/uglymesh`)

```uci
config core 'main'
	option joined '1'
	option base_domain 'manet'
	option node_id 'maneta-002'
	option mesh_id 'uglymesh'
	option mesh_key 'secretpassphrase'
	option ula_prefix 'fdd1:e616:cb3a::/48'
	option ipv4_lan '10.137.42.64/26'
	option country 'US'
	option distance '6000'
	list upstream_dns '192.168.2.1'
	option rollback_timeout '120'

config radio 'radio24'
	option band '2g'
	option mesh_id 'uglymesh'
	option channel '6'
	option htmode 'HE20'

config radio 'radio5'
	option band '5g'
	option mesh_id 'uglymesh'
	option channel '149'
	option htmode 'HE80'

config owned 'owned'
	option lan_ipaddr '10.137.42.65/26'
	list rebind_domain 'manet'
	list rebind_domain '/manet/'
	list rebind_domain 'maneta-002.manet'
	list rebind_domain '/maneta-002.manet/'
	list dns_server '192.168.2.1'
```

| Option | Section | Meaning |
|---|---|---|
| `ipv4_lan` | `main` | LAN in CIDR form; network form (router = first address) or host form (router address as given). |
| `country` | `main` | Wi-Fi country for both radios; unset = leave `wireless` as is. |
| `distance` | `main` | Longest expected link in metres, set as `distance` (ACK timeout and slot time) on both radios; unset = leave as is. The default timing assumes short links and fails beyond a few km; e.g. `6000` for 2–3 mile air links. Larger values cost some throughput on short links. |
| `upstream_dns` | `main` | List; each becomes a dnsmasq `server=` (IP, `IP#port` or `/domain/IP`). |
| `rollback_timeout` | `main` | Seconds to confirm a join/apply (default 120, `0` = no rollback). |
| `lan_ip6hint` | `main` | `network.lan.ip6hint` (default `64`, giving `<ula>:60::/64`); `none` leaves the LAN without a hint, to keep an adopted router's IPv6 LAN prefix. |
| `dns_interval` | `main` | BabelDNS: minimum seconds between reconciles (default 5). |
| `dns_refresh` | `main` | BabelDNS: seconds before a known zone is re-checked (default 600). |
| `channel`, `htmode` | `radio24`, `radio5` | Per-band channel and `htmode`; unset `htmode` = leave as is. |
| `babel_rxcost` | `radio24`, `radio5` | Babel cost of a loss-free link on the band (default 384 for 2.4 GHz, 256 for 5 GHz). Both bands are Babel `wireless` interfaces, so packet loss raises the cost: 5 GHz is used while it is clean and traffic moves to 2.4 GHz as it degrades at range. |
| `owned` | `owned` | Written by UglyMesh: what it added to other configs, so it can remove exactly that later. Don't edit. |

*Note: Sensitive values such as `mesh_key` are stored securely in `/etc/config/uglymesh` and sanitized automatically from all status commands and system logs.*

### Owned entries

UglyMesh only manages these entries in the other configs; everything else is left alone:

* `network`: `lan` proto/`ip6assign`/`ip6hint`, the LAN router address (other addresses in `lan.ipaddr` are kept), and the `mesh`, `mesh2`, `batmesh`, `batmesh2`, `meshif`, `meshif2` interfaces. The `proto` of `mesh`/`mesh2` and batman-adv `gw_mode` are only set when missing.
* `wireless`: the first mesh-mode `wifi-iface` per radio (adopted whatever its name, else `uglymesh_2g`/`uglymesh_5g` are created), and `channel`, `htmode`, `country`, `distance`, `disabled` on the two radios.
* `babeld`: sections named `uglymesh_*` (two interfaces and four redistribute filters) plus `ubus_bindings` (and `local_port`, if missing) on the first `general` section. Other sections are kept and ordered before UglyMesh's final "deny other local routes" filter, so a local `redistribute` filter (e.g. for a hand-set LAN or a WAN default route) takes effect.
* `dhcp`: the dnsmasq `local`, `domain`, `expandhosts`, `localservice`, `rebind_protection`, `serversfile` options, the mesh `rebind_domain` entries and the `upstream_dns` `server` entries (others, like a hand-set `/gcs.uglydrone.com/` rebind exception, are kept); `lan` RA/DHCP modes.
* `firewall`: the `mesh` zone (its members are added, not replaced; `masq` is only set when the zone is created), the lan↔mesh and mesh→wan forwardings, and the `Allow-Mesh-All` rule.
* `system`: the hostname.

## 6. Tests

The scripts are tested in an OpenWrt 25.12 rootfs container with the real `uci`, `ucode` and busybox; service restarts are stubbed:

```bash
tests/run-in-docker.sh
```

`tests/run.sh` covers IPv4 parsing, node IDs, join/apply/renumber, owned entries and legacy migration, upstream DNS, radios, rollback (confirm, timeout, explicit, failed reconcile, reboot) and a BabelDNS daemon smoke test; `tests/babeldns_test.uc` covers the BabelDNS cache, probing and servers-file logic.
