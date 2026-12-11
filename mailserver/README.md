# README: Khắc phục lỗi Fail2ban chặn kết nối SMTP qua Traefik

## 1. Tổng quan sự cố

**Mô hình triển khai:**

- Docker Mailserver: `ghcr.io/docker-mailserver/docker-mailserver`
- Reverse Proxy: Traefik v3.7.1
- Webmail: SnappyMail
- Docker Network: `web`
- Mail domain: `mail.pexam.io.vn`
- Webmail domain: `webmail.pexam.io.vn`

Các container sử dụng chung Docker network `web`.

| Container | IP nội bộ |
|---|---|
| Traefik | `172.19.0.6` |
| SnappyMail | `172.19.0.5` |
| Mailserver | `172.19.0.7` |

## 2. Hiện tượng

SMTP Submission qua cổng 587 không hoạt động.

Kiểm tra kết nối từ bên ngoài:

```bash
openssl s_client \
  -starttls smtp \
  -connect mail.pexam.io.vn:587 \
  -servername mail.pexam.io.vn
```

Kết quả ban đầu:

- Kết nối bị timeout.
- SnappyMail không thể gửi email thông qua SMTP.
- Traefik không thể kết nối đến Mailserver.

## 3. Quá trình chẩn đoán

### 3.1. Kiểm tra Postfix

```bash
docker exec mail_server-mailserver-1 \
  ss -lntp | grep ':587'
```

Kết quả:

```text
LISTEN 0 100 0.0.0.0:587
LISTEN 0 100 [::]:587
```

Kết luận: Postfix đang lắng nghe trên tất cả interface, không phải lỗi bind localhost.

### 3.2. Kiểm tra Docker Network

```bash
docker network inspect web \
  --format '{{range .Containers}}{{println .Name .IPv4Address}}{{end}}'
```

Kết quả xác nhận cả Traefik, SnappyMail và Mailserver đều nằm trong cùng mạng `web`.

### 3.3. Kiểm tra kết nối giữa các container

Từ SnappyMail:

```bash
docker exec mail_server-snappymail-1 \
  nc -vz -w 3 172.19.0.7 587
```

Kết quả:

```text
172.19.0.7:587 open
```

Từ Traefik:

```bash
docker exec traefik \
  nc -vz -w 3 172.19.0.7 587
```

Kết quả:

```text
Operation timed out
```

Kết luận: Chỉ kết nối xuất phát từ Traefik bị chặn.

### 3.4. Kiểm tra TCP bằng tcpdump

```bash
sudo timeout 10 tcpdump -ni br-b5e03bb8b885 \
'tcp and host 172.19.0.6 and host 172.19.0.7 and port 587'
```

Kết quả:

```text
172.19.0.6 > 172.19.0.7.587: Flags [S]
172.19.0.6 > 172.19.0.7.587: Flags [S]
172.19.0.6 > 172.19.0.7.587: Flags [S]
```

Không có gói SYN-ACK phản hồi.

Kết luận: Gói SYN đã đến bridge Docker nhưng Mailserver không phản hồi.

## 4. Nguyên nhân gốc

Kiểm tra Fail2ban bên trong Mailserver:

```bash
docker exec mail_server-mailserver-1 \
  fail2ban-client status
```

Kết quả:

```text
Number of jail: 3
Jail list: custom, dovecot, postfix
```

Kiểm tra nftables:

```bash
docker exec mail_server-mailserver-1 nft list ruleset
```

Phát hiện:

```text
table inet f2b-table {
    set addr-set-postfix {
        type ipv4_addr
        flags interval
        elements = { 172.19.0.6 }
    }

    chain f2b-chain {
        type filter hook input priority filter - 1;
        policy accept;

        meta l4proto tcp ip saddr @addr-set-postfix drop
    }
}
```

**Nguyên nhân:** Fail2ban jail `postfix` đã đưa IP `172.19.0.6` của Traefik vào danh sách chặn.

Vì vậy, mọi kết nối TCP từ Traefik đến Mailserver đều bị DROP.

## 5. Khắc phục sự cố

### 5.1. Gỡ chặn IP Traefik

