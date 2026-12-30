#!/usr/bin/env bash
# End-to-end verification harness for vi-package on Debian trixie without systemd.
# Supports both Docker (debian:trixie) and QEMU (VIYOs install-disk.qcow2 -snapshot).
#
# Usage:
#   ./scripts/test-packages.sh [--backend auto|docker|qemu] <pkg1> [pkg2 ...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VI_PKG_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_ROOT="$(cd "${VI_PKG_ROOT}/.." && pwd)"
VIYOS_ROOT="${VIYOS_ROOT:-${WORKSPACE_ROOT}/VIYOs}"

BACKEND="auto"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --backend)
            BACKEND="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [--backend auto|docker|qemu] <pkg1> [pkg2 ...]"
            exit 0
            ;;
        *)
            break
            ;;
    esac
done

if [[ $# -eq 0 ]]; then
    echo "Error: specify at least one APT package name to test." >&2
    exit 1
fi

PACKAGES=("$@")

RUNITRS_BIN="${VIYOS_ROOT}/runit-rs/target/release/runitrs"
RUNITRSD_BIN="${VIYOS_ROOT}/runit-rs/target/release/runitrsd"
VI_BIN="${VIYOS_ROOT}/sysvi/target/release/vi"

if [[ ! -x "$RUNITRS_BIN" || ! -x "$RUNITRSD_BIN" || ! -x "$VI_BIN" ]]; then
    echo "[INFO] Building release binaries for runit-rs and sysvi..."
    cargo build --release --manifest-path "${VIYOS_ROOT}/runit-rs/Cargo.toml"
    cargo build --release --manifest-path "${VIYOS_ROOT}/sysvi/Cargo.toml"
fi

# Always validate manifests before launching container/VM
echo "[INFO] Validating vi-package manifests..."
"$VI_BIN" validate "${VI_PKG_ROOT}/packages"

if [[ "$BACKEND" == "auto" ]]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        BACKEND="docker"
    elif command -v qemu-system-x86_64 >/dev/null 2>&1 && [[ -f "${VIYOS_ROOT}/work/install-disk.qcow2" ]]; then
        BACKEND="qemu"
    else
        echo "Error: neither Docker nor QEMU + VIYOs/work/install-disk.qcow2 is available." >&2
        exit 1
    fi
fi

echo "[INFO] Using test backend: $BACKEND"
echo "[INFO] Packages to test (${#PACKAGES[@]}): ${PACKAGES[*]}"

run_docker() {
    docker run --rm \
        -v "${VI_PKG_ROOT}:/mnt/vi-package:ro" \
        -v "${RUNITRS_BIN}:/usr/bin/runitrs:ro" \
        -v "${RUNITRSD_BIN}:/usr/bin/runitrsd:ro" \
        -v "${VI_BIN}:/usr/bin/vi:ro" \
        -v "${VIYOS_ROOT}/rootfs-overlay/etc/apt/preferences.d/no-systemd:/etc/apt/preferences.d/no-systemd:ro" \
        -v "${VIYOS_ROOT}/rootfs-overlay/usr/sbin/policy-rc.d:/usr/sbin/policy-rc.d:ro" \
        debian:trixie \
        /bin/sh -eu -c '
            apt-get update -qq
            apt-get install -y --no-install-recommends ca-certificates curl iproute2 procps python3 >/dev/null
            exec /mnt/vi-package/scripts/test-package-inner.sh /mnt/vi-package "$@"
        ' -- "${PACKAGES[@]}"
}

run_qemu() {
    local vmlinuz initrd img apt_cache
    vmlinuz="$(ls -1 "${VIYOS_ROOT}"/work/rootfs/boot/vmlinuz-* | sort -V | tail -n1)"
    initrd="$(ls -1 "${VIYOS_ROOT}"/work/rootfs/boot/initrd.img-* | sort -V | tail -n1)"
    img="${VIYOS_ROOT}/work/install-disk.qcow2"
    apt_cache="${VI_PKG_APT_CACHE:-/tmp/vi-package-apt-cache}"
    mkdir -p "$apt_cache"

    local kvm_flag=""
    if [[ -r /dev/kvm && -w /dev/kvm ]]; then
        kvm_flag="1"
    fi

    python3 - "$vmlinuz" "$initrd" "$img" "$WORKSPACE_ROOT" "$apt_cache" "$kvm_flag" "${PACKAGES[@]}" <<'PYEOF'
import os, select, shlex, subprocess, sys, time

vmlinuz, initrd, img, ws_root, apt_cache, kvm_flag = sys.argv[1:7]
packages = sys.argv[7:]

smp = os.environ.get("QEMU_SMP", "2")
extra_append = "noapic" if smp == "1" else ""
cmd = [
    "qemu-system-x86_64",
    "-m", os.environ.get("QEMU_RAM", "2048"),
    "-smp", smp,
    "-snapshot",
    "-kernel", vmlinuz,
    "-initrd", initrd,
    "-drive", f"file={img},format=qcow2,if=virtio,cache=writeback",
    "-netdev", "user,id=net0",
    "-device", "virtio-net-pci,netdev=net0",
    "-virtfs", f"local,id=fs0,path={ws_root},security_model=none,mount_tag=hostcode",
    "-append", f"root=/dev/vda1 rw console=ttyS0,115200 {extra_append} init=/bin/sh",
    "-nographic", "-monitor", "none",
]
if kvm_flag == "1":
    cmd[1:1] = ["-enable-kvm", "-cpu", "host"]

p = None
boot_buf = b""
for attempt in range(1, 4):
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    t0 = time.time()
    boot_buf = b""
    booted = False
    while time.time() - t0 < 60:
        r, _, _ = select.select([p.stdout], [], [], 0.5)
        if r:
            chunk = os.read(p.stdout.fileno(), 4096)
            if not chunk:
                break
            boot_buf += chunk
            if b"Kernel panic" in boot_buf:
                break
            if b"# " in boot_buf[-80:]:
                booted = True
                break
    if booted:
        break
    p.kill()
    p.wait()
    sys.stderr.write(f"[WARN] QEMU boot attempt {attempt} failed, retrying...\n")
else:
    sys.stderr.write("ERROR: QEMU VM did not reach shell prompt after 3 attempts\n")
    sys.stderr.write(boot_buf.decode("utf-8", errors="replace")[-1500:])
    sys.exit(1)

pkg_args = " ".join(shlex.quote(x) for x in packages)
guest_cmd = (
    "export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; "
    "mount -t proc proc /proc 2>/dev/null || true; "
    "mount -t sysfs sysfs /sys 2>/dev/null || true; "
    "mount -t devtmpfs devtmpfs /dev 2>/dev/null || true; "
    "mkdir -p /dev/pts /dev/shm /run /run/lock /tmp /mnt/host /mnt/aptcache /var/cache/apt/archives/partial; "
    "mount -t devpts devpts /dev/pts 2>/dev/null || true; "
    "mount -t tmpfs -o mode=1777 tmpfs /dev/shm 2>/dev/null || true; "
    "mount -t tmpfs -o mode=0755 tmpfs /run 2>/dev/null || true; "
    "mkdir -p /run/lock && chmod 1777 /run/lock; "
    "hostname viyos 2>/dev/null || true; "
    "grep -q ' viyos' /etc/hosts 2>/dev/null || echo '127.0.1.1 viyos' >> /etc/hosts; "
    "mount -t tmpfs -o mode=1777 tmpfs /tmp 2>/dev/null || true; "
    "modprobe 9p 2>/dev/null || true; modprobe 9pnet_virtio 2>/dev/null || true; "
    "mount -t 9p -o trans=virtio,version=9p2000.L,ro hostcode /mnt/host; "
    "ip link set lo up; "
    "for iface in /sys/class/net/e*; do "
    "  [ -e \"$iface\" ] || continue; dev=$(basename \"$iface\"); "
    "  ip link set \"$dev\" up; "
    "  ip addr add 10.0.2.15/24 dev \"$dev\" 2>/dev/null || true; "
    "  ip route add default via 10.0.2.2 2>/dev/null || true; "
    "done; "
    "echo 'nameserver 10.0.2.3' > /etc/resolv.conf; "
    "cp /mnt/host/VIYOs/runit-rs/target/release/runitrs /usr/bin/runitrs; "
    "cp /mnt/host/VIYOs/runit-rs/target/release/runitrsd /usr/bin/runitrsd; "
    "cp /mnt/host/VIYOs/sysvi/target/release/vi /usr/bin/vi; "
    "cp /mnt/host/VIYOs/rootfs-overlay/usr/sbin/policy-rc.d /usr/sbin/policy-rc.d; "
    "chmod 0755 /usr/bin/runitrs /usr/bin/runitrsd /usr/bin/vi /usr/sbin/policy-rc.d; "
    "rm -rf /etc/runitrs/services/*; "
    "mkdir -p /var/log/runitrs /var/lib/vi; "
    f"sh /mnt/host/vi-package/scripts/test-package-inner.sh /mnt/host/vi-package {pkg_args}; "
    "rc=$?; echo \"__GUEST_RC_${rc}__\"\n"
)

p.stdin.write(guest_cmd.encode())
p.stdin.flush()

timeout = int(os.environ.get("QEMU_TEST_TIMEOUT", str(max(180, 90 * len(packages)))))
stall_timeout = int(os.environ.get("QEMU_STALL_TIMEOUT", "180"))
t1 = time.time()
last_io = t1
out = ""
guest_rc = 1
marker_seen = False
while time.time() - t1 < timeout:
    if time.time() - last_io > stall_timeout:
        sys.stderr.write(f"\nERROR: QEMU guest stalled with no output for {stall_timeout}s\n")
        break
    r, _, _ = select.select([p.stdout], [], [], 1.0)
    if r:
        chunk = os.read(p.stdout.fileno(), 4096)
        if not chunk:
            break
        last_io = time.time()
        text = chunk.decode("utf-8", errors="replace")
        sys.stdout.write(text)
        sys.stdout.flush()
        out += text
        for line in out.splitlines():
            s = line.strip()
            if s.startswith("__GUEST_RC_") and s.endswith("__") and "${rc}" not in s:
                try:
                    guest_rc = int(s[len("__GUEST_RC_"):-2])
                    marker_seen = True
                except ValueError:
                    pass
        if marker_seen:
            break

p.terminate()
try:
    p.wait(timeout=5)
except Exception:
    p.kill()

if not marker_seen:
    sys.stderr.write(f"\nERROR: QEMU test timed out after {timeout}s\n")
    sys.exit(1)

sys.exit(guest_rc)
PYEOF
}

case "$BACKEND" in
    docker) run_docker ;;
    qemu)   run_qemu ;;
    *)
        echo "Error: unknown backend '$BACKEND' (use auto, docker, or qemu)" >&2
        exit 1
        ;;
esac
