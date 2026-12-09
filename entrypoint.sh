#!/bin/bash
# Serve SSH until the volume is unlocked, mount the system state kept on it, then start systemd.
set -euo pipefail

disk=/mnt/disk
socket=/run/tinfoil/volumes/workspace/control.sock
credentials=/run/admin

if [[ -z ${SSH_AUTHORIZED_KEYS:-} ]]; then
    echo "SSH_AUTHORIZED_KEYS must hold the operator public keys" >&2
    exit 1
fi

# Root's login authority comes from the spec on every boot, never from state kept on the volume.
install_root_keys() {
    install -d -m 0700 /root/.ssh
    printf '%s\n' "$SSH_AUTHORIZED_KEYS" > /root/.ssh/authorized_keys
    chmod 0600 /root/.ssh/authorized_keys
}
install_root_keys

install -d -m 0700 "$credentials"
if [[ -n ${SSH_HOST_KEY:-} ]]; then
    printf '%s' "$SSH_HOST_KEY" | base64 -d > "$credentials/ssh_host_ed25519_key"
    chmod 0600 "$credentials/ssh_host_ed25519_key"
else
    rm -f "$credentials/ssh_host_ed25519_key"
    ssh-keygen -q -t ed25519 -N '' -f "$credentials/ssh_host_ed25519_key"
fi
ssh-keygen -y -f "$credentials/ssh_host_ed25519_key" > "$credentials/ssh_host_ed25519_key.pub"
install -d -m 0755 /run/sshd

# Without a volume, or in recovery, the container is the plain SSH environment and keeps no state.
if ! mountpoint -q "$disk" || [[ ${ADMIN_RECOVERY:-} == 1 ]]; then
    exec /usr/sbin/sshd -D -e
fi

if [[ -S $socket ]]; then
    /usr/sbin/sshd -D -e &
    bootstrap=$!
    while [[ -S $socket ]]; do
        kill -0 "$bootstrap"
        sleep 0.2
    done
    kill "$bootstrap"
    wait "$bootstrap" || true
fi

# The locked volume is a read-only placeholder until the guest propagates the unlocked ext4.
for _ in $(seq 150); do
    findmnt -rn -M "$disk" -t ext4 -O rw > /dev/null && break
    sleep 0.2
done
findmnt -rn -M "$disk" -t ext4 -O rw > /dev/null || { echo "$disk is not unlocked" >&2; exit 1; }

/usr/local/libexec/system-prepare
# /root now comes from the volume, which may hold an older key file.
install_root_keys

# systemd mounts its own /run when none is mounted, which would hide the credentials.
staged=$(mktemp -d /dev/shm/admin.XXXXXX)
cp -a "$credentials/." "$staged"
mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs /run
install -d -m 0700 "$credentials"
cp -a "$staged/." "$credentials"
rm -rf "$staged"
# Leave device management with the CVM; the cgroup submount stays writable.
mount -o remount,bind,ro /sys
exec /sbin/init
