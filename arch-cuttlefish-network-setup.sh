#!/usr/bin/env bash
#
# Cuttlefish network setup script (Arch Linux native)
# Replaces the Debian init script. No start-stop-daemon or lsb functions needed.
#
# Sets up bridges, tap devices, nftables NAT, and dnsmasq DHCP
# for Cuttlefish Android Virtual Device instances.
#
set -e

NUM_CVD_ACCOUNTS="${num_cvd_accounts:-10}"
WIFI_BRIDGE="${bridge_interface:-cvd-wbr}"
ETHERNET_BRIDGE="${bridge_interface:-cvd-ebr}"
DNS_SERVERS="${dns_servers:-8.8.8.8,8.8.4.4}"
DNS6_SERVERS="${dns6_servers:-2001:4860:4860::8888,2001:4860:4860::8844}"
CUTTLEFISH_RUN_DIR="/run/cuttlefish"

# Load defaults file
if [[ -f /etc/default/cuttlefish-host-resources ]]; then
  source /etc/default/cuttlefish-host-resources
fi

# Re-evaluate after sourcing defaults
NUM_CVD_ACCOUNTS="${num_cvd_accounts:-$NUM_CVD_ACCOUNTS}"
WIFI_BRIDGE="${bridge_interface:-$WIFI_BRIDGE}"
ETHERNET_BRIDGE="${bridge_interface:-$ETHERNET_BRIDGE}"

create_bridges="${create_bridges:-1}"
[[ -n "${bridge_interface}" ]] && create_bridges=0

# ---- helpers ----

start_dnsmasq() {
  local iface="$1" gw="$2" range="$3" ipv6_prefix="$4" ipv6_prefix_len="$5"
  local ipv6_args=""
  if [[ -n "${ipv6_prefix}" && -n "${ipv6_prefix_len}" ]]; then
    ipv6_args="--dhcp-range=${ipv6_prefix},ra-stateless,${ipv6_prefix_len} --enable-ra"
  fi
  /usr/bin/dnsmasq \
    --port=0 --strict-order --except-interface=lo \
    --interface="${iface}" --listen-address="${gw}" --bind-interfaces \
    --dhcp-range="${range}" \
    --dhcp-option="option:dns-server,${DNS_SERVERS}" \
    --dhcp-option="option6:dns-server,${DNS6_SERVERS}" \
    --conf-file="" \
    --pid-file="/run/cuttlefish-dnsmasq-${iface}.pid" \
    --dhcp-leasefile="/run/cuttlefish-dnsmasq-${iface}.leases" \
    --dhcp-no-override ${ipv6_args}
}

stop_dnsmasq() {
  local pidfile="/run/cuttlefish-dnsmasq-${1}.pid"
  [[ -f "${pidfile}" ]] && kill "$(cat "${pidfile}")" 2>/dev/null || true
  rm -f "${pidfile}"
}

create_tap() {
  ip tuntap add dev "$1" mode tap group cvdnetwork vnet_hdr
  ip link set dev "$1" up
}

destroy_tap() {
  ip link set dev "$1" down 2>/dev/null || true
  ip link delete "$1" 2>/dev/null || true
}

setup_nftables() {
  mkdir -p "${CUTTLEFISH_RUN_DIR}"
  nft add table ip cuttlefish_nat 2>/dev/null || true
  nft add chain ip cuttlefish_nat postrouting '{ type nat hook postrouting priority 100 ; }' 2>/dev/null || true
  nft add table bridge cuttlefish_bridge 2>/dev/null || true
  nft add chain bridge cuttlefish_bridge prerouting '{ type filter hook prerouting priority -250 ; }' 2>/dev/null || true
  nft add chain bridge cuttlefish_bridge forward '{ type filter hook forward priority 0 ; }' 2>/dev/null || true
}

delete_nftables() {
  nft delete table ip cuttlefish_nat 2>/dev/null || true
  nft delete table bridge cuttlefish_bridge 2>/dev/null || true
}

