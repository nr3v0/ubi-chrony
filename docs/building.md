# Building the image

## Prerequisites

- **A subscribed RHEL host** with Podman. chrony is **not** in the UBI repositories: it ships
  only in RHEL 10 BaseOS (`rhel-10-for-<arch>-baseos-rpms`). Podman on a registered RHEL host
  passes the entitlement into the build container (subscription-manager "container mode"), so
  the builder stage can reach that repository. On an unsubscribed host the `dnf download`
  step fails with `No match for argument: chrony`.
- Network access to `registry.access.redhat.com` and `cdn.redhat.com`.

```sh
podman build --network=pasta -t localhost/ubi-chrony:latest .
```

`--network=pasta` is only needed on hosts where rootless Podman's default network command is
broken (for example `invalid default_rootless_network_cmd option "slirp4netns"`).
Leave it out anywhere the default works.

## How the build works

```
ubi10/ubi-micro ──(copy rootfs)──► ubi10/ubi builder: /mnt/rootfs
                                      │ 1. dnf download chrony        (RHEL BaseOS, entitled)
                                      │ 2. dnf install --installroot  (local RPM + deps from UBI)
                                      │ 3. create /run/chrony, /var/log/chrony, config dirs
                                      ▼
ubi10/ubi-micro ◄──(copy /mnt/rootfs)── final image + chrony.conf, sources.d, chrony.d
```

1. **Stage `micro`**: the plain UBI Micro image, used as the target root filesystem.
2. **Stage `builder`** (full UBI 10, which has `dnf`):
   - copies the Micro filesystem to `/mnt/rootfs`
   - downloads the chrony RPM from RHEL BaseOS **without** `--installroot`
   - installs that local RPM plus `ca-certificates` **into** `/mnt/rootfs`, resolving
     dependencies from the UBI BaseOS/AppStream repos only
   - creates the runtime directories and gives `/run/chrony`, `/var/lib/chrony` and
     `/var/log/chrony` to the `chrony` user, which the RPM creates
3. **Final stage**: UBI Micro again, with the populated root and this repo's config files
   copied on top. Neither `dnf` nor `rpm` is in the final image.

### Why download and install happen separately

The obvious approach, `dnf install --installroot=/mnt/rootfs --enablerepo=rhel-10-...`, fails
two ways:

- `--setopt=reposdir=/etc/yum.repos.d` hides the entitled repo definition, which
  subscription-manager puts at `/run/secrets/redhat.repo` in container mode
  (`Unknown repo: 'rhel-10-for-x86_64-baseos-rpms'`).
- Even with that repo visible, the entitlement client certificate paths
  (`/etc/pki/entitlement/*.pem`) are only resolved for the builder itself, not inside an
  installroot (`Curl error (58): Problem with the local SSL certificate`).

Downloading the RPM normally and then installing the local file avoids both problems, and
every other package still comes from UBI.

### Why `ca-certificates`

NTS starts with a TLS handshake (NTS-KE, TCP 4460) to `time.cloudflare.com`, which needs a
trust store to verify the server certificate. UBI Micro doesn't guarantee one, so the build
installs it explicitly.

## Redistribution

The final image contains a RHEL BaseOS package (chrony) that isn't in UBI. The UBI
redistribution terms therefore don't cover the whole image. Keep it in a private or internal
registry.

## Pushing

```sh
podman tag localhost/ubi-chrony:latest registry.example.com/ubi-chrony:latest
podman push registry.example.com/ubi-chrony:latest
```

The deployed Quadlet uses `AutoUpdate=registry`, so pushing a new `:latest` is enough.
`podman auto-update`, or the next `systemctl restart chrony`, picks it up.

If `podman login` says the credentials are valid but the push fails with
`authentication required` or `Could not find robot`, the account authenticates but has no
write access to that repository. Also check whether `~/.docker/config.json` holds an older
entry for the same registry. Pushing with
`--authfile ${XDG_RUNTIME_DIR}/containers/auth.json` makes Podman use only its own
credentials file.
