FROM ubuntu@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

ENV container=docker

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus libpam-systemd openssh-server python3 sudo ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/ssh/ssh_host_* /usr/sbin/policy-rc.d \
    && mkdir -p /mnt/disk /workspace

COPY sshd_admin.conf /etc/ssh/sshd_config.d/admin.conf
COPY volume-manager /usr/local/bin/volume-manager
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY system-prepare /usr/local/libexec/system-prepare
RUN chmod 0755 /usr/local/bin/volume-manager /usr/local/bin/entrypoint.sh /usr/local/libexec/system-prepare \
    && systemctl disable ssh.socket \
    && systemctl enable ssh.service \
    && systemctl mask systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
      systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service \
      systemd-resolved.service systemd-timesyncd.service console-getty.service getty.target \
    && systemctl set-default multi-user.target \
    && rm -f /etc/machine-id /var/lib/dbus/machine-id \
    && touch /etc/machine-id

EXPOSE 22
STOPSIGNAL SIGRTMIN+3
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
