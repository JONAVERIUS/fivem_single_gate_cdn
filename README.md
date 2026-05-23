# FiveM Single Gate + CDN Installer

Auto installer untuk membuat **single target FiveM Gate + CDN** di VPS Ubuntu/Debian.

Tool ini cocok untuk 1 server target saja. Tidak memakai sistem multi-customer atau multi-target.

## Fitur

- Gate TCP/UDP untuk FiveM.
- CDN/cache resource FiveM via Nginx HTTP cache.
- Bisa install Gate + CDN, Gate only, atau CDN only.
- Bisa ubah target server backend.
- Bisa ubah gate port / CDN ID.
- Bisa clear cache CDN.
- Bisa menampilkan baris `server.cfg`.
- Auto install Nginx + stream module.
- Auto setup firewall `ufw`.
- Auto tuning ringan Nginx dan sysctl.
- Auto backup config sebelum perubahan.

## Arsitektur

Gate player:

```text
PUBLIC_IP:GATE_PORT -> BACKEND_IP:BACKEND_PORT
```

CDN resource:

```text
http://PUBLIC_IP/GATE_PORT/files -> http://BACKEND_IP:BACKEND_PORT/files
```

Contoh:

```text
207.148.69.129:2208 -> 178.128.114.62:30120
http://207.148.69.129/2208/files -> http://178.128.114.62:30120/files
```

## Requirement

- VPS Ubuntu/Debian.
- Akses root.
- Port SSH tetap terbuka.
- Backend FiveM server aktif.
- Disarankan VPS fresh atau VPS khusus gate/CDN.

## Install Cepat

Login ke VPS:

```bash
ssh root@IP_VPS
```

Download script:

```bash
cd /root
wget -O fivem_single_gate_cdn.sh https://raw.githubusercontent.com/JONAVERIUS/fivem_single_gate_cdn/refs/heads/main/fivem_single_gate_cdn.sh
```

Jika `wget` belum ada, pakai `curl`:

```bash
cd /root
curl -L -o fivem_single_gate_cdn.sh https://raw.githubusercontent.com/JONAVERIUS/fivem_single_gate_cdn/refs/heads/main/fivem_single_gate_cdn.sh
```

Beri permission:

```bash
chmod +x fivem_single_gate_cdn.sh
```

Jalankan:

```bash
./fivem_single_gate_cdn.sh
```

## Validasi File Setelah Download

Cek jumlah baris:

```bash
wc -l fivem_single_gate_cdn.sh
```

File normal harus berisi ratusan baris. Jika hanya beberapa baris, upload file di GitHub kemungkinan rusak.

Cek syntax:

```bash
bash -n fivem_single_gate_cdn.sh
```

Jika tidak muncul output, syntax aman.

## Cara Install Gate + CDN

Jalankan script:

```bash
./fivem_single_gate_cdn.sh
```

Pilih menu:

```text
1. Install / Reconfigure Gate + CDN
```

Contoh input:

```text
Public IP VPS          : 207.148.69.129
Backend FiveM IP       : 178.128.114.62
Backend FiveM Port     : 30120
Gate Port / CDN ID     : 2208
Aktifkan Gate TCP/UDP? : yes
Aktifkan CDN cache?    : yes
Ukuran cache CDN       : 80g
```

Hasil:

```text
Gate:
207.148.69.129:2208 -> 178.128.114.62:30120

CDN:
http://207.148.69.129/2208/files -> http://178.128.114.62:30120/files
```

## Tambahkan Ke server.cfg FiveM

Setelah CDN aktif, tambahkan ini ke `server.cfg` server FiveM target:

```cfg
set adhesive_cdnKey "2208"
fileserver_add ".*" "http://207.148.69.129/2208/files"
```

Sesuaikan `2208` dan IP dengan input yang kamu pakai.

Setelah itu restart server FiveM.

## Menu Script

