# Deployment

The image is meant to run as a rootful Podman Quadlet managed by systemd. Ready-to-use files
are in [`examples/`](../examples):

| File | Install to | Purpose |
|------|-----------|---------|
| `examples/quadlet/chrony.container` | `/etc/containers/systemd/chrony.container` | Quadlet unit |
| `examples/20-allow.conf` | `/opt/chrony/chrony.d/20-allow.conf` | Client networks allowed to query (RFC1918) |
| `sources.d/upstream.sources` | `/opt/chrony/sources.d/upstream.sources` | Upstream servers |
| `examples/10-clock.conf` | `/opt/chrony/chrony.d/10-clock.conf` | **Only** when the container controls the host clock (see below) |

## Quadlet unit

```ini
[Unit]
Description=Podman chrony.service (NTP/NTS-client time server)
Wants=network-online.target
After=network-online.target

[Service]
Restart=always

[Container]
AutoUpdate=registry
ContainerName=chrony
Image=registry.example.com/ubi-chrony:latest
Pull=always
PublishPort=123:123/udp
Volume=/opt/chrony/chrony.d:/etc/chrony.d:ro,Z
Volume=/opt/chrony/sources.d:/etc/chrony/sources.d:ro,Z
Volume=chrony-data:/var/lib/chrony

[Install]
WantedBy=multi-user.target default.target
```

- Set `Image=` to wherever you pushed the image (see [building.md](building.md#pushing)).
- `/opt/chrony/sources.d` replaces the `sources.d` built into the image, so you can change
  upstream servers without a rebuild.
- `chrony-data` is a named volume, not a bind mount. On first use Podman copies the image's
  `/var/lib/chrony` into it, ownership included (`chrony:chrony`), so you don't need to
  `chown` by UID.

## Installing

```sh
sudo install -d /opt/chrony/chrony.d /opt/chrony/sources.d
sudo install -m 0644 examples/20-allow.conf      /opt/chrony/chrony.d/
sudo install -m 0644 sources.d/upstream.sources  /opt/chrony/sources.d/
sudo install -m 0644 examples/quadlet/chrony.container /etc/containers/systemd/
sudo systemctl daemon-reload
sudo systemctl start chrony

# firewalld
sudo firewall-cmd --permanent --add-service=ntp && sudo firewall-cmd --reload
```

After editing `upstream.sources`, reload it without a restart:

```sh
sudo podman exec chrony chronyc -h /run/chrony/chronyd.sock reload sources
```

Changes to anything in `chrony.d` need `sudo systemctl restart chrony`.

Prerequisites:

- Root's Podman must be able to pull the image. For a private registry, run
  `sudo podman login <registry>`. Root's credentials are separate from your user's, and stale
  ones fail with `unable to retrieve auth token: invalid username/password`.
- Nothing else on the host can listen on 123/udp. The host's chronyd is fine as long as it
  stays client-only (no `allow` in `/etc/chrony.conf`). Check with `ss -ulpn 'sport = :123'`.

## Verifying

```sh
systemctl status chrony
journalctl -u chrony -f
sudo podman exec chrony chronyc -h /run/chrony/chronyd.sock -N sources
sudo podman exec chrony chronyc -h /run/chrony/chronyd.sock -N authdata
sudo podman exec chrony chronyc -h /run/chrony/chronyd.sock -N clients
```

Healthy output: one source marked `^*`, with `Reach` climbing to `377`, and the NTS source
showing `Mode NTS` with `Cook` > 0.

From a client:

```sh
sudo chronyd -Q -t 30 'server ntp.example.com iburst'
```

Remote `chronyc -h <server>` monitoring doesn't work by design (`cmdport 0`).

## Letting the container control the host clock

By default (`-x`) the container serves time but leaves the host clock alone, and the host
needs its own time sync. On appliances without a proper NTP client (NAS boxes and the like),
the built-in sync often **steps** the clock periodically. Every step makes chrony log
`Backward time jump detected!` and drop out of sync until it re-syncs. In that case let the
container own the clock:

1. Turn off the host's own time sync, so there's exactly one clock controller.
2. Add `examples/10-clock.conf` (`makestep 1.0 3`, `rtcsync`) to the `chrony.d` mount.
3. Run without `-x`, with clock permission:

   ```sh
   podman run -d --name chrony --restart=unless-stopped \
     --cap-add=SYS_TIME \
     -p 123:123/udp \
     -v /opt/chrony/chrony.d:/etc/chrony.d:ro,Z \
     -v chrony-data:/var/lib/chrony \
     registry.example.com/ubi-chrony:latest \
     -d -f /etc/chrony.conf
   ```

   If the platform can't add single capabilities, use `--privileged`.

When it's working, the startup log does **not** show `Disabled control of system clock`.

Also look for scheduled jobs that set the system clock from the RTC (for example a daily
`hwclock -s` in cron). Each one is a small daily step that briefly disturbs chrony.

## Troubleshooting

| Symptom | Likely cause / fix |
|---------|-------------------|
| Unit fails, `status=125`, `image pull-error` | Root's Podman isn't logged in to the registry, or its credentials are stale |
| Clients time out, container healthy | No `allow` fragment in `/opt/chrony/chrony.d`, or 123/udp isn't open in the firewall |
| `bind: address already in use` on 123 | Another NTP server (often the host's chronyd with `allow`, or an appliance's built-in NTP server) owns the port |
| All sources `^?` with `Reach 0` | Outbound 123/udp blocked, or DNS isn't working inside the container |
| Cloudflare `Cook 0` / `NAK` | Outbound 4460/tcp blocked, or a TLS trust problem (see [configuration.md](configuration.md#nts)) |
| `Backward time jump detected!`, offsets of seconds | Something else is stepping the host clock (see the section above) |
| Restart loop: `Another chronyd may already be running (pid=1)` | Image older than the `/dev/shm` PID-file fix, restarted in place (e.g. `docker start`) after an unclean stop. Recreate the container, then update the image |
| `reload sources` has no effect | Wrong extension (must be `.sources`), a non-source directive, or a missing final newline |
| `is-enabled` prints `generated` | Normal for Quadlets. `[Install] WantedBy=` starts it at boot |

## Running without systemd

```sh
podman run -d --name chrony --restart=unless-stopped \
  -p 123:123/udp \
  -v /opt/chrony/chrony.d:/etc/chrony.d:ro,Z \
  -v chrony-data:/var/lib/chrony \
  registry.example.com/ubi-chrony:latest
```

On a NAS or other appliance, the built-in NTP *server* and the container can't both own
123/udp on the same IP. Either turn off the built-in server, or use host networking with it
off, or give the container its own address (macvlan).
