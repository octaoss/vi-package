#!/bin/sh
# Per-package functional verification checks and orphan-process patterns
# Sourced by scripts/test-package-inner.sh

check_tcp_port() {
    host="$1"
    port="$2"
    if command -v ss >/dev/null 2>&1; then
        ss -tlnH "sport = :$port" | grep -q . && return 0
    fi
    if command -v python3 >/dev/null 2>&1; then
        python3 -c "import socket; s=socket.create_connection(('$host',$port), 3); s.close()" 2>/dev/null && return 0
    fi
    if command -v nc >/dev/null 2>&1; then
        nc -z "$host" "$port" 2>/dev/null && return 0
    fi
    return 1
}

check_udp_port() {
    port="$1"
    ss -ulnH "sport = :$port" | grep -q .
}

check_unix_socket() {
    [ -S "$1" ]
}

check_http() {
    url="$1"
    curl -fsS --max-time 5 "$url" >/dev/null 2>&1 || curl -sS --max-time 5 -o /dev/null -w "%{http_code}" "$url" | grep -qE '^[234]'
}

# Functional check for each package (returns 0 on success)
check_pkg() {
    pkg="$1"
    case "$pkg" in
        # --- Web ---
        nginx)
            check_tcp_port 127.0.0.1 80 && check_http http://127.0.0.1/
            ;;
        apache2)
            check_tcp_port 127.0.0.1 80 && check_http http://127.0.0.1/
            ;;
        caddy)
            check_tcp_port 127.0.0.1 80 && check_http http://127.0.0.1/
            ;;
        lighttpd)
            check_tcp_port 127.0.0.1 80 && check_http http://127.0.0.1/
            ;;
        haproxy)
            pgrep -x haproxy >/dev/null 2>&1
            ;;
        varnish)
            check_tcp_port 127.0.0.1 6081 && varnishadm ping >/dev/null 2>&1
            ;;
        squid)
            check_tcp_port 127.0.0.1 3128
            ;;
        php8.4-fpm)
            check_unix_socket /run/php/php8.4-fpm.sock
            ;;
        tomcat11)
            check_tcp_port 127.0.0.1 8080 && check_http http://127.0.0.1:8080/
            ;;
        # --- Database / Cache ---
        postgresql)
            pg_isready -q && su - postgres -c "psql -tAc 'SELECT 1;'" | grep -qx '1'
            ;;
        mariadb-server)
            check_unix_socket /run/mysqld/mysqld.sock && mariadb -Nse "SELECT 1;" | grep -qx '1'
            ;;
        redis-server)
            redis-cli ping | grep -qx 'PONG'
            ;;
        valkey-server)
            valkey-cli ping | grep -qx 'PONG'
            ;;
        memcached)
            check_tcp_port 127.0.0.1 11211 && printf 'stats\r\nquit\r\n' | python3 -c "import socket,sys; s=socket.create_connection(('127.0.0.1',11211),3); s.sendall(b'version\r\n'); d=s.recv(128); s.close(); sys.exit(0 if b'VERSION' in d else 1)"
            ;;
        etcd-server)
            check_tcp_port 127.0.0.1 2379 && curl -fsS --max-time 5 http://127.0.0.1:2379/health | grep -q '"health":"true"'
            ;;
        influxdb)
            check_tcp_port 127.0.0.1 8086 && curl -fsS http://127.0.0.1:8086/ping -i | grep -q '204'
            ;;
        pgbouncer)
            check_tcp_port 127.0.0.1 6432
            ;;
        # --- Queues ---
        rabbitmq-server)
            check_tcp_port 127.0.0.1 5672 && rabbitmqctl status >/dev/null 2>&1
            ;;
        mosquitto)
            check_tcp_port 127.0.0.1 1883
            ;;
        nats-server)
            check_tcp_port 127.0.0.1 4222
            ;;
        beanstalkd)
            check_tcp_port 127.0.0.1 11300
            ;;
        # --- Networking ---
        openssh-server)
            check_tcp_port 127.0.0.1 22 && python3 -c "import socket,sys; s=socket.create_connection(('127.0.0.1',22),3); b=s.recv(64); s.close(); sys.exit(0 if b.startswith(b'SSH-') else 1)"
            ;;
        dnsmasq)
            check_udp_port 53 || check_tcp_port 127.0.0.1 53
            ;;
        bind9)
            check_udp_port 53 && rndc status >/dev/null 2>&1
            ;;
        unbound)
            check_udp_port 53 && unbound-control status >/dev/null 2>&1 || check_udp_port 53
            ;;
        kea-dhcp4-server)
            pgrep -x kea-dhcp4 >/dev/null 2>&1
            ;;
        chrony)
            pgrep -x chronyd >/dev/null 2>&1 && chronyc tracking >/dev/null 2>&1 || pgrep -x chronyd >/dev/null 2>&1
            ;;
        avahi-daemon)
            check_unix_socket /run/avahi-daemon/socket
            ;;
        openvpn)
            [ -d /run/openvpn ]
            ;;
        tor)
            check_tcp_port 127.0.0.1 9050
            ;;
        nftables)
            nft list ruleset >/dev/null 2>&1
            ;;
        fail2ban)
            check_unix_socket /run/fail2ban/fail2ban.sock && fail2ban-client ping | grep -q 'pong'
            ;;
        # --- File / Media ---
        samba)
            check_tcp_port 127.0.0.1 445
            ;;
        nfs-kernel-server)
            pgrep -x rpc.mountd >/dev/null 2>&1 || ss -tlnH "sport = :2049" | grep -q .
            ;;
        vsftpd)
            check_tcp_port 127.0.0.1 21
            ;;
        proftpd-core)
            check_tcp_port 127.0.0.1 21
            ;;
        rsync)
            check_tcp_port 127.0.0.1 873
            ;;
        syncthing)
            check_tcp_port 127.0.0.1 8384
            ;;
        transmission-daemon)
            check_tcp_port 127.0.0.1 9091
            ;;
        minidlna)
            check_tcp_port 127.0.0.1 8200
            ;;
        # --- Mail ---
        postfix)
            check_tcp_port 127.0.0.1 25
            ;;
        dovecot-core)
            check_unix_socket /run/dovecot/master || pgrep -x dovecot >/dev/null 2>&1
            ;;
        exim4)
            check_tcp_port 127.0.0.1 25
            ;;
        # --- Ops ---
        docker.io)
            check_unix_socket /run/docker.sock && docker info >/dev/null 2>&1
            ;;
        containerd)
            check_unix_socket /run/containerd/containerd.sock && ctr version >/dev/null 2>&1
            ;;
        libvirt-daemon-system)
            check_unix_socket /run/libvirt/libvirt-sock && virsh version >/dev/null 2>&1
            ;;
        cron)
            pgrep -x cron >/dev/null 2>&1
            ;;
        rsyslog)
            pgrep -x rsyslogd >/dev/null 2>&1
            ;;
        supervisor)
            check_unix_socket /run/supervisor.sock && supervisorctl status >/dev/null 2>&1
            ;;
        prometheus)
            check_tcp_port 127.0.0.1 9090 && check_http http://127.0.0.1:9090/-/ready
            ;;
        prometheus-node-exporter)
            check_tcp_port 127.0.0.1 9100 && check_http http://127.0.0.1:9100/metrics
            ;;
        prometheus-postgres-exporter)
            check_tcp_port 127.0.0.1 9187 && check_http http://127.0.0.1:9187/metrics
            ;;
        zabbix-agent)
            check_tcp_port 127.0.0.1 10050
            ;;
        snmpd)
            check_udp_port 161
            ;;
        # --- System ---
        cups)
            check_tcp_port 127.0.0.1 631 || check_unix_socket /run/cups/cups.sock
            ;;
        clamav-daemon)
            check_unix_socket /run/clamav/clamd.ctl
            ;;
        auditd)
            pgrep -x auditd >/dev/null 2>&1
            ;;
        acpid)
            check_unix_socket /run/acpid.socket
            ;;
        irqbalance)
            pgrep -x irqbalance >/dev/null 2>&1
            ;;
        smartmontools)
            pgrep -x smartd >/dev/null 2>&1
            ;;
        # --- Additional replacements if any package is blocked by systemd ---
        dropbear)
            check_tcp_port 127.0.0.1 22
            ;;
        tinyproxy)
            check_tcp_port 127.0.0.1 8888
            ;;
        privoxy)
            check_tcp_port 127.0.0.1 8118
            ;;
        openntpd)
            pgrep -x ntpd >/dev/null 2>&1
            ;;
        lldpd)
            pgrep -x lldpd >/dev/null 2>&1
            ;;
        collectd)
            pgrep -x collectd >/dev/null 2>&1
            ;;
        vnstat)
            pgrep -x vnstatd >/dev/null 2>&1
            ;;
        haveged)
            pgrep -x haveged >/dev/null 2>&1
            ;;
        watchdog)
            pgrep -x watchdog >/dev/null 2>&1
            ;;
        *)
            return 0
            ;;
    esac
}

