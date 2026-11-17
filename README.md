# ubi-chrony

A small chrony NTP server image built on **UBI 10 Micro**. It syncs to four public upstream
servers, authenticates Cloudflare with **NTS**, and serves that time to the LAN on
**123/udp**.

chronyd runs as `chronyd -d -x`: it stays in the foreground and **never adjusts the host
clock**. The container doesn't need `--privileged`, `SYS_TIME`, or host networking, and it can
run next to the host's own chronyd.

| | |
|---|---|
| Image | build it yourself and push it to your registry ([docs/building.md](docs/building.md)) |
| Base | `registry.access.redhat.com/ubi10/ubi-micro` (RHEL 10.3) |
| chrony | 4.8 (`+NTS`), from RHEL 10 BaseOS |
| Size | ~104 MB |
| Port | 123/udp (NTP) |
| Deployment | Podman Quadlet ([examples/quadlet](examples/quadlet/chrony.container)) |

## Quick start

```sh
# Build (needs a subscribed RHEL host, see docs/building.md)
podman build --network=pasta -t localhost/ubi-chrony:latest .

# Allow your client networks; the image ships with no allow lines
mkdir -p ./local/chrony.d
echo 'allow 192.168.0.0/16' > ./local/chrony.d/20-allow.conf

# Run
podman run -d --name chrony --network=pasta \
  -p 123:123/udp \
  -v ./local/chrony.d:/etc/chrony.d:ro,Z \
  -v chrony-data:/var/lib/chrony \
  localhost/ubi-chrony:latest

# Check
podman exec chrony chronyc -h /run/chrony/chronyd.sock -N sources
podman exec chrony chronyc -h /run/chrony/chronyd.sock -N authdata
```

> **The image answers no clients by default.** Every `allow` line in `chrony.conf` is
> commented out. Add the serving policy as a `*.conf` fragment in `/etc/chrony.d`
> (see [docs/configuration.md](docs/configuration.md)).

## Upstream sources

`/etc/chrony/sources.d/upstream.sources`:

```conf
server time.cloudflare.com iburst nts
server time.nist.gov iburst
server 0.us.pool.ntp.org iburst
server 1.us.pool.ntp.org iburst
```

These come from three different operators. Only Cloudflare is authenticated (NTS); the other
three are plain NTP. Don't add `time.google.com`: Google leap-smears, and mixing smeared and
non-smeared sources makes them disagree around a leap second.

## Repository layout

| Path | In the image at | Purpose |
|------|-----------------|---------|
| `Containerfile` | — | Three-stage build onto ubi10-micro |
| `chrony.conf` | `/etc/chrony.conf` | Main config: `sourcedir`, `confdir`, `cmdport 0`, NTS dump dir |
| `sources.d/upstream.sources` | `/etc/chrony/sources.d/` | Upstream servers (reloadable) |
| `chrony.d/` | `/etc/chrony.d/` | Empty in the image; mount your `*.conf` fragments here |
| `.containerignore` | — | Sends only the three config paths to the build |
| `examples/` | — | Quadlet unit and `chrony.d` fragments (`20-allow.conf`, `10-clock.conf`) |

## Documentation

- [docs/building.md](docs/building.md): build prerequisites, why chrony comes from RHEL
  BaseOS, how the build works, pushing
- [docs/configuration.md](docs/configuration.md): `chrony.conf`, `confdir` vs `sourcedir`,
  allowing clients, NTS, reloading sources
- [docs/deployment.md](docs/deployment.md): running under systemd as a Quadlet, letting the
  container control the host clock, verification, troubleshooting
