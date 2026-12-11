# README - Cấu hình SSL cho Docker Mailserver

## 1. Mục tiêu

Sử dụng chứng chỉ SSL Let's Encrypt do Traefik cấp để cấu hình TLS cho Docker Mailserver.

Các dịch vụ cần SSL:

| Dịch vụ | Port | Giao thức |
|---|---:|---|
| SMTP | 25 | STARTTLS |
| SMTPS | 465 | SSL/TLS |
| Submission | 587 | STARTTLS |
| IMAPS | 993 | SSL/TLS |

Domain sử dụng:

- Mail server: `mail.pexam.io.vn`
- Webmail: `webmail.pexam.io.vn`

## 2. Kiến trúc

```text
Let's Encrypt
      |
      v
Traefik ACME
      |
      v
acme.json
      |
      v
Extract certificate
      |
      +-- fullchain.pem
      |
      +-- privkey.pem
      |
      v
Docker Mailserver
      |
      +-- SMTP 25
      +-- SMTPS 465
      +-- Submission 587
      +-- IMAPS 993
```

## 3. Thông tin chứng chỉ

Thư mục chứa chứng chỉ trên host:

```text
/home/nva/docker-init/mail-certs/
```

Các file:

```text
mail-certs/
├── fullchain.pem
└── privkey.pem
```

Nguồn chứng chỉ:

```text
/home/nva/docker-init/traefik/letsencrypt/acme.json
```

Thông tin chứng chỉ đã kiểm tra:

- Common Name: `mail.pexam.io.vn`
- CA: Let's Encrypt
- Issuer: Let's Encrypt YR1
- Ngày bắt đầu: 11/12/2026
- Ngày hết hạn: 11/03/2027

## 4. Quyền truy cập file

Thiết lập quyền bảo vệ private key:

```bash
sudo chmod 700 /home/nva/docker-init/mail-certs

sudo chmod 600 /home/nva/docker-init/mail-certs/fullchain.pem
sudo chmod 600 /home/nva/docker-init/mail-certs/privkey.pem
```

Không chia sẻ hoặc commit `privkey.pem` lên Git.

## 5. Cấu hình Docker Mailserver

Trong `compose.yaml`, thêm cấu hình:

### Environment

```yaml
environment:
  SSL_TYPE: manual
  SSL_CERT_PATH: /tmp/dms-certs/fullchain.pem
  SSL_KEY_PATH: /tmp/dms-certs/privkey.pem
```

### Volumes

```yaml
volumes:
  - /home/nva/docker-init/mail-certs:/tmp/dms-certs:ro
```

Lưu ý: Nếu đang khai báo `SSL_TYPE` trong file `.env`, cần kiểm tra và loại bỏ giá trị cũ để tránh xung đột.

## 6. Khởi động lại Mailserver

```bash
cd /etc/komodo/stacks/mail_server

docker compose up -d --force-recreate mailserver
```

Kiểm tra container:

```bash
docker ps | grep mailserver
```

Kiểm tra trạng thái dịch vụ:

```bash
docker exec mail_server-mailserver-1 supervisorctl status
```

## 7. Kiểm tra chứng chỉ

### Kiểm tra file certificate

```bash
openssl x509 \
  -in /home/nva/docker-init/mail-certs/fullchain.pem \
  -noout -subject -issuer -dates
```

### Kiểm tra private key

```bash
openssl pkey \
  -in /home/nva/docker-init/mail-certs/privkey.pem \
  -check -noout
```

### Kiểm tra IMAPS 993

```bash
openssl s_client \
  -connect mail.pexam.io.vn:993 \
  -servername mail.pexam.io.vn
```

### Kiểm tra SMTP Submission 587

```bash
openssl s_client \
  -starttls smtp \
  -connect mail.pexam.io.vn:587 \
  -servername mail.pexam.io.vn \
  -crlf
```

Kết nối SMTP thành công cần nhận được phản hồi SMTP `220` và có thể thương lượng STARTTLS.

## 8. Kiểm tra cấu hình Dovecot

```bash
docker exec mail_server-mailserver-1 doveconf -n | grep -E 'ssl|protocols'
```

Kiểm tra port:

```bash
docker exec mail_server-mailserver-1 ss -lntp | grep -E ':143|:993'
```

## 9. Cập nhật chứng chỉ khi gia hạn

Traefik tự động gia hạn chứng chỉ trong `acme.json`, nhưng Docker Mailserver đang sử dụng bản certificate được trích xuất riêng.

Khi Traefik gia hạn:

1. Trích xuất certificate mới từ `acme.json`.
2. Ghi đè `fullchain.pem` và `privkey.pem`.
3. Kiểm tra certificate và private key.
4. Khởi động lại Mailserver để nạp chứng chỉ mới.

Ví dụ:

```bash
cd /etc/komodo/stacks/mail_server

docker compose restart mailserver
```

Nên triển khai script tự động trích xuất và reload Mailserver sau khi Traefik gia hạn chứng chỉ.

## 10. Xử lý sự cố

### IMAPS 993 không hoạt động

Kiểm tra:

```bash
docker exec mail_server-mailserver-1 ss -lntp | grep 993

docker exec mail_server-mailserver-1 doveconf -n | grep ssl

docker logs --tail 100 mail_server-mailserver-1
```

### SMTP 587 không phản hồi STARTTLS

Kiểm tra:

```bash
docker exec mail_server-mailserver-1 postconf -M submission/inet

docker exec mail_server-mailserver-1 postconf -n | grep -E \
'smtpd_banner|smtpd_tls|smtpd_sasl'

docker exec mail_server-mailserver-1 \
tail -n 100 /var/log/mail/mail.log
```

Lưu ý: Lỗi `Didn't find STARTTLS in server response` không đồng nghĩa với lỗi chứng chỉ. Cần xác nhận Postfix trả về SMTP greeting `220` và quảng bá lệnh `STARTTLS` trước.

### Kiểm tra quyền truy cập chứng chỉ trong container

```bash
docker exec mail_server-mailserver-1 \
ls -l /tmp/dms-certs/
```

---

## 11. Lưu ý bảo mật

- Không commit `acme.json` lên Git.
- Không commit `privkey.pem` lên Git.
- Không cấp quyền đọc private key cho người dùng không cần thiết.
- Chỉ mount thư mục chứng chỉ ở chế độ read-only.
- Theo dõi ngày hết hạn chứng chỉ.
- Không coi việc Traefik gia hạn thành công là Mailserver đã tự động nhận chứng chỉ mới.

## 12. Trạng thái triển khai

| Hạng mục | Trạng thái |
|---|---|
| Traefik cấp certificate | Đã thực hiện |
| Trích xuất fullchain.pem | Đã thực hiện |
| Trích xuất privkey.pem | Đã thực hiện |
| Kiểm tra certificate | Đã thực hiện |
| Kiểm tra private key | Đã thực hiện |
| Cấu hình SSL_TYPE=manual | Chưa xác nhận |
| Mount certificate vào Mailserver | Chưa xác nhận |
| IMAPS 993 hoạt động | Chưa xác nhận |
| SMTP STARTTLS 587 hoạt động | Đang kiểm tra |

**Kết luận:** Traefik đã cấp chứng chỉ hợp lệ cho `mail.pexam.io.vn`. Mailserver cần được cấu hình sử dụng certificate này và kiểm tra riêng từng giao thức SMTP/IMAP.