manage_nft_rule() {
  local op="$1" type="$2" id="$3" contents="$4"
  local family="" table="" chain=""
  case "${type}" in
    masq)    family="ip";     table="cuttlefish_nat";     chain="postrouting" ;;
    broute4|broute6) family="bridge"; table="cuttlefish_bridge"; chain="prerouting" ;;
    forward4|forward6) family="bridge"; table="cuttlefish_bridge"; chain="forward" ;;
    *) echo "Unknown rule type: ${type}"; return 1 ;;
  esac
  local handle_file="${CUTTLEFISH_RUN_DIR}/${type}-${id}.handle"
  case "${op}" in
    add)
      [[ -n "${contents}" ]] || { echo "Contents required for add"; return 1; }
      local handle
      handle=$(nft -j -e add rule "${family}" "${table}" "${chain}" "${contents}" | \
        jq -r '.nftables[] | select(has("add")) | .add.rule.handle')
      echo "${handle}" > "${handle_file}"
      ;;
    delete)
      if [[ -f "${handle_file}" ]]; then
        local h
        h=$(cat "${handle_file}")
        nft delete rule "${family}" "${table}" "${chain}" handle "${h}" 2>/dev/null || true
        rm -f "${handle_file}"
      fi
      ;;
  esac
}

create_interface() {
  local tap="$1" base="$2" idx="$3" ipv6_prefix="$4" ipv6_prefix_len="$5"
  local gateway="${base}.$((4*idx - 3))"
  local netmask="/30"
  local network="${base}.$((4*idx - 4))${netmask}"
  create_tap "${tap}"
  ip addr add "${gateway}${netmask}" broadcast + dev "${tap}"
  if [[ -n "${ipv6_prefix}" && -n "${ipv6_prefix_len}" ]]; then
    ip -6 addr add "${ipv6_prefix}1/${ipv6_prefix_len}" dev "${tap}"
  fi
  manage_nft_rule add masq "${tap}" "ip saddr ${network} masquerade"
}

destroy_interface() {
  local tap="$1" base="$2" idx="$3"
  local gateway="${base}.$((4*idx - 3))"
  local netmask="/30"
  local network="${base}.$((4*idx - 4))${netmask}"
  manage_nft_rule delete masq "${tap}"
  ip addr del "${gateway}${netmask}" dev "${tap}" 2>/dev/null || true
  destroy_tap "${tap}"
}

create_bridged_interfaces() {
  local base="$1" bridge="$2" tapbase="$3" ipv6_prefix="$4" ipv6_prefix_len="$5"
  if [[ "${create_bridges}" = "1" ]]; then
    ip link add name "${bridge}" type bridge forward_delay 0 stp_state 0
    ip link set dev "${bridge}" up
    echo 0 > "/proc/sys/net/ipv6/conf/${bridge}/disable_ipv6" 2>/dev/null || true
    echo 0 > "/proc/sys/net/ipv6/conf/${bridge}/addr_gen_mode" 2>/dev/null || true
    echo 1 > "/proc/sys/net/ipv6/conf/${bridge}/autoconf" 2>/dev/null || true
  fi
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "${tapbase}-%02d" "${i}")
    create_tap "${tap}"
    ip link set dev "${tap}" master "${bridge}"
    if [[ "${create_bridges}" != "1" ]]; then
      # Bridge exists externally - prevent unwanted bridging
      manage_nft_rule add broute4 "${tap}" "iifname ${tap} ether type ip meta broute set 1 accept"
      manage_nft_rule add forward4 "${tap}" "oifname ${tap} ether type ip drop"
    fi
  done
  if [[ "${create_bridges}" = "1" ]]; then
    local gateway="${base}.1" netmask="/24"
    local network="${base}.0${netmask}" dhcp_range="${base}.2,${base}.255"
    ip addr add "${gateway}${netmask}" broadcast + dev "${bridge}"
    if [[ -n "${ipv6_prefix}" && -n "${ipv6_prefix_len}" ]]; then
      ip -6 addr add "${ipv6_prefix}1/${ipv6_prefix_len}" dev "${bridge}"
    fi
    start_dnsmasq "${bridge}" "${gateway}" "${dhcp_range}" "${ipv6_prefix}" "${ipv6_prefix_len}"
    manage_nft_rule add masq "br-${bridge}" "ip saddr ${network} masquerade"
  fi
}