# Process name pattern to verify zero orphan processes remain after `runitrs stop`
orphan_pattern() {
    pkg="$1"
    case "$pkg" in
        nginx) echo "nginx" ;;
        apache2) echo "apache2" ;;
        caddy) echo "caddy" ;;
        lighttpd) echo "lighttpd" ;;
        haproxy) echo "haproxy" ;;
        varnish) echo "varnishd" ;;
        squid) echo "squid" ;;
        php8.4-fpm) echo "php-fpm8.4" ;;
        tomcat11) echo "java" ;;
        postgresql) echo "postgres" ;;
        mariadb-server) echo "mariadbd" ;;
        redis-server) echo "redis-server" ;;
        valkey-server) echo "valkey-server" ;;
        memcached) echo "memcached" ;;
        etcd-server) echo "etcd" ;;
        influxdb) echo "influxd" ;;
        pgbouncer) echo "pgbouncer" ;;
        rabbitmq-server) echo "beam.smp" ;;
        mosquitto) echo "mosquitto" ;;
        nats-server) echo "nats-server" ;;
        beanstalkd) echo "beanstalkd" ;;
        openssh-server) echo "sshd" ;;
        dnsmasq) echo "dnsmasq" ;;
        bind9) echo "named" ;;
        unbound) echo "unbound" ;;
        kea-dhcp4-server) echo "kea-dhcp4" ;;
        chrony) echo "chronyd" ;;
        avahi-daemon) echo "avahi-daemon" ;;
        openvpn) echo "openvpn" ;;
        tor) echo "tor" ;;
        nftables) echo "" ;;
        fail2ban) echo "fail2ban-server" ;;
        samba) echo "smbd" ;;
        nfs-kernel-server) echo "rpc.mountd" ;;
        vsftpd) echo "vsftpd" ;;
        proftpd-core) echo "proftpd" ;;
        rsync) echo "rsync" ;;
        syncthing) echo "syncthing" ;;
        transmission-daemon) echo "transmission-da" ;;
        minidlna) echo "minidlnad" ;;
        postfix) echo "master" ;;
        dovecot-core) echo "dovecot" ;;
        exim4) echo "exim4" ;;
        docker.io) echo "dockerd" ;;
        containerd) echo "containerd" ;;
        libvirt-daemon-system) echo "libvirtd" ;;
        cron) echo "cron" ;;
        rsyslog) echo "rsyslogd" ;;
        supervisor) echo "supervisord" ;;
        prometheus) echo "prometheus" ;;
        prometheus-node-exporter) echo "prometheus-node" ;;
        prometheus-postgres-exporter) echo "prometheus-post" ;;
        zabbix-agent) echo "zabbix_agentd" ;;
        snmpd) echo "snmpd" ;;
        cups) echo "cupsd" ;;
        clamav-daemon) echo "clamd" ;;
        auditd) echo "auditd" ;;
        acpid) echo "acpid" ;;
        irqbalance) echo "irqbalance" ;;
        smartmontools) echo "smartd" ;;
        dropbear) echo "dropbear" ;;
        tinyproxy) echo "tinyproxy" ;;
        privoxy) echo "privoxy" ;;
        openntpd) echo "ntpd" ;;
        lldpd) echo "lldpd" ;;
        collectd) echo "collectd" ;;
        vnstat) echo "vnstatd" ;;
        haveged) echo "haveged" ;;
        watchdog) echo "watchdog" ;;
        *) echo "" ;;
    esac
}
