#!/usr/bin/env bash
# Chạy trên VPS: chuyển tiếp âm thanh WebRTC của LiveKit (7881/tcp, 7882/udp) về máy Dokploy qua Tailscale.
#
#   sudo ./livekit-forward.sh        thêm luật (chạy lại nhiều lần không bị trùng)
#   sudo ./livekit-forward.sh down   gỡ luật
#
# Luật iptables mất khi khởi động lại: đặt script này vào một systemd unit chạy sau docker.service và tailscaled.service.
# Firewall của VPS/nhà cung cấp cũng phải mở 7881/tcp và 7882/udp.
set -euo pipefail

TARGET="${TARGET:-100.64.0.2}"
WAN="${WAN:-$(ip -4 route show default | awk '{print $5; exit}')}"
ACTION="${1:-up}"

rule() { # bảng, chuỗi, điều kiện...
  local table="$1" chain="$2"
  shift 2
  if [ "$ACTION" = down ]; then
    while iptables -t "$table" -C "$chain" "$@" 2>/dev/null; do iptables -t "$table" -D "$chain" "$@"; done
  else
    iptables -t "$table" -C "$chain" "$@" 2>/dev/null || iptables -t "$table" -I "$chain" "$@"
  fi
}

[ "$ACTION" = down ] || sysctl -qw net.ipv4.ip_forward=1

for p in tcp:7881 udp:7882; do
  proto="${p%:*}" port="${p#*:}"
  rule nat PREROUTING -i "$WAN" -p "$proto" --dport "$port" -j DNAT --to-destination "$TARGET"
  # Đổi địa chỉ nguồn để gói trả lời quay về qua VPS.
  rule nat POSTROUTING -o tailscale0 -d "$TARGET" -p "$proto" --dport "$port" -j MASQUERADE
  # DOCKER-USER: Docker đặt FORWARD mặc định là DROP.
  rule filter DOCKER-USER -d "$TARGET" -p "$proto" --dport "$port" -j ACCEPT
  rule filter DOCKER-USER -s "$TARGET" -p "$proto" --sport "$port" -j ACCEPT
done

echo "Xong ($ACTION): $WAN 7881/tcp, 7882/udp -> $TARGET"
