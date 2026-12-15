include $(TOPDIR)/rules.mk

PKG_NAME:=uglymesh
PKG_VERSION:=0.1.0
PKG_RELEASE:=1

PKG_MAINTAINER:=UglyMesh Core Team <dev@uglymesh.local>
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/uglymesh
  SECTION:=net
  CATEGORY:=Network
  TITLE:=UglyMesh V0 - Self-Configuring OpenWrt MANET
  DEPENDS:=+babeld +kmod-batman-adv +batctl +wpad-mesh-mbedtls +ucode +jsonfilter +ip-full +dnsmasq
  PKGARCH:=all
endef

define Package/uglymesh/description
  UglyMesh V0 turns a stock OpenWrt router into a self-configuring dual-radio
  L3 MANET node with minimal operator input. Uses 802.11s, batman-adv, Babel routing
  over IPv6 link-local addresses, deterministic IPv4 LAN derivation, and automatic
  federated DNS namespace discovery (BabelDNS).
endef

define Build/Compile
	# No compilation needed for scripts/config files
endef

define Package/uglymesh/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/uglymesh $(1)/usr/sbin/uglymesh

	$(INSTALL_DIR) $(1)/usr/libexec/uglymesh
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/common.sh $(1)/usr/libexec/uglymesh/common.sh
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/ip4_derive.uc $(1)/usr/libexec/uglymesh/ip4_derive.uc
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/radio_config.sh $(1)/usr/libexec/uglymesh/radio_config.sh
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/uci_reconcile.sh $(1)/usr/libexec/uglymesh/uci_reconcile.sh
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/babeldns_daemon.uc $(1)/usr/libexec/uglymesh/babeldns_daemon.uc
	$(INSTALL_DATA) ./files/usr/libexec/uglymesh/babeldns_lib.uc $(1)/usr/libexec/uglymesh/babeldns_lib.uc
	$(INSTALL_BIN) ./files/usr/libexec/uglymesh/status.uc $(1)/usr/libexec/uglymesh/status.uc
	$(INSTALL_DATA) ./files/usr/libexec/uglymesh/status_lib.uc $(1)/usr/libexec/uglymesh/status_lib.uc

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/uglymesh $(1)/etc/config/uglymesh

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/babeldns $(1)/etc/init.d/babeldns
	$(INSTALL_BIN) ./files/etc/init.d/uglymesh $(1)/etc/init.d/uglymesh
endef

define Package/uglymesh/conffiles
/etc/config/uglymesh
endef

$(eval $(call BuildPackage,uglymesh))
