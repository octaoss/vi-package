#!/bin/sh
# Inner test runner executed inside a Debian trixie no-systemd container or QEMU VM
# with runitrsd active.
# Usage: test-package-inner.sh <vi-package-dir> <pkg1> [pkg2 ...]
set -eu

VI_PKG_DIR="$1"
shift

export DEBIAN_FRONTEND=noninteractive
export VI_PACKAGE_DIR="$VI_PKG_DIR"
export RUNITRS_SERVICE_DIRS="/etc/runitrs/services"
export RUNITRS_SOCKET_PATH="/dev/shm/runitrs.sock"
export RUNITRS_LOG_DIR="/var/log/runitrs"

# shellcheck source=/dev/null
. "${VI_PKG_DIR}/tests/checks.sh"

mkdir -p /etc/runitrs/services /var/log/runitrs /var/lib/vi /dev/shm /run

# Ensure policy-rc.d blocks sysvinit postinst daemon starts
if [ ! -x /usr/sbin/policy-rc.d ]; then
    printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
    chmod 0755 /usr/sbin/policy-rc.d
fi

# Ensure dbus is running for services that require the system bus (e.g. avahi-daemon, libvirtd)
if [ ! -S /run/dbus/system_bus_socket ] && [ -x /usr/bin/dbus-daemon ]; then
    mkdir -p /run/dbus
    dbus-uuidgen --ensure=/var/lib/dbus/machine-id 2>/dev/null || true
    /usr/bin/dbus-daemon --system --fork 2>/dev/null || true
fi

