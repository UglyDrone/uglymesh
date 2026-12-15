#!/bin/sh
# UglyMesh tests. Runs INSIDE a throwaway OpenWrt rootfs container (see
# run-in-docker.sh): installs files/ into /, stubs service restarts, and
# drives the real CLI against fixture configs with the real uci.

SRC="${SRC:-/src}"
FIX="$SRC/tests/fixtures"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -n "$2" ] && echo "$2" | sed 's/^/         /'; }
eq()   { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got:      '$2'
expected: '$3'"; fi; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "'$3' not in:
$2" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1" "'$3' unexpectedly in:
$2" ;; *) ok "$1" ;; esac; }
check() { local d="$1"; shift; if "$@" >/tmp/check.out 2>&1; then ok "$d"; else bad "$d" "$(cat /tmp/check.out)"; fi; }
checknot() { local d="$1"; shift; if "$@" >/tmp/check.out 2>&1; then bad "$d" "$(cat /tmp/check.out)"; else ok "$d"; fi; }
section() { echo ""; echo "== $1"; }

# --- install -----------------------------------------------------------------
cp -a "$SRC/files/." /
chmod +x /usr/sbin/uglymesh /usr/libexec/uglymesh/*.sh /usr/libexec/uglymesh/*.uc /etc/init.d/uglymesh /etc/init.d/babeldns
for s in network dnsmasq babeld firewall babeldns; do
    rm -f /etc/init.d/$s
    printf '#!/bin/sh\necho "%s $*" >> /tmp/services.log\n' "$s" > /etc/init.d/$s
    chmod +x /etc/init.d/$s
done
# rm first: these may be symlinks to busybox
rm -f /sbin/wifi /usr/bin/logger /sbin/reboot
printf '#!/bin/sh\necho "reboot $*" >> /tmp/services.log\n' > /sbin/reboot
chmod +x /sbin/reboot
printf '#!/bin/sh\necho "wifi $*" >> /tmp/services.log\n' > /sbin/wifi
printf '#!/bin/sh\necho "logger $*" >> /tmp/logger.log\n' > /usr/bin/logger
chmod +x /sbin/wifi /usr/bin/logger
cp /etc/config/dhcp /tmp/dhcp.orig
cp /etc/config/firewall /tmp/firewall.orig

export UGLYMESH_BOARD_JSON=/tmp/board.json
export UGLYMESH_SYSFS_NET=/tmp/sysfs

reset() {
    rm -rf /tmp/.uci /etc/uglymesh /tmp/uglymesh /tmp/services.log /tmp/sysfs /tmp/board.json
    cp "$FIX/network" "$FIX/wireless" "$FIX/system" /etc/config/
    cp /tmp/dhcp.orig /etc/config/dhcp
    cp /tmp/firewall.orig /etc/config/firewall
    cp "$SRC/files/etc/config/uglymesh" /etc/config/uglymesh
    rm -f /etc/config/babeld
    cp "$FIX/board.json" /tmp/board.json
}

JOIN="--domain manet --mesh-id uglymesh --mesh-key s3cret --2g-channel 1 --5g-channel 165"
g() { uci -q get "$1"; }
configs_md5() { for c in uglymesh system wireless network babeld dhcp firewall; do md5sum /etc/config/$c 2>/dev/null || echo "absent $c"; done; }
babeld_order() { uci -X show babeld | sed -n "s/^babeld\.\([^.=]*\)=.*/\1/p" | tr '\n' ' '; }

. /usr/libexec/uglymesh/common.sh

# --- helpers ---------------------------------------------------------------------
section "ipv4_parse_cidr"
eq "network form /26"  "$(ipv4_parse_cidr 10.199.16.192/26)" "10.199.16.192/26 10.199.16.193 26"
eq "host form /24"     "$(ipv4_parse_cidr 192.168.2.1/24)"   "192.168.2.0/24 192.168.2.1 24"
eq "network form /24"  "$(ipv4_parse_cidr 192.168.2.0/24)"   "192.168.2.0/24 192.168.2.1 24"
eq "host form /20"     "$(ipv4_parse_cidr 10.1.20.7/20)"     "10.1.16.0/20 10.1.20.7 20"
checknot "rejects broadcast address" ipv4_parse_cidr 192.168.2.255/24
checknot "rejects missing prefix"    ipv4_parse_cidr 192.168.2.1
checknot "rejects /31"               ipv4_parse_cidr 10.0.0.0/31
checknot "rejects bad octet"         ipv4_parse_cidr 10.0.300.1/24
checknot "rejects leading zero"      ipv4_parse_cidr 10.0.01.1/24

section "node ID"
reset
eq "label MAC from board.json" "$(default_node_id)" "maneta-cccd"
rm -f /tmp/board.json; mkdir -p /tmp/sysfs/br-lan; echo "94:83:c4:64:cc:ce" > /tmp/sysfs/br-lan/address
eq "br-lan MAC fallback" "$(default_node_id)" "maneta-ccce"
rm -rf /tmp/sysfs
has "ULA fallback without any MAC" "$(default_node_id)" "maneta-"
cp "$FIX/board.json" /tmp/board.json
eq "hostname OpenWrt -> MAC based" "$(resolve_node_id)" "maneta-cccd"
uci set system.@system[0].hostname=gcs-router; uci commit system
eq "hand-set hostname kept" "$(resolve_node_id)" "gcs-router"
uci set uglymesh.main.node_id=maneta-002; uci commit uglymesh
eq "configured node_id wins" "$(resolve_node_id)" "maneta-002"

section "ip4_derive.uc"
OUT=$(/usr/libexec/uglymesh/ip4_derive.uc fdc6:4151:d792::/48 2>&1)
eq "derives a /26 deterministically" "$(echo "$OUT" | cut -d' ' -f1)" "$(/usr/libexec/uglymesh/ip4_derive.uc fdc6:4151:d792::/48 | cut -d' ' -f1)"
has "derived value is a /26" "$OUT" "/26"

# --- join --------------------------------------------------------------------------
section "fresh join (stock OpenWrt LAN) derives a /26"
reset
OUT=$(uglymesh join $JOIN --no-rollback </dev/null 2>&1)
has "join succeeded" "$OUT" "Successfully joined"
DERIVED=$(/usr/libexec/uglymesh/ip4_derive.uc fdc6:4151:d792::/48 | cut -d' ' -f1)
eq "ipv4_lan derived" "$(g uglymesh.main.ipv4_lan)" "$DERIVED"
eq "node_id from label MAC" "$(g uglymesh.main.node_id)" "maneta-cccd"
eq "hostname" "$(g system.@system[0].hostname)" "maneta-cccd"
INFO=$(ipv4_parse_cidr "$DERIVED")
eq "lan ipaddr = router/26" "$(g network.lan.ipaddr)" "$(echo "$INFO" | cut -d' ' -f2)/26"
eq "netmask removed" "$(g network.lan.netmask)" ""
eq "babeld lan4 filter" "$(g babeld.uglymesh_lan4.ip)" "$DERIVED"
eq "babeld 5 GHz: wireless, cost from loss" "$(g babeld.uglymesh_batmesh.type) $(g babeld.uglymesh_batmesh.rxcost)" "wireless 256"
eq "babeld 2.4 GHz: wireless, higher base cost" "$(g babeld.uglymesh_batmesh2.type) $(g babeld.uglymesh_batmesh2.rxcost)" "wireless 384"
eq "no distance unless configured" "$(g wireless.radio0.distance)$(g wireless.radio1.distance)" ""
eq "babeld order" "$(babeld_order)" "uglymesh_general uglymesh_batmesh uglymesh_batmesh2 uglymesh_ula64 uglymesh_lan4 uglymesh_default4 uglymesh_deny_local "
eq "servers-file configured" "$(g dhcp.@dnsmasq[0].serversfile)" "/tmp/uglymesh/babeldns.servers"
check "servers-file created" test -f /tmp/uglymesh/babeldns.servers
eq "rebind domains" "$(g dhcp.@dnsmasq[0].rebind_domain)" "manet /manet/ maneta-cccd.manet /maneta-cccd.manet/"
eq "5 GHz radio joins batman via meshif" "$(g wireless.uglymesh_5g.network)" "meshif"
eq "2.4 GHz radio joins batman via meshif2 (not br-lan)" "$(g wireless.uglymesh_2g.network)" "meshif2"
eq "2.4 GHz mesh mtu" "$(g wireless.uglymesh_2g.mtu)" "1532"
eq "meshif names no device" "$(g network.meshif.device)" ""
eq "meshif2 names no device" "$(g network.meshif2.device)" ""
eq "mesh interface proto" "$(g network.mesh.proto)" "none"
eq "batman gw_mode default" "$(g network.batmesh.gw_mode)" "off"
eq "ip6hint default" "$(g network.lan.ip6hint)" "64"
eq "mesh zone masq on a new zone" "$(uci -q get firewall.$(uci show firewall | sed -n "s/^firewall\.\([^.]*\)\.name='mesh'$/\1/p").masq)" "1"
eq "no rollback left behind with --no-rollback" "$(ls /etc/uglymesh 2>/dev/null)" ""
has "services restarted" "$(cat /tmp/services.log)" "dnsmasq restart"

section "re-join keeps the LAN and is idempotent"
BEFORE=$(configs_md5)
OUT=$(uglymesh join --no-rollback </dev/null 2>&1)
has "join with all values from config" "$OUT" "Successfully joined"
eq "ipv4_lan unchanged" "$(g uglymesh.main.ipv4_lan)" "$DERIVED"
eq "configs byte-identical after second join" "$(configs_md5)" "$BEFORE"
uglymesh apply --no-rollback </dev/null >/dev/null 2>&1
eq "configs byte-identical after apply" "$(configs_md5)" "$BEFORE"

section "a hand-set ipv4_lan survives join; --renumber re-derives"
uci set uglymesh.main.ipv4_lan=10.50.0.0/24; uci commit uglymesh
uglymesh join --no-rollback </dev/null >/dev/null 2>&1
eq "ipv4_lan kept" "$(g uglymesh.main.ipv4_lan)" "10.50.0.0/24"
eq "lan ipaddr follows ipv4_lan" "$(g network.lan.ipaddr)" "10.50.0.1/24"
OUT=$(uglymesh join --renumber --no-rollback </dev/null 2>&1)
eq "--renumber derives again" "$(g uglymesh.main.ipv4_lan)" "$DERIVED"
eq "old LAN address replaced" "$(g network.lan.ipaddr)" "$(echo "$INFO" | cut -d' ' -f2)/26"
checknot "--renumber with --ipv4-lan rejected" uglymesh join --renumber --ipv4-lan 10.0.0.0/24 --no-rollback

section "GCS router: --ipv4-lan 192.168.2.1/24"
reset
uglymesh join $JOIN --id maneta-002 --ipv4-lan 192.168.2.1/24 --no-rollback </dev/null >/dev/null 2>&1
eq "ipv4_lan stored" "$(g uglymesh.main.ipv4_lan)" "192.168.2.1/24"
eq "lan ipaddr /24, not /26" "$(g network.lan.ipaddr)" "192.168.2.1/24"
eq "babeld redistributes the /24" "$(g babeld.uglymesh_lan4.ip)" "192.168.2.0/24"
STATUS=$(uglymesh status 2>/dev/null)
has "status shows real prefix" "$STATUS" "IPv4 LAN /24:          192.168.2.0/24 (router 192.168.2.1)"
hasnt "status has no hardcoded /26 label" "$STATUS" "IPv4 LAN /26"
AUTH_LINE=$(echo "$STATUS" | grep "local DNS authority:")
check "DNS authority is an address, not a prefix (was \"…/601\" for a /60)" sh -c "echo \"$AUTH_LINE\" | grep -qE '::1\$'"
checknot "invalid --ipv4-lan rejected" uglymesh join --ipv4-lan 192.168.2.0/33 --no-rollback

section "hand-set LAN without ipv4_lan is adopted, not renumbered"
reset
uci set network.lan.ipaddr=192.168.2.1; uci commit network
OUT=$(uglymesh join $JOIN --no-rollback </dev/null 2>&1)
has "tells the user" "$OUT" "Keeping the hand-set LAN 192.168.2.1/24"
eq "ipv4_lan adopted" "$(g uglymesh.main.ipv4_lan)" "192.168.2.1/24"
eq "lan ipaddr unchanged in effect" "$(g network.lan.ipaddr)" "192.168.2.1/24"

section "local additions survive reconcile"
reset
uci add_list dhcp.@dnsmasq[0].server=192.168.2.1
uci add_list dhcp.@dnsmasq[0].rebind_domain=/gcs.uglydrone.com/
uci commit dhcp
cp "$FIX/babeld.legacy" /etc/config/babeld
uci set babeld.local_lan=filter
uci set babeld.local_lan.type=redistribute
uci set babeld.local_lan.ip=192.168.1.0/24
uci set babeld.local_lan.action=allow
uci commit babeld
uci set uglymesh.main.ipv4_lan=10.199.16.192/26; uci commit uglymesh
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
has "hand-set dnsmasq server kept" "$(g dhcp.@dnsmasq[0].server)" "192.168.2.1"
has "hand-set rebind_domain kept" "$(g dhcp.@dnsmasq[0].rebind_domain)" "/gcs.uglydrone.com/"
has "mesh rebind_domain added" "$(g dhcp.@dnsmasq[0].rebind_domain)" "/maneta-cccd.manet/"
eq "legacy general first" "$(uci -X show babeld.$(babeld_order | cut -d' ' -f1) | head -1)" "babeld.$(babeld_order | cut -d' ' -f1)=general"
eq "legacy babeld adopted, local filter before deny" "$(babeld_order | cut -d' ' -f2-)" "uglymesh_batmesh uglymesh_batmesh2 local_lan uglymesh_ula64 uglymesh_lan4 uglymesh_default4 uglymesh_deny_local "
eq "firewall forwardings not duplicated" "$(uci show firewall | grep -c '=forwarding')" "4"
eq "no duplicate filters" "$(uci show babeld | grep -c '=filter')" "5"
eq "no duplicate interfaces" "$(uci show babeld | grep -c '=interface')" "2"
eq "legacy wired 5 GHz becomes wireless" "$(g babeld.uglymesh_batmesh.type)" "wireless"
eq "one general section" "$(uci show babeld | grep -c '=general')" "1"
# Rename the node: old owned rebind entries go, local ones stay
uglymesh join --id maneta-cc --no-rollback </dev/null >/dev/null 2>&1
RB=$(g dhcp.@dnsmasq[0].rebind_domain)
hasnt "old node rebind removed" "$RB" "maneta-cccd.manet"
has "new node rebind added" "$RB" "/maneta-cc.manet/"
has "local rebind still kept" "$RB" "/gcs.uglydrone.com/"
eq "rebind entries not duplicated" "$(echo $RB | tr ' ' '\n' | grep -c '^manet$')" "1"
# Extra LAN address kept on renumber
uci add_list network.lan.ipaddr=172.16.0.1/24; uci commit network
uglymesh join --ipv4-lan 10.9.9.0/26 --no-rollback </dev/null >/dev/null 2>&1
eq "extra LAN address kept" "$(g network.lan.ipaddr)" "10.9.9.1/26 172.16.0.1/24"
eq "babeld lan4 follows" "$(g babeld.uglymesh_lan4.ip)" "10.9.9.0/26"

section "adopting a hand-configured gateway (like maneta-001)"
reset
uci set network.lan.ipaddr=192.168.1.1; uci commit network
uci set network.mesh=interface; uci set network.mesh.proto=static; uci set network.mesh.device=batmesh
uci set network.batmesh=interface; uci set network.batmesh.proto=batadv; uci set network.batmesh.gw_mode=server
uci set network.meshif=interface; uci set network.meshif.proto=batadv_hardif; uci set network.meshif.master=batmesh; uci set network.meshif.device=phy1-mesh0
uci set network.meshif2=interface; uci set network.meshif2.proto=batadv_hardif; uci set network.meshif2.master=batmesh2; uci set network.meshif2.device=phy0-mesh0
uci commit network
uci set wireless.default_radio0.mode=mesh; uci set wireless.default_radio0.network=lan; uci set wireless.default_radio0.mesh_id=uglymesh
uci set wireless.wifinet1=wifi-iface; uci set wireless.wifinet1.device=radio1; uci set wireless.wifinet1.mode=mesh; uci set wireless.wifinet1.network=meshif
uci commit wireless
printf "config general\n\toption local_port '33129'\n\toption 'ubus_bindings' 'true'\n" > /etc/config/babeld
Z=$(uci add firewall zone); uci set firewall.$Z.name=mesh; uci set firewall.$Z.masq=0; uci add_list firewall.$Z.network=mesh; uci commit firewall
uci set uglymesh.main.lan_ip6hint=none; uci commit uglymesh
OUT=$(uglymesh join $JOIN --id maneta-001 --ipv4-lan 192.168.1.1/24 --no-rollback </dev/null 2>&1)
has "join succeeded" "$OUT" "Successfully joined"
eq "LAN kept" "$(g network.lan.ipaddr)" "192.168.1.1/24"
eq "2.4 GHz mesh moved out of br-lan to meshif2" "$(g wireless.default_radio0.network)" "meshif2"
eq "existing 5 GHz mesh iface reused" "$(g wireless.wifinet1.network)" "meshif"
eq "no extra mesh wifi-ifaces" "$(uci show wireless | grep -c "mode='mesh'")" "2"
eq "devices dropped from the hardifs" "$(g network.meshif.device)$(g network.meshif2.device)" ""
eq "gw_mode server kept" "$(g network.batmesh.gw_mode)" "server"
eq "mesh proto static kept" "$(g network.mesh.proto)" "static"
eq "babeld local_port kept" "$(g babeld.@general[0].local_port)" "33129"
eq "mesh zone masq 0 kept" "$(g firewall.$Z.masq)" "0"
eq "no ip6hint with lan_ip6hint none" "$(g network.lan.ip6hint)" ""
eq "hostname" "$(g system.@system[0].hostname)" "maneta-001"

section "duplicate mesh wifi-ifaces from older versions (like Tilardis)"
reset
for r in 0 1; do uci set wireless.default_radio$r.mode=mesh; uci set wireless.default_radio$r.network=lan; done
uci set wireless.uglymesh_2g=wifi-iface; uci set wireless.uglymesh_2g.device=radio0; uci set wireless.uglymesh_2g.mode=mesh; uci set wireless.uglymesh_2g.network='lan mesh'
uci set wireless.uglymesh_5g=wifi-iface; uci set wireless.uglymesh_5g.device=radio1; uci set wireless.uglymesh_5g.mode=mesh; uci set wireless.uglymesh_5g.network=mesh
uci commit wireless
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
eq "uglymesh_2g kept and rewired" "$(g wireless.uglymesh_2g.network) $(g wireless.uglymesh_2g.disabled)" "meshif2 0"
eq "uglymesh_5g kept and rewired" "$(g wireless.uglymesh_5g.network) $(g wireless.uglymesh_5g.disabled)" "meshif 0"
eq "duplicates disabled" "$(g wireless.default_radio0.disabled) $(g wireless.default_radio1.disabled)" "1 1"
eq "one enabled mesh iface per radio" "$(for x in $(uci show wireless | sed -n "s/^wireless\.\([^.]*\)\.mode='mesh'$/\1/p"); do [ "$(g wireless.$x.disabled)" = 1 ] || echo $x; done | wc -l)" "2"

section "legacy dnsmasq confdir/conf_file removed"
reset
uci set dhcp.@dnsmasq[0].confdir=/tmp/uglymesh
uci set dhcp.@dnsmasq[0].conf_file=/tmp/uglymesh/babeldns.conf
uci commit dhcp
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
eq "confdir removed" "$(g dhcp.@dnsmasq[0].confdir)" ""
eq "conf_file removed" "$(g dhcp.@dnsmasq[0].conf_file)" ""

section "upstream_dns"
reset
uci add_list dhcp.@dnsmasq[0].server=/lan.example/10.0.0.53; uci commit dhcp
uglymesh join $JOIN --upstream-dns 192.168.2.1 --upstream-dns 1.1.1.1 --no-rollback </dev/null >/dev/null 2>&1
eq "upstream_dns stored" "$(g uglymesh.main.upstream_dns)" "192.168.2.1 1.1.1.1"
eq "dnsmasq servers" "$(g dhcp.@dnsmasq[0].server)" "/lan.example/10.0.0.53 192.168.2.1 1.1.1.1"
uci del_list uglymesh.main.upstream_dns=1.1.1.1; uci commit uglymesh
uglymesh apply --no-rollback </dev/null >/dev/null 2>&1
eq "removed upstream goes, local stays" "$(g dhcp.@dnsmasq[0].server)" "/lan.example/10.0.0.53 192.168.2.1"
uci set uglymesh.main.upstream_dns='not-an-ip'; uci commit uglymesh
checknot "invalid upstream_dns rejected" uglymesh apply --no-rollback

section "radio country and htmode"
reset
uglymesh join $JOIN --country US --2g-htmode HE40 --5g-htmode HE20 --no-rollback </dev/null >/dev/null 2>&1
eq "radio0 country" "$(g wireless.radio0.country)" "US"
eq "radio1 country" "$(g wireless.radio1.country)" "US"
eq "radio0 htmode" "$(g wireless.radio0.htmode)" "HE40"
eq "radio1 htmode" "$(g wireless.radio1.htmode)" "HE20"
eq "radio1 channel" "$(g wireless.radio1.channel)" "165"
eq "2.4 GHz mesh: no 802.11s forwarding" "$(g wireless.uglymesh_2g.mesh_fwding)" "0"
eq "5 GHz mesh: no 802.11s forwarding" "$(g wireless.uglymesh_5g.mesh_fwding)" "0"
checknot "bad htmode rejected" uglymesh join --5g-htmode HE33 --no-rollback
checknot "bad country rejected" uglymesh join --country usa --no-rollback

section "link distance and Babel costs"
reset
uglymesh join $JOIN --distance 6000 --no-rollback </dev/null >/dev/null 2>&1
eq "distance stored" "$(g uglymesh.main.distance)" "6000"
eq "distance on both radios" "$(g wireless.radio0.distance) $(g wireless.radio1.distance)" "6000 6000"
uglymesh join --no-rollback </dev/null >/dev/null 2>&1
eq "re-join keeps distance" "$(g wireless.radio1.distance)" "6000"
checknot "bad distance rejected" uglymesh join --distance 6km --no-rollback
checknot "zero distance rejected" uglymesh join --distance 0 --no-rollback
eq "rejected join changed nothing" "$(g uglymesh.main.distance)" "6000"
uci set uglymesh.radio24.babel_rxcost=300; uci set uglymesh.radio5.babel_rxcost=200; uci commit uglymesh
uglymesh apply --no-rollback </dev/null >/dev/null 2>&1
eq "custom Babel costs" "$(g babeld.uglymesh_batmesh.rxcost) $(g babeld.uglymesh_batmesh2.rxcost)" "200 300"
uci set uglymesh.radio5.babel_rxcost=cheap; uci commit uglymesh
checknot "bad babel_rxcost rejected" uglymesh apply --no-rollback
eq "rejected apply changed nothing" "$(g babeld.uglymesh_batmesh.rxcost)" "200"

# --- rollback ----------------------------------------------------------------------
section "apply with rollback: confirm"
reset
OUT=$(uglymesh join $JOIN --timeout 30 </dev/null 2>&1)
has "explains how to confirm" "$OUT" "uglymesh confirm"
check "pending marker" test -f /etc/uglymesh/rollback/pending
has "status shows pending" "$(uglymesh status 2>/dev/null)" "rollback:              PENDING"
checknot "second apply refused while pending" uglymesh apply --no-rollback
check "confirm" uglymesh confirm
checknot "nothing pending after confirm" test -e /etc/uglymesh/rollback
eq "joined config kept" "$(g uglymesh.main.joined)" "1"
checknot "confirm again fails" uglymesh confirm
sleep 1
pgrep -f "uglymesh rollback --wait" >/dev/null && sleep 2
checknot "timer exited after confirm" pgrep -f "uglymesh rollback --wait"

section "apply with rollback: timeout restores the previous configs"
SNAP=$(configs_md5)
uci set uglymesh.main.ipv4_lan=10.77.0.0/24; uci commit uglymesh
SNAP_UGLY=$(md5sum /etc/config/uglymesh)
uglymesh apply --timeout 2 </dev/null >/dev/null 2>&1
eq "applied" "$(g network.lan.ipaddr)" "10.77.0.1/24"
rm -f /tmp/services.log
i=0; while [ -f /etc/uglymesh/rollback/pending ] && [ $i -lt 15 ]; do sleep 1; i=$((i + 1)); done
sleep 1
eq "timer rollback reboots instead of reloading services" "$(cat /tmp/services.log 2>/dev/null)" "reboot "
checknot "pending cleared by timer" test -e /etc/uglymesh/rollback/pending
eq "network restored" "$(md5sum /etc/config/network)" "$(echo "$SNAP" | grep /network)"
eq "babeld restored" "$(md5sum /etc/config/babeld)" "$(echo "$SNAP" | grep /babeld)"
eq "uglymesh restored to pre-apply state" "$(md5sum /etc/config/uglymesh)" "$SNAP_UGLY"

section "apply with rollback: explicit rollback, also of a first join"
reset
BEFORE=$(configs_md5)
uglymesh join $JOIN --timeout 60 </dev/null >/dev/null 2>&1
check "rollback now" uglymesh rollback
eq "all configs back as before join (babeld removed again)" "$(configs_md5 2>/dev/null)" "$BEFORE"
checknot "no babeld config" test -f /etc/config/babeld
checknot "rollback again fails" uglymesh rollback

section "failed reconcile restores immediately"
reset
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
uci set uglymesh.main.ipv4_lan=bogus; uci commit uglymesh
BEFORE=$(configs_md5)
checknot "apply fails" uglymesh apply --timeout 30
eq "configs restored" "$(configs_md5)" "$BEFORE"
checknot "nothing pending" test -e /etc/uglymesh/rollback/pending

section "reboot with an unconfirmed apply"
reset
BEFORE=$(configs_md5)
uglymesh join $JOIN --timeout 600 </dev/null >/dev/null 2>&1
kill $(pgrep -f "uglymesh rollback --wait") 2>/dev/null
rm -rf /tmp/uglymesh
mkdir -p /var/lock
/bin/sh /etc/rc.common /etc/init.d/uglymesh boot
eq "boot restored configs" "$(configs_md5 2>/dev/null)" "$BEFORE"
checknot "pending cleared" test -e /etc/uglymesh/rollback
check "boot creates servers-file" test -f /tmp/uglymesh/babeldns.servers

section "leave"
reset
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
uglymesh leave </dev/null >/dev/null 2>&1
eq "joined=0" "$(g uglymesh.main.joined)" "0"
eq "mesh key removed" "$(g wireless.uglymesh_5g.key)" ""
eq "ipv4_lan retained" "$(g uglymesh.main.ipv4_lan)" "$DERIVED"

# --- babeldns ------------------------------------------------------------------------
section "babeldns daemon smoke test (no ubus in the container)"
reset
uglymesh join $JOIN --no-rollback </dev/null >/dev/null 2>&1
rm -rf /tmp/uglymesh /tmp/services.log /tmp/logger.log
ucode /usr/libexec/uglymesh/babeldns_daemon.uc >/tmp/daemon.out 2>&1 &
DPID=$!
sleep 3
check "daemon still running" kill -0 $DPID
has "daemon started" "$(cat /tmp/logger.log 2>/dev/null)" "BabelDNS started (zone maneta-cccd.manet, interval 5s)"
check "servers-file created" test -f /tmp/uglymesh/babeldns.servers
has "dnsmasq restarted once because the file was missing" "$(cat /tmp/services.log 2>/dev/null)" "dnsmasq restart"
kill $DPID 2>/dev/null; sleep 1
# (busybox ip in the container has no "monitor"; the ticker keeps running)
hasnt "no ucode runtime errors" "$(cat /tmp/daemon.out)" "Runtime error"
hasnt "no ucode syntax errors" "$(cat /tmp/daemon.out)" "Syntax error"
rm -f /tmp/services.log
ucode /usr/libexec/uglymesh/babeldns_daemon.uc >/tmp/daemon.out 2>&1 &
DPID=$!
sleep 2
kill $DPID 2>/dev/null
eq "no dnsmasq restart when the file exists" "$(cat /tmp/services.log 2>/dev/null)" ""

section "babeldns daemon on a node not yet re-applied (legacy dnsmasq config)"
uci -q delete dhcp.@dnsmasq[0].serversfile
uci set dhcp.@dnsmasq[0].confdir=/tmp/uglymesh
uci set dhcp.@dnsmasq[0].conf_file=/tmp/uglymesh/babeldns.conf
uci commit dhcp
rm -rf /tmp/uglymesh /tmp/logger.log; mkdir -p /tmp/uglymesh
echo "server=/old.manet/fd00::1" > /tmp/uglymesh/babeldns.conf
ucode /usr/libexec/uglymesh/babeldns_daemon.uc >/tmp/daemon.out 2>&1 &
DPID=$!
sleep 3
kill $DPID 2>/dev/null
check "legacy conf_file kept (dnsmasq needs it)" test -f /tmp/uglymesh/babeldns.conf
checknot "no servers-file in dnsmasq's confdir" test -f /tmp/uglymesh/babeldns.servers
has "warns to run apply" "$(cat /tmp/logger.log)" "legacy dnsmasq config: run 'uglymesh apply'"

section "babeldns_lib.uc"
if ucode "$SRC/tests/babeldns_test.uc" > /tmp/bdns.out 2>&1; then
    sed 's/^/  /' /tmp/bdns.out
    PASS=$((PASS + $(grep -c '^ok' /tmp/bdns.out)))
else
    sed 's/^/  /' /tmp/bdns.out
    PASS=$((PASS + $(grep -c '^ok' /tmp/bdns.out)))
    FAIL=$((FAIL + $(grep -c '^FAIL' /tmp/bdns.out) + 0))
    grep -q '^FAIL' /tmp/bdns.out || FAIL=$((FAIL + 1))
fi

section "status_lib.uc"
if ucode "$SRC/tests/status_test.uc" > /tmp/status.out 2>&1; then
    sed 's/^/  /' /tmp/status.out
    PASS=$((PASS + $(grep -c '^ok' /tmp/status.out)))
else
    sed 's/^/  /' /tmp/status.out
    PASS=$((PASS + $(grep -c '^ok' /tmp/status.out)))
    FAIL=$((FAIL + $(grep -c '^FAIL' /tmp/status.out) + 0))
    grep -q '^FAIL' /tmp/status.out || FAIL=$((FAIL + 1))
fi

echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
