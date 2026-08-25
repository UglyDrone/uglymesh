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
IPv4 LAN /26 + IPv6 ULA /64 routed prefixes
       ↓
BabelDNS Service & local dnsmasq
       ↓
Ordinary IP Applications
```

### Core Architectural Principles
* **UCI as Single Source of Truth**: All persistent configuration resides in `/etc/config/uglymesh`. Native OpenWrt packages (`/etc/config/network`, `/etc/config/wireless`, `/etc/config/babeld`, `/etc/config/dhcp`, `/etc/config/firewall`, `/etc/config/system`) are reconciled cleanly.
* **IPv6 Transit**: MANET transit uses standard IPv6 link-local addresses (`fe80::...`). No IPv4 transit addresses (such as `10.10.10.0/24`) are assigned to transit interfaces.
* **Deterministic IPv4 Derivation**: A unique IPv4 `/26` subnet is deterministically derived from the node's OpenWrt ULA `/48` using a SHA-256 hash modulo 262,144 (providing 262,144 possible subnets in `10.0.0.0/8`).
* **BabelDNS Federation**: Procd-managed service (`babeldns`) monitors kernel IPv6 route updates (`ip -6 monitor route`), queries Babeld for active remote IPv6 LAN `/64` prefixes, performs reverse DNS (PTR probe) against remote DNS servers (`prefix::1`), validates the zone, and dynamically updates dnsmasq (`/tmp/uglymesh/babeldns.conf`).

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
              [--id <node-id>]

uglymesh leave
uglymesh status
uglymesh --help
```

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
  IPv4 LAN /26:          10.137.42.64/26

Radios
  5 GHz interface (radio1, phy1-mesh0):
    channel:             149
    mesh status:         joined
    peer count:          2
    batman neighbors:
      - 96:83:c4:89:d8:66 (speed: 250.6 Mbit/s, last seen: 0.280s)
      - 96:83:c4:6d:14:56 (speed: 250.6 Mbit/s, last seen: 0.020s)
  2.4 GHz interface (radio0, phy0-mesh0):
    channel:             6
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

config radio 'radio24'
	option band '2g'
	option mesh_id 'uglymesh'
	option channel '6'

config radio 'radio5'
	option band '5g'
	option mesh_id 'uglymesh'
	option channel '149'
```

*Note: Sensitive values such as `mesh_key` are stored securely in `/etc/config/uglymesh` and sanitized automatically from all status commands and system logs.*
