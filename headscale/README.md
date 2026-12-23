# Headscale + Tailscale sau Traefik

Control server VPN tự host tại `https://vpn.pexam.io.vn`, kèm một container Tailscale đưa chính VPS vào tailnet (`vps-main`).

| Thành phần | Image | Ghi chú |
|---|---|---|
| headscale | `headscale/headscale:0.29.9` | Sau Traefik, port nội bộ 8080 |
| tailscale | `tailscale/tailscale:v1.104.7` | `network_mode: host`, kernel networking |

## Yêu cầu

- Traefik đang chạy trên network `web`, có certresolver `le` (xem `../traefik`).
- DNS `vpn.pexam.io.vn` trỏ thẳng về IP VPS. Nếu dùng Cloudflare, để **DNS only** (đám mây xám): headscale không hỗ trợ chạy sau Cloudflare proxy.
- VPS có `/dev/net/tun`.

## Cài đặt lần đầu

1. Tạo thư mục và lấy file cấu hình mẫu đúng phiên bản:

   ```bash
   sudo mkdir -p /opt/headscale/config /opt/headscale/data
   sudo curl -fsSL -o /opt/headscale/config/config.yaml https://raw.githubusercontent.com/juanfont/headscale/v0.29.9/config-example.yaml
   ```

2. Sửa `config.yaml`:

   ```yaml
   server_url: https://vpn.pexam.io.vn
   listen_addr: 0.0.0.0:8080
   dns:
     base_domain: tailnet.internal   # không được trùng domain của server_url
   ```

3. Chạy headscale và tạo user:

   ```bash
   docker compose up -d headscale
   docker exec headscale headscale users create admin
   docker exec headscale headscale users list
   ```

4. Tạo preauth key (thay `<ID>` bằng ID của user), rồi ghi vào `.env` (`cp .env.example .env`):

   ```bash
   docker exec headscale headscale preauthkeys create --user <ID> --expiration 1h
   ```

5. Chạy Tailscale trên VPS:

   ```bash
   docker compose up -d tailscale
   docker exec tailscale tailscale status
   ```

## Thêm máy khác

```bash
sudo tailscale up --login-server=https://vpn.pexam.io.vn
```

Mở URL được in ra và chạy lệnh đăng ký mà trang đó hiển thị trên VPS (thêm `docker exec headscale` ở đầu).

## Nâng cấp

**Nâng headscale trước, client Tailscale sau.** Không nhảy cóc bản minor (0.29 → 0.30 → 0.31). Migration database có thể không quay lại được, nên sao lưu trước:

```bash
docker stop headscale
sudo cp -a /opt/headscale /opt/headscale.bak-$(date +%F)
```

Đổi tag image trong compose, rồi `docker compose up -d headscale`. Nếu phải quay lại, khôi phục cả image lẫn thư mục sao lưu.

Bản sao lưu chứa private key của server, xóa khi đã chạy ổn.

## Khắc phục sự cố

### `tailscale ping` được nhưng `ping`/`ssh` không được

Đã gặp với headscale 0.29.5 và client Tailscale từ 1.106: `LastHandshake` là `0001-01-01`, `RxBytes` bằng 0. Nguyên nhân là headscale gửi sai capability version của peer. Đã sửa từ [0.29.8](https://github.com/juanfont/headscale/releases/tag/v0.29.8).

```bash
tailscale version
tailscale status --json | jq '.Peer[] | {HostName, LastHandshake, RxBytes, TxBytes}'
```

### `x509: certificate is valid for ...traefik.default`

Traefik chưa có cert cho domain nên trả cert mặc định, container `tailscale` sẽ restart liên tục. Kiểm tra DNS (không bật Cloudflare proxy) và log ACME:

```bash
curl -vI https://vpn.pexam.io.vn/health 2>&1 | grep -E 'issuer|subject|HTTP/'
docker logs traefik 2>&1 | grep -iE 'acme|unable' | tail -20
docker restart traefik   # thử cấp cert lại
```

### Kiểm tra ACL

Không khai báo policy thì headscale cho phép mọi node nói chuyện với nhau.