destroy_bridged_interfaces() {
  local base="$1" bridge="$2" tapbase="$3"
  if [[ "${create_bridges}" = "1" ]]; then
    local gateway="${base}.1" netmask="/24"
    local network="${base}.0${netmask}"
    manage_nft_rule delete masq "br-${bridge}"
    stop_dnsmasq "${bridge}"
    ip addr del "${gateway}${netmask}" dev "${bridge}" 2>/dev/null || true
  fi
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "${tapbase}-%02d" "${i}")
    if [[ "${create_bridges}" != "1" ]]; then
      manage_nft_rule delete forward4 "${tap}"
      manage_nft_rule delete broute4 "${tap}"
    fi
    destroy_tap "${tap}"
  done
  if [[ "${create_bridges}" = "1" ]]; then
    ip link set dev "${bridge}" down 2>/dev/null || true
    ip link delete "${bridge}" 2>/dev/null || true
  fi
}

# ---- actions ----

start() {
  echo 1 > /proc/sys/net/ipv4/ip_forward
  echo 1 > /proc/sys/net/ipv6/conf/all/forwarding

  modprobe bridge 2>/dev/null || true
  modprobe vhci-hcd 2>/dev/null || true
  modprobe vhost_net 2>/dev/null || true
  modprobe vhost_vsock 2>/dev/null || true

  setup_nftables

  # Ethernet: 192.168.98.X
  create_bridged_interfaces 192.168.98 "${ETHERNET_BRIDGE}" cvd-etap "" ""

  # Mobile: 192.168.97.X and 192.168.93.X
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "cvd-mtap-%02d" "${i}")
    if [[ "${i}" -lt 65 ]]; then
      create_interface "${tap}" 192.168.97 "${i}"
    else
      create_interface "${tap}" 192.168.93 "$((i - 64))"
    fi
  done

  # WiFi: 192.168.96.X bridge + 192.168.94/95.X individual
  create_bridged_interfaces 192.168.96 "${WIFI_BRIDGE}" cvd-wtap "" ""
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "cvd-wifiap-%02d" "${i}")
    if [[ "${i}" -lt 65 ]]; then
      create_interface "${tap}" 192.168.94 "${i}"
    else
      create_interface "${tap}" 192.168.95 "$((i - 64))"
    fi
  done

  # NVIDIA GPU support
  /usr/bin/nvidia-modprobe --modeset 2>/dev/null || true

  echo "Cuttlefish network setup: DONE"
}

stop() {
  destroy_bridged_interfaces 192.168.98 "${ETHERNET_BRIDGE}" cvd-etap
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "cvd-mtap-%02d" "${i}")
    if [[ "${i}" -lt 65 ]]; then
      destroy_interface "${tap}" 192.168.97 "${i}"
    else
      destroy_interface "${tap}" 192.168.93 "$((i - 64))"
    fi
  done
  destroy_bridged_interfaces 192.168.96 "${WIFI_BRIDGE}" cvd-wtap
  for i in $(seq "${NUM_CVD_ACCOUNTS}"); do
    local tap
    tap=$(printf "cvd-wifiap-%02d" "${i}")
    if [[ "${i}" -lt 65 ]]; then
      destroy_interface "${tap}" 192.168.94 "${i}"
    else
      destroy_interface "${tap}" 192.168.95 "$((i - 64))"
    fi
  done
  delete_nftables
  echo "Cuttlefish network cleanup: DONE"
}

# ---- main ----
case "${1:-}" in
  start|stop) "$1" ;;
  restart) stop; start ;;
  status) echo "cuttlefish-network-setup: check \`ip link\` and \`nft list tables\`" ;;
  *) echo "Usage: $0 {start|stop|restart|status}"; exit 1 ;;
esac