```bash
docker exec mail_server-mailserver-1 \
  fail2ban-client set postfix unbanip 172.19.0.6
```

Kết quả:

```text
1
```

### 5.2. Kiểm tra lại kết nối nội bộ

```bash
docker exec traefik \
  nc -vz -w 3 172.19.0.7 587
```

Kết quả:

```text
172.19.0.7:587 open
```

### 5.3. Kiểm tra SMTP STARTTLS

```bash
timeout 10 openssl s_client \
  -starttls smtp \
  -connect mail.pexam.io.vn:587 \
  -servername mail.pexam.io.vn -brief
```

Kết quả:

```text
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Peer certificate: CN = mail.pexam.io.vn
Verification: OK
```

Kết luận: SMTP Submission đã hoạt động trở lại, chứng chỉ TLS hợp lệ.

## 6. Cấu hình phòng tránh lỗi tái diễn

### 6.1. Vị trí lưu cấu hình

Docker Compose đang sử dụng volume:

```yaml
volumes:
  - mail_config:/tmp/docker-mailserver/
```

Volume thực tế trên host:

```text
/var/lib/docker/volumes/mail_server_mail_config/_data
```

Không đặt file cấu hình trong thư mục Compose nếu chưa mount thư mục đó vào container.

### 6.2. Cấu hình IP cần bỏ qua

Tạo file:

```text
/var/lib/docker/volumes/mail_server_mail_config/_data/fail2ban-jail.cf
```

Nội dung:

```ini
[DEFAULT]
ignoreip = 127.0.0.1/8 172.19.0.6
```

### 6.3. Áp dụng cấu hình

Cần bảo đảm Docker Mailserver thực sự nạp file `fail2ban-jail.cf` vào cấu hình Fail2ban. Sau khi nạp, kiểm tra:

```bash
docker exec mail_server-mailserver-1 \
  fail2ban-client get postfix ignoreip
```

Kết quả mong muốn:

```text
127.0.0.1/8
172.19.0.6
```

Kiểm tra thêm jail Dovecot:

```bash
docker exec mail_server-mailserver-1 \
  fail2ban-client get dovecot ignoreip
```

Nếu cấu hình chưa được nạp, kiểm tra file cấu hình thực tế trong `/etc/fail2ban/jail.d/` và cơ chế nạp cấu hình của phiên bản Docker Mailserver đang sử dụng.

Sau khi thay đổi cấu hình, có thể restart Fail2ban:

```bash
docker exec mail_server-mailserver-1 \
  supervisorctl restart fail2ban
```

**Lưu ý:** Việc restart Fail2ban không tự động chứng minh cấu hình mới đã được nạp. Luôn xác nhận lại bằng `fail2ban-client get`.

## 7. Checklist kiểm tra sau khi triển khai

- [ ] Traefik và Mailserver cùng Docker network `web`.
- [ ] Postfix lắng nghe `0.0.0.0:587`.
- [ ] IP Traefik không nằm trong danh sách ban.
- [ ] IP Traefik nằm trong `ignoreip` của jail `postfix`.
- [ ] IP Traefik nằm trong `ignoreip` của jail `dovecot`.
- [ ] Traefik kết nối được Mailserver qua cổng 587.
- [ ] SMTP STARTTLS hoạt động.
- [ ] Chứng chỉ TLS hợp lệ.
- [ ] Cấu hình vẫn tồn tại sau khi restart container.

## 8. Kết luận

Lỗi không xuất phát từ Postfix, Traefik router, Docker network hay chứng chỉ TLS.

Nguyên nhân trực tiếp là **Fail2ban trong Docker Mailserver chặn IP nội bộ của Traefik (`172.19.0.6`)**.

Giải pháp gồm:

1. Gỡ ban IP Traefik.
2. Thêm IP Traefik vào danh sách `ignoreip`.
3. Lưu cấu hình trong Docker volume persistent.
4. Xác nhận cấu hình được nạp vào tất cả jail liên quan.

Không nên tắt Fail2ban toàn bộ vì sẽ làm giảm khả năng bảo vệ Mailserver trước các cuộc tấn công dò mật khẩu.