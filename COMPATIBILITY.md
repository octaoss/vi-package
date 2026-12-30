# VIYOs Package Compatibility Matrix (`vi-package`)

Verifikasi dilakukan pada **Debian 13 (trixie)** tanpa `systemd` (dengan pin `/etc/apt/preferences.d/no-systemd` dan guard `/usr/sbin/policy-rc.d`) menggunakan `runitrsd` + `runitrs` + `vi` di VM QEMU VIYOs (`scripts/test-packages.sh`).

Setiap paket yang berstatus **lulus** telah melewati alur penuh:
1. `vi install -y <paket>` (memastikan `systemd` tidak ikut terpasang dan `policy-rc.d` mencegah daemon sysvinit bentrok port)
2. `runitrs start <service>` + pengecekan `runitrs status`
3. Verifikasi fungsional (port TCP/UDP, socket Unix, HTTP, atau perintah klien seperti `pg_isready`, `psql`, `mariadb`, `redis-cli ping`, `valkey-cli ping`, `varnishadm ping`, `docker info`, `ctr version`, `virsh version`, `fail2ban-client ping`, `supervisorctl status`, dll.)
4. `runitrs restart <service>` + verifikasi fungsional ulang
5. `runitrs stop <service>` + memastikan **tidak ada proses yatim**
6. `vi uninstall <paket>` + memastikan file YAML terhapus bersih dari `/etc/runitrs/services/`

## Ringkasan

| Status | Jumlah |
| --- | ---: |
| **lulus** | **58** |
| **gagal** | **2** |
| **belum diuji** | **0** |
| **Total paket** | **60** |

---

## Web (9 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `nginx` | `nginx` | simple (foreground) | TCP `:80` + HTTP `GET /` | **lulus** | `exec_start_pre: nginx -t`, `exec_reload`, `exec_stop` |
| `apache2` | `apache2` | simple (`-D FOREGROUND`) | TCP `:80` + HTTP `GET /` | **lulus** | `runtime_directory: lock (1777), apache2` |
| `caddy` | `caddy` | simple (foreground) | TCP `:80` + HTTP `GET /` | **lulus** | `LimitNOFILE=1048576`, `exec_reload` |
| `lighttpd` | `lighttpd` | simple (`-D`) | TCP `:80` + HTTP `GET /` | **lulus** | `exec_start_pre: lighttpd -tt`, `LimitNOFILE=32768:524288` |
| `haproxy` | `haproxy` | simple (`-W`) | Proses `haproxy` + config test | **lulus** | `environment_file: -/etc/default/haproxy` |
| `varnish` | `varnish` | simple (`-F`) | TCP `:6081` + `varnishadm ping` | **lulus** | Inisialisasi idempoten `/var/lib/varnish` & `/etc/varnish/secret` |
| `squid` | `squid` | simple (`--foreground`) | TCP `:3128` | **lulus** | `exec_start_pre: squid --foreground -z` |
| `php8.4-fpm` | `php8.4-fpm` | simple (`--nodaemonize`) | Socket `/run/php/php8.4-fpm.sock` | **lulus** | `runtime_directory: php` |
| `tomcat11` | `tomcat11` | simple (foreground) | TCP `:8080` + HTTP `GET /` | **lulus** | Berjalan sebagai `tomcat:tomcat` |

## Database & Cache (8 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `postgresql` | `postgresql`, `postgresql@`, `pg_*@` | simple + template forking | `pg_isready`, `psql SELECT 1`, template `postgresql@17-main` | **lulus** | `user: postgres` + `initgroups` (`ssl-cert`), auto-init cluster jika locale kosong |
| `mariadb-server` | `mariadb` | simple (`mariadbd`) | Socket `/run/mysqld/mysqld.sock` + `mariadb SELECT 1` | **lulus** | `user: mysql`, `runtime_directory: mysqld`, `limits: nofile/memlock` |
| `redis-server` | `redis-server`, `redis-server@` | simple (`--daemonize no`) | `redis-cli ping` → `PONG` | **lulus** | `user: redis`, `runtime_directory: redis (2755)` |
| `valkey-server` | `valkey-server` | simple (`--daemonize no`) | `valkey-cli ping` → `PONG` | **lulus** | `user: valkey`, `runtime_directory: valkey (2755)` |
| `memcached` | `memcached` | simple (wrapper) | TCP `:11211` + protokol `version` | **lulus** | Memakai `/usr/share/memcached/scripts/systemd-memcached-wrapper` |
| `etcd-server` | `etcd` | simple (foreground) | TCP `:2379` + HTTP `/health` (`true`) | **lulus** | `user: etcd`, `LimitNOFILE=65536` |
| `influxdb` | `influxdb` | simple (foreground) | TCP `:8086` + HTTP `/ping` (`204`) | **lulus** | `user: influxdb`, `environment_file: -/etc/default/influxdb` |
| `pgbouncer` | `pgbouncer` | simple (foreground) | TCP `:6432` | **lulus** | `user: postgres`, `runtime_directory: postgresql (2775)` |

## Antrian (4 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `rabbitmq-server` | `rabbitmq-server` | simple (foreground) | TCP `:5672` + `rabbitmqctl status` | **gagal** | `start` & `rabbitmqctl status` lulus, namun `restart`/boot Erlang VM sering timeout pada emulasi QEMU TCG tanpa KVM |
| `mosquitto` | `mosquitto` | simple (foreground) | TCP `:1883` | **lulus** | `runtime_directory: mosquitto`, `exec_reload: HUP` |
| `nats-server` | `nats-server` | simple (foreground) | TCP `:4222` | **lulus** | `user: nats`, `exec_stop: INT` |
| `beanstalkd` | `beanstalkd` | simple (foreground) | TCP `:11300` | **lulus** | `user: beanstalkd`, ekspansi `${BEANSTALKD_*}` dari `/etc/default/beanstalkd` |

## Jaringan (11 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `openssh-server` | `ssh` | simple (`sshd -D`) | TCP `:22` + banner `SSH-` | **lulus** | `exec_start_pre: sshd -t`, `runtime_directory: sshd` |
| `dnsmasq` | `dnsmasq` | simple (`-k`) | UDP/TCP `:53` | **lulus** | `exec_start_pre: dnsmasq --test`, `runtime_directory: dnsmasq` |
| `bind9` | `named` | simple (`-f`) | UDP `:53` + `rndc status` | **lulus** | `exec_reload: rndc reload`, `exec_stop: rndc stop` |
| `unbound` | `unbound` | simple (`-d -p`) | UDP `:53` | **lulus** | `exec_start_pre` (ignore_failure) memanggil `unbound-helper` |
| `kea-dhcp4-server` | `kea-dhcp4-server` | simple (foreground) | Proses `kea-dhcp4` | **lulus** | `runtime_directory: kea, lock/kea` |
| `chrony` | `chrony` | simple (`chronyd -d`) | Proses `chronyd` + `chronyc tracking` | **lulus** | `runtime_directory: chrony` |
| `avahi-daemon` | `avahi-daemon` | simple (`-s --no-rlimits`) | Socket `/run/avahi-daemon/socket` | **lulus** | `after: [dbus, networking]` |
| `openvpn` | `openvpn`, `openvpn@` | oneshot + template simple | Direktori `/run/openvpn` + template `%i` | **lulus** | Instance per konfigurasi dijalankan via `runitrs start openvpn@<nama>` |
| `tor` | `tor` | simple (`--RunAsDaemon 0`) | TCP `:9050` | **lulus** | `exec_start_pre: --verify-config`, `runtime_directory: tor (2755)` |
| `nftables` | `nftables` | oneshot (`remain_after_exit`) | `nft list ruleset` | **lulus** | `exec_reload: nft -f`, `exec_stop: nft flush ruleset` |
| `fail2ban` | `fail2ban` | simple (`-xf start`) | Socket `/run/fail2ban/fail2ban.sock` + `fail2ban-client ping` → `pong` | **lulus** | `exec_stop: fail2ban-client stop`, `exec_reload: fail2ban-client reload` |

## File & Media (8 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `samba` | `smbd`, `nmbd` | simple (`--foreground`) | TCP `:445` + kedua daemon aktif | **lulus** | Multi-service, `LimitNOFILE=16384` |
| `nfs-kernel-server` | `nfs-kernel-server` | oneshot (`remain_after_exit`) | `rpc.mountd` + kernel `nfsd` di `/proc/fs/nfsd` | **lulus** | Teruji di VM QEMU kernel Linux 6.12 |
| `vsftpd` | `vsftpd` | simple (foreground) | TCP `:21` | **lulus** | `runtime_directory: vsftpd/empty` |
| `proftpd-core` | `proftpd` | simple (`--nodaemon`) | TCP `:21` | **lulus** | `exec_start_pre: proftpd --configtest` |
| `rsync` | `rsync` | simple (`--daemon --no-detach`) | TCP `:873` | **lulus** | Membuat `/etc/rsyncd.conf` minimal read-only jika belum ada |
| `syncthing` | `syncthing`, `syncthing@` | simple + template (`user: %i`) | TCP `:8384` | **lulus** | Mendukung layanan default dan per-user `syncthing@<user>` |
| `transmission-daemon` | `transmission-daemon` | simple (`-f`) | TCP `:9091` | **lulus** | `user: debian-transmission` |
| `minidlna` | `minidlna` | simple (`-S`) | TCP `:8200` | **lulus** | `user: minidlna`, `runtime_directory: minidlna` |