# Start runitrsd if not already listening
if [ ! -S "$RUNITRS_SOCKET_PATH" ]; then
    rm -f "$RUNITRS_SOCKET_PATH"
    /usr/bin/runitrsd >/var/log/runitrs/runitrsd.log 2>&1 &
    RUNITRSD_PID=$!
    i=0
    while [ ! -S "$RUNITRS_SOCKET_PATH" ] && [ "$i" -lt 50 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    if [ ! -S "$RUNITRS_SOCKET_PATH" ]; then
        echo "FATAL: runitrsd failed to start" >&2
        cat /var/log/runitrs/runitrsd.log >&2 || true
        exit 1
    fi
fi

# Update apt lists once
apt-get update -qq

FAIL_COUNT=0
PASS_COUNT=0

test_one_package() {
    pkg="$1"
    echo ""
    echo "============================================================"
    echo "[TEST] Package: $pkg"
    echo "============================================================"

    # 1. Verify no systemd installed before test
    if dpkg -l systemd 2>/dev/null | grep -q '^ii'; then
        echo "RESULT|$pkg|FAIL|systemd is installed before test"
        return 1
    fi

    # 2. Install via `vi install -y --allow-setup`
    if ! vi install -y --allow-setup "$pkg"; then
        echo "RESULT|$pkg|FAIL|vi install failed"
        return 1
    fi

    # 3. Ensure systemd was not pulled in
    if dpkg -l systemd 2>/dev/null | grep -q '^ii'; then
        echo "RESULT|$pkg|FAIL|systemd was pulled in by $pkg"
        vi uninstall "$pkg" >/dev/null 2>&1 || true
        return 1
    fi

    # 4. Discover registered non-template services from vi state manifest
    manifest="/var/lib/vi/packages/${pkg}.json"
    if [ ! -f "$manifest" ]; then
        echo "RESULT|$pkg|FAIL|vi manifest not created at $manifest"
        vi uninstall "$pkg" >/dev/null 2>&1 || true
        return 1
    fi

    services=$(python3 -c "
import json, sys
m = json.load(open('$manifest'))
for s in m.get('services', []):
    name = s['service_name']
    if not name.endswith('@'):
        print(name)
")

    if [ -z "$services" ]; then
        echo "RESULT|$pkg|FAIL|no non-template services registered"
        vi uninstall "$pkg" >/dev/null 2>&1 || true
        return 1
    fi

    # 5. Start all services
    for svc in $services; do
        echo "[TEST] runitrs start $svc"
        if ! runitrs start "$svc"; then
            echo "[DEBUG] Log for $svc:"
            cat "/var/log/runitrs/process_${svc}.log" 2>/dev/null || true
            echo "RESULT|$pkg|FAIL|runitrs start $svc failed"
            for s2 in $services; do runitrs stop "$s2" || true; done
            vi uninstall "$pkg" || true
            return 1
        fi
        runitrs status "$svc" || true
    done

    # 6. Wait briefly (up to 10s) for functional check to pass
    check_ok=0
    i=0
    while [ "$i" -lt 20 ]; do
        if check_pkg "$pkg"; then
            check_ok=1
            break
        fi
        sleep 0.5
        i=$((i + 1))
    done

    if [ "$check_ok" -ne 1 ]; then
        echo "[DEBUG] Functional check failed for $pkg after start"
        for svc in $services; do
            echo "--- status $svc ---"
            runitrs status "$svc" || true
            echo "--- log $svc ---"
            tail -n 30 "/var/log/runitrs/process_${svc}.log" 2>/dev/null || true
        done
        echo "RESULT|$pkg|FAIL|functional check failed after start"
        for s2 in $services; do runitrs stop "$s2" >/dev/null 2>&1 || true; done
        vi uninstall "$pkg" >/dev/null 2>&1 || true
        return 1
    fi
    echo "[TEST] Functional check OK (after start)"

    # 7. Restart all services and re-verify
    for svc in $services; do
        echo "[TEST] runitrs restart $svc"
        if ! runitrs restart "$svc"; then
            echo "[DEBUG] Log for $svc:"
            tail -n 30 "/var/log/runitrs/process_${svc}.log" 2>/dev/null || true
            echo "RESULT|$pkg|FAIL|runitrs restart $svc failed"
            for s2 in $services; do runitrs stop "$s2" || true; done
            vi uninstall "$pkg" || true
            return 1
        fi
    done

    check_ok=0
    i=0
    while [ "$i" -lt 20 ]; do
        if check_pkg "$pkg"; then
            check_ok=1
            break
        fi
        sleep 0.5
        i=$((i + 1))
    done
    if [ "$check_ok" -ne 1 ]; then
        echo "RESULT|$pkg|FAIL|functional check failed after restart"
        for s2 in $services; do runitrs stop "$s2" >/dev/null 2>&1 || true; done
        vi uninstall "$pkg" >/dev/null 2>&1 || true
        return 1
    fi
    echo "[TEST] Functional check OK (after restart)"

    # 8. Stop all services
    for svc in $services; do
        echo "[TEST] runitrs stop $svc"
        runitrs stop "$svc" || true
    done

    # Special template test for postgresql: verify postgresql@<ver>-main works too
    if [ "$pkg" = "postgresql" ]; then
        pg_ver=$(ls -1 /etc/postgresql 2>/dev/null | sort -V | tail -n1 || true)
        if [ -n "$pg_ver" ]; then
            tpl_svc="postgresql@${pg_ver}-main"
            echo "[TEST] Template test: runitrs start $tpl_svc"
            if ! runitrs start "$tpl_svc"; then
                tail -n 30 "/var/log/runitrs/process_${tpl_svc}.log" 2>/dev/null || true
                echo "RESULT|$pkg|FAIL|template start $tpl_svc failed"
                runitrs stop "$tpl_svc" >/dev/null 2>&1 || true
                vi uninstall "$pkg" >/dev/null 2>&1 || true
                return 1
            fi
            if ! pg_isready -q; then
                echo "RESULT|$pkg|FAIL|pg_isready failed on template $tpl_svc"
                runitrs stop "$tpl_svc" >/dev/null 2>&1 || true
                vi uninstall "$pkg" >/dev/null 2>&1 || true
                return 1
            fi
            echo "[TEST] Template $tpl_svc OK, stopping..."
            runitrs stop "$tpl_svc" || true
        fi
    fi

    # 9. Verify no orphan processes remain
    sleep 0.5
    pat=$(orphan_pattern "$pkg")
    if [ -n "$pat" ]; then
        if pgrep -x "$pat" >/dev/null 2>&1; then
            echo "[DEBUG] Orphan process detected for $pkg (pattern=$pat):"
            ps -ef | grep "$pat" | grep -v grep || true
            echo "RESULT|$pkg|FAIL|orphan process remaining after stop ($pat)"
            vi uninstall "$pkg" >/dev/null 2>&1 || true
            return 1
        fi
    fi
    echo "[TEST] Zero orphan processes confirmed"

    # 10. Uninstall via `vi uninstall` and verify YAML removed
    echo "[TEST] vi uninstall $pkg"
    if ! vi uninstall "$pkg"; then
        echo "RESULT|$pkg|FAIL|vi uninstall failed"
        return 1
    fi

    for svc in $services; do
        if [ -f "/etc/runitrs/services/${svc}.yaml" ]; then
            echo "RESULT|$pkg|FAIL|stale service file /etc/runitrs/services/${svc}.yaml after uninstall"
            return 1
        fi
    done

    echo "RESULT|$pkg|PASS|install+start+check+restart+stop+no-orphans+uninstall"
    return 0
}

for pkg in "$@"; do
    if test_one_package "$pkg"; then
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
done

echo ""
echo "============================================================"
echo "SUMMARY: PASS=$PASS_COUNT FAIL=$FAIL_COUNT TOTAL=$((PASS_COUNT + FAIL_COUNT))"
echo "============================================================"

if [ "$FAIL_COUNT" -ne 0 ]; then
    exit 1
fi
exit 0
