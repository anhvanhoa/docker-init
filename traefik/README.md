# Traefik trên VPS

Cửa vào HTTP/HTTPS và mail của VPS (`103.116.38.151`, tailnet `vps-main` = `100.64.0.1`).

## Thành phần

| File | Nội dung |
|---|---|
| `docker-compose.yml` | Traefik v3.7.1: cổng 80, 443, mail (25, 465, 587, 993), certresolver `le` (HTTP challenge) |
| `dynamic/*.yml` | Route tới dịch vụ không nằm trên VPS; Traefik tự nạp khi file đổi |
| `docker-compose.farm.yml` | Bản cũ cho deploy blue/green (cần `sf_network`, không mở cổng mail). Không chạy cùng bản chính |
| `letsencrypt/` | `acme.json` (chứng chỉ và private key), không commit |

Dịch vụ chạy trên VPS (headscale, mailserver) khai báo route bằng label Docker và phải join network `web`.

## Chạy

```bash
docker network create web   # chỉ lần đầu
docker compose config -q && docker compose up -d
```

`up -d` tạo lại container khi compose đổi, web, mail và headscale gián đoạn vài giây. Sửa file trong `dynamic/` thì không cần khởi động lại.

## Web của farm (`f.pexam.io.vn`)

```
Trình duyệt --HTTPS--> VPS (Traefik) --HTTP qua Tailscale--> máy cá nhân 100.64.0.2:80 (Traefik của Dokploy) --> web:3000
```

1. **DNS:** bản ghi A `f` trỏ `103.116.38.151`, để **DNS only**. Không trỏ IP tailnet `100.64.x.x` (chỉ máy trong VPN tới được).
2. **Dokploy (máy cá nhân):** container `dokploy-traefik` đang chạy. Compose `web` > Domains: Host `f.pexam.io.vn`, service `web`, port `3000`,
   **HTTPS tắt**, rồi **Deploy**. Bật HTTPS ở đây sẽ gây lặp chuyển hướng và không xin được chứng chỉ.
3. **VPS:** `dynamic/farm-web.yml` (đã có). Tailscale trên VPS phải đang chạy (xem `../headscale`).
4. **SSH** vẫn đi qua Cloudflare Tunnel (`ssh.pexam.io.vn`), không liên quan Traefik; đừng tắt `cloudflared` trên máy cá nhân.

Thêm domain khác trỏ về máy cá nhân: thêm router và service vào `dynamic/`, lặp lại bước 1 và 2.

## Kiểm tra

```bash
curl -s -o /dev/null -w "%{http_code}\n" -H "Host: f.pexam.io.vn" http://100.64.0.2/   # trên VPS, mong đợi 200
curl -sI https://f.pexam.io.vn/
docker logs --tail 50 traefik
```

| Hiện tượng | Nguyên nhân thường gặp |
|---|---|
| Lệnh `curl` đầu trả `404` | Domain chưa khai báo hoặc chưa Deploy trong Dokploy |
| `curl` đầu không kết nối được | Tailscale hoặc `dokploy-traefik` đang tắt |
| `504` / `502` ở domain | VPS không tới được `100.64.0.2:80` |
| Chứng chỉ `TRAEFIK DEFAULT CERT` | DNS sai IP hoặc đang bật proxy; sửa xong thì `docker restart traefik` |
| `ERR_TOO_MANY_REDIRECTS` | Domain trong Dokploy đang bật HTTPS |