## Mail (3 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `postfix` | `postfix` | simple (`postfix start-fg`) | TCP `:25` | **lulus** | `exec_start_pre: postfix check`, `exec_reload`, `exec_stop` |
| `dovecot-core` | `dovecot` | simple (`dovecot -F`) | Socket `/run/dovecot/master` | **lulus** | `exec_reload: doveadm reload`, `exec_stop: doveadm stop` |
| `exim4` | `exim4` | simple (`exim4 -bdf -q30m`) | TCP `:25` | **lulus** | `runtime_directory: exim4`, `exec_start_pre: update-exim4.conf` |

## Ops & Monitoring (11 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `docker.io` | `docker` | simple (`dockerd -H unix://...`) | Socket `/run/docker.sock` + `docker info` | **lulus** | Teruji di VM QEMU (mount `cgroup2` + `overlay`) |
| `containerd` | `containerd` | simple (foreground) | Socket `/run/containerd/containerd.sock` + `ctr version` | **lulus** | Teruji di VM QEMU (`RLIMIT_NOFILE` cap `1048576`) |
| `libvirt-daemon-system` | `libvirtd` | simple (foreground) | Socket `/run/libvirt/libvirt-sock` + `virsh version` | **lulus** | Teruji di VM QEMU dengan `dbus` aktif |
| `cron` | `cron` | simple (`cron -f`) | Proses `cron` | **lulus** | `environment_file: -/etc/default/cron` |
| `rsyslog` | `rsyslog` | simple (`rsyslogd -n -iNONE`) | Proses `rsyslogd` | **lulus** | `LimitNOFILE=16384` |
| `supervisor` | `supervisor` | simple (`supervisord -n`) | Socket `/run/supervisor.sock` + `supervisorctl status` | **lulus** | `exec_stop: supervisorctl shutdown` |
| `prometheus` | `prometheus` | simple (foreground) | TCP `:9090` + HTTP `/-/ready` | **lulus** | `user: prometheus`, `environment_file: -/etc/default/prometheus` |
| `prometheus-node-exporter` | `prometheus-node-exporter` | simple (foreground) | TCP `:9100` + HTTP `/metrics` | **lulus** | `user: prometheus` |
| `prometheus-postgres-exporter` | `prometheus-postgres-exporter` | simple (foreground) | TCP `:9187` + HTTP `/metrics` | **lulus** | `user: prometheus` |
| `zabbix-agent` | `zabbix-agent` | simple (`--foreground`) | TCP `:10050` | **lulus** | `user: zabbix`, `runtime_directory: zabbix` |
| `snmpd` | `snmpd` | simple (`-f`) | UDP `:161` | **lulus** | `runtime_directory: agentx` |

## Sistem (6 paket)

| Paket APT | Service `runitrs` | Mode | Verifikasi Fungsional | Status | Catatan |
| --- | --- | --- | --- | --- | --- |
| `cups` | `cups` | simple (`cupsd -f`) | Socket `/run/cups/cups.sock` / TCP `:631` | **lulus** | `runtime_directory: cups` |
| `clamav-daemon` | `clamav-daemon` | simple (`clamd --foreground=true`) | Socket `/run/clamav/clamd.ctl` | **gagal** | Gagal start pada instalasi baru karena `/var/lib/clamav` belum memiliki database virus (butuh `freshclam` terlebih dahulu) |
| `auditd` | `auditd` | simple (`auditd -f`) | Proses `auditd` + `augenrules --load` | **lulus** | Teruji di VM QEMU kernel Linux 6.12 |
| `acpid` | `acpid` | simple (`acpid -f`) | Socket `/run/acpid.socket` | **lulus** | Teruji di VM QEMU |
| `irqbalance` | `irqbalance` | simple (`--foreground`) | Proses `irqbalance` | **lulus** | Teruji di VM QEMU (`2 vCPU`, mensyaratkan >1 CPU) |
| `smartmontools` | `smartmontools` | simple (`smartd -n`) | Proses `smartd` | **lulus** | `environment_file: -/etc/default/smartmontools` |
