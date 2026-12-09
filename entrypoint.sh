#!/bin/sh
set -eu

if [ -z "${SSH_AUTHORIZED_KEYS:-}" ]; then
    echo "SSH_AUTHORIZED_KEYS must hold the operator public keys" >&2
    exit 1
fi

install -d -m 0700 /root/.ssh
printf '%s\n' "$SSH_AUTHORIZED_KEYS" > /root/.ssh/authorized_keys
chmod 0600 /root/.ssh/authorized_keys

if [ -n "${SSH_HOST_KEY:-}" ]; then
    printf '%s' "$SSH_HOST_KEY" | base64 -d > /etc/ssh/ssh_host_ed25519_key
    chmod 0600 /etc/ssh/ssh_host_ed25519_key
    ssh-keygen -y -f /etc/ssh/ssh_host_ed25519_key > /etc/ssh/ssh_host_ed25519_key.pub
else
    ssh-keygen -A
fi

install -d -m 0755 /run/sshd
exec /usr/sbin/sshd -D -e
