# Confidential Ubuntu admin container

A digest-pinned Ubuntu image that gives operators SSH access to a confidential CVM and a helper for unlocking runtime-unlock encrypted volumes. With an encrypted volume named `workspace` mounted at `/mnt/disk`, it runs as a persistent Ubuntu system under systemd.

It contains:

- `openssh-server` with key-only root login, `sudo`, and systemd
- `python3`
- `volume-manager`, which lists volumes waiting for a key (`list`) and sends the volume key to `/run/tinfoil/volumes/<name>/control.sock` (`unlock`, which initializes a blank volume first)
- `entrypoint.sh`, which installs the login keys from `SSH_AUTHORIZED_KEYS`, serves SSH until the volume is unlocked, and then starts systemd
- `system-prepare`, which mounts the system state kept on the volume

## Build

The base image is pinned by digest, which cvmctl requires for production:

```sh
docker build -t confidential-ubuntu-admin .
```

To publish to `ghcr.io/aptos-labs/confidential-ubuntu-admin`, run the **Build image** workflow from the Actions tab with a tag. The run summary shows the `@sha256:` digest to pin in the CVM spec. The first push creates a private package; make it public in the package settings so the CVM can pull it.

## Runtime configuration

`SSH_AUTHORIZED_KEYS` holds the operator public keys. The container refuses to start without it.

`SSH_HOST_KEY` is a base64-encoded ed25519 private key that keeps the host key the same across restarts. Generate it once:

```sh
ssh-keygen -t ed25519 -N '' -f host_key
base64 -w0 host_key
```

In the CVM spec, `env` entries read from `external.env` and `secrets` entries read from `external.secrets`, so the host key belongs under secrets:

```yaml
runtime:
  containers:
    - name: ubuntu-admin
      image: ghcr.io/aptos-labs/confidential-ubuntu-admin@sha256:<digest>
      cvm_admin: true
      ports: ["22:22"]
      env: [SSH_AUTHORIZED_KEYS]
      secrets: [SSH_HOST_KEY]
external:
  env: {SSH_AUTHORIZED_KEYS: "ssh-ed25519 AAAA..."}
  secrets: {SSH_HOST_KEY: "<base64 private key>"}
```

Mount the volume as the admin container requires so `control.sock` is reachable. If the spec sets `keyserver-url`, the guest refuses host-supplied secrets and takes `SSH_HOST_KEY` from the keyserver instead.

Clients add the public key (`host_key.pub`) to `known_hosts` once. Without `SSH_HOST_KEY`, the container generates a new host key on every start, and clients will see a host-key warning after each restart. The key is not attested; the host operator holds it, so it is only as trusted as the operator.

## Unlocking a volume

To see which volumes are waiting for a key:

```sh
ssh -p 2222 root@127.0.0.1 volume-manager list
```

Run unlock from a terminal and it prompts for the key without echoing it:

```sh
ssh -t -p 2222 root@127.0.0.1 volume-manager unlock workspace
```

The prompt asks for the key twice, so a typo cannot become the key of a new volume. For scripts, pipe the key on stdin instead, so it never appears in argv or on disk:

```sh
ssh -p 2222 root@127.0.0.1 'volume-manager unlock workspace' < volume.key
```

The key is any bytes, at least 16 long. A blank volume is initialized on first use and an existing one is unlocked, as the guest does for `key-secret` volumes at boot, and the command says which happened. Formatting a large volume can take minutes. Unlock again after every enclave boot. Keep the key: the data cannot be recovered without it.

## Persistent system

The CVM keeps container filesystems in memory, so installed packages and edits are lost when the CVM restarts. When the `workspace` volume is mounted at `/mnt/disk`, the container keeps them on the volume:

1. Until the volume is unlocked, sshd serves only `volume-manager`. Unlock as above, then reconnect.
2. `/usr`, `/etc`, `/var`, and `/opt` become overlays whose writable layers live in `/mnt/disk/system/overlay/<image>`. `/root`, `/home`, and `/tmp` come from `/mnt/disk/system`, and `/workspace` from `/mnt/disk/workspace`. `/run` stays in memory.
3. systemd starts as PID 1, so `apt`, `systemctl enable`, `useradd`, and `reboot` work as on a VM. `reboot` restarts the container without unlocking again.

Root's login keys come from the spec on every boot: `/root/.ssh/authorized_keys` is rewritten at each start, so the spec stays the authority for root. The host key also comes from the spec on every boot and is never kept on the volume.

Other users log in with their own `~/.ssh/authorized_keys`, which lives under `/home` on the persistent volume and survives restarts. Create the account, then install the key:

```sh
useradd -m -s /bin/bash alice
install -d -m 0700 -o alice -g alice /home/alice/.ssh
printf '%s\n' 'ssh-ed25519 AAAA...' > /home/alice/.ssh/authorized_keys
chown alice:alice /home/alice/.ssh/authorized_keys && chmod 0600 /home/alice/.ssh/authorized_keys
```

Accounts have locked passwords, so logins are key-only. New users have no sudo by default. Adding a user to `sudo` gives them root, so grant it only to operators.

```yaml
runtime:
  volumes:
    - name: workspace
      size: 64GiB
      exec: true
  containers:
    - name: ubuntu-admin
      image: ghcr.io/aptos-labs/confidential-ubuntu-admin@sha256:<digest>
      cvm_admin: true
      restart: always
      stop_signal: SIGRTMIN+3
      stop_timeout: 120
      ports: ["22:22"]
      env: [SSH_AUTHORIZED_KEYS, ADMIN_RECOVERY]
      secrets: [SSH_HOST_KEY]
      persistent_volumes: ["workspace:/mnt/disk"]
```

The overlay directory is keyed by the image's package list. A new image starts from clean `/usr`, `/etc`, `/var`, and `/opt` layers and leaves the old ones in place; `/root`, `/home`, and `/workspace` carry over. Users and packages added under the old image must be recreated.

Keep `ADMIN_RECOVERY: "0"` in `external.env` normally, and set it to `"1"` to boot plain sshd with the volume mounted but nothing overlaid. From there the state under `/mnt/disk/system` can be repaired, or an overlay directory removed to reset it.