```text
1. Install / Reconfigure Gate + CDN
2. Ubah Target Server
3. Ubah Gate Port / CDN ID
4. Show Status
5. Show server.cfg Lines
6. Clear CDN Cache
7. Remove Gate/CDN Config
0. Exit
```

## Ubah Target Server

Jika backend FiveM berubah, jalankan:

```bash
./fivem_single_gate_cdn.sh
```

Pilih:

```text
2. Ubah Target Server
```

Masukkan backend baru:

```text
Backend FiveM IP baru   : 1.2.3.4
Backend FiveM Port baru : 30120
```

Jika CDN aktif, script akan menawarkan clear cache agar cache server lama tidak tercampur dengan server baru.

## Ubah Gate Port / CDN ID

Pilih:

```text
3. Ubah Gate Port / CDN ID
```

Contoh dari `2208` ke `3300`.

Maka:

```text
Gate lama : PUBLIC_IP:2208
Gate baru : PUBLIC_IP:3300

CDN lama  : http://PUBLIC_IP/2208/files
CDN baru  : http://PUBLIC_IP/3300/files
```

Jangan lupa update `server.cfg`:

```cfg
set adhesive_cdnKey "3300"
fileserver_add ".*" "http://PUBLIC_IP/3300/files"
```

## Cek Status

Dari menu pilih:

```text
4. Show Status
```

Atau cek manual:

```bash
systemctl status nginx
nginx -t
ss -lntu | grep GATE_PORT
curl -i http://PUBLIC_IP/
```

Contoh:

```bash
ss -lntu | grep 2208
curl -i http://207.148.69.129/
```

## Clear Cache CDN

Dari menu pilih:

```text
6. Clear CDN Cache
```

Cache tersimpan di:

```text
/srv/fivem-cache/GATE_PORT
```

Contoh:

```text
/srv/fivem-cache/2208
```

## File Yang Dibuat Di VPS

Config utama script:

```text
/etc/fivem-single-gate-cdn/config.conf
```

Config Nginx gate:

```text
/etc/nginx/stream.d/fivem_single_gate.conf
```

Config Nginx CDN:

```text
/etc/nginx/conf.d/fivem_single_cdn.conf
```

Cache CDN:

```text
/srv/fivem-cache/GATE_PORT
```

Backup:

```text
/root/fivem-single-gate-cdn-backups
```

## Port Yang Dibuka

Script akan membuka firewall:

```text
22/tcp
GATE_PORT/tcp
GATE_PORT/udp
80/tcp
```

Jika CDN dimatikan, port `80/tcp` tidak wajib dipakai.

## Gate Only

Saat install, pilih:

```text
Aktifkan Gate TCP/UDP? : yes
Aktifkan CDN cache?    : no
```

Hasil:

```text
PUBLIC_IP:GATE_PORT -> BACKEND_IP:BACKEND_PORT
```

## CDN Only

Saat install, pilih:

```text
Aktifkan Gate TCP/UDP? : no
Aktifkan CDN cache?    : yes
```

Hasil:

```text
http://PUBLIC_IP/GATE_PORT/files -> http://BACKEND_IP:BACKEND_PORT/files
```

Player tetap bisa connect langsung ke backend, tapi resource download lewat CDN selama `server.cfg` memakai `fileserver_add`.

## Catatan Penting

Gate dan CDN adalah fitur terpisah.

Jika player connect langsung ke backend tanpa gate, CDN tetap bisa digunakan selama `server.cfg` sudah memakai:

```cfg
set adhesive_cdnKey "GATE_PORT"
fileserver_add ".*" "http://PUBLIC_IP/GATE_PORT/files"
```

Jika ingin player wajib lewat gate, batasi port backend FiveM agar hanya menerima koneksi dari IP VPS gate.

## Security

Setelah setup selesai:

- Ganti password root jika pernah dibagikan.
- Lebih aman pakai SSH key.
- Jangan expose backend langsung jika semua player harus lewat gate.
- Pastikan port yang dibuka sesuai kebutuhan.

