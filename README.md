# Confidential Ubuntu admin container

A digest-pinned Ubuntu image that gives operators SSH access to a confidential CVM and a helper for unlocking runtime-unlock encrypted volumes.

It contains:

- `openssh-server` with key-only root login
- `python3`
- `volume-manager`, which sends the volume key to `/run/tinfoil/volumes/<name>/control.sock` (`unlock`, which initializes a blank volume first)
- `entrypoint.sh`, which installs the login keys from `SSH_AUTHORIZED_KEYS` and starts sshd

## Build

The base image is pinned by digest, which cvmctl requires for production:

```sh
docker build -t confidential-ubuntu-admin .
```

To publish to `ghcr.io/aptos-labs/confidential-ubuntu-admin`, run the **Build image** workflow from the Actions tab with a tag. The run summary shows the `@sha256:` digest to pin in the CVM spec. The first push creates a private package; make it public in the package settings so the CVM can pull it.

## Runtime configuration

Set `SSH_AUTHORIZED_KEYS` to the operator public keys. The container refuses to start without it. In the CVM spec, read it from external env (`env: [SSH_AUTHORIZED_KEYS]`) and mount the volume's socket directory as the admin container requires.

Set `SSH_HOST_KEY` to a base64-encoded ed25519 private key so the host key stays the same across restarts. Generate it once and keep it with the deployment config:

```sh
ssh-keygen -t ed25519 -N '' -f host_key
base64 -w0 host_key
```

Clients add the public key to `known_hosts` once. Without `SSH_HOST_KEY`, the container generates a new host key on every start, and clients will see a host-key warning after each restart. The key is not attested; it is only as trusted as the channel the operator uses to deliver it.

## Unlocking a volume

Pipe the key on stdin so it never appears in argv or on disk:

```sh
ssh -p 2222 root@127.0.0.1 'volume-manager unlock workspace' < volume.key
```

A blank volume is initialized on first use and an existing one is unlocked, as the guest does for `key-secret` volumes at boot. Formatting a large volume can take minutes. The reply is `ok`, `rejected`, or `failed`. Unlock again after every enclave boot.
