#!/bin/sh
set -eu

if [ -z "${SSH_AUTHORIZED_KEYS:-}" ]; then
    echo "SSH_AUTHORIZED_KEYS must hold the operator public keys" >&2
    exit 1
fi

install -d -m 0700 /root/.ssh
printf '%s\n' "$SSH_AUTHORIZED_KEYS" > /root/.ssh/authorized_keys
chmod 0600 /root/.ssh/authorized_keys

ssh-keygen -A
install -d -m 0755 /run/sshd
exec /usr/sbin/sshd -D -e
