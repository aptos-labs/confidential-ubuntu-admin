# Confidential Ubuntu admin container

A digest-pinned Ubuntu image that gives operators SSH access to a confidential CVM and a helper for unlocking runtime-unlock encrypted volumes.

It contains:

- `openssh-server` with key-only root login
- `python3`
- `volume-manager`, which lists volumes waiting for a key (`list`) and sends the volume key to `/run/tinfoil/volumes/<name>/control.sock` (`unlock`, which initializes a blank volume first)
- `entrypoint.sh`, which installs the login keys from `SSH_AUTHORIZED_KEYS` and starts sshd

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
