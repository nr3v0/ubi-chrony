# Configuration

## Files and load order

| Path in container | Source | Read | How changes apply |
|-------------------|--------|------|-------------------|
| `/etc/chrony.conf` | `chrony.conf` (baked in) | at startup | rebuild image |
| `/etc/chrony.d/*.conf` | mount (image dir is empty) | at startup, lexical order | restart container |
| `/etc/chrony/sources.d/*.sources` | `sources.d/` (baked in, can be overridden by a mount) | at startup and on reload | `chronyc reload sources` |
| `/var/lib/chrony` | named volume | — | drift file, NTS keys/cookies |

## chrony.conf

The main file is the stock RHEL 10 chrony 4.8 config, changed for a container that only
serves time:

| Directive | Why |
|-----------|-----|
| `sourcedir /etc/chrony/sources.d` | Upstream servers live in reloadable `*.sources` files |
| `confdir /etc/chrony.d` | General drop-in fragments (serving policy, logging, …) |
| `cmdport 0` | Turns off the UDP command port (323). `chronyc` still works through the Unix socket |
| `bindcmdaddress /run/chrony/chronyd.sock` | Path of that Unix socket |
| `pidfile /dev/shm/chronyd.pid` | On a tmpfs that is fresh on every container start. In `/run/chrony` a leftover `1` from an unclean stop blocks the next in-place restart |
| `ntsdumpdir /var/lib/chrony` | Keeps NTS cookies across restarts, so no new NTS-KE handshake every time |
| `driftfile /var/lib/chrony/drift` | Keeps the frequency estimate so the server converges quickly after a restart |
| `#allow ...` | **Commented out.** The serving policy comes from `/etc/chrony.d` |
| `#makestep`, `#rtcsync` | Commented out. They only matter when chrony controls the clock, which `-x` prevents |
| *(no `pool` line)* | The stock `pool 2.rhel.pool.ntp.org` line is removed. All sources come from `sourcedir` |

## Allowing clients (`confdir`)

With no `allow` directive, chronyd syncs itself but **doesn't open its NTP server socket**,
so clients get no reply. Add a fragment:

```conf
# /etc/chrony.d/20-allow.conf
allow 10.0.0.0/8
allow 172.16.0.0/12
allow 192.168.0.0/16
```

With rootful or rootless bridge networking plus `-p 123:123/udp`, Podman keeps the client's
source address. The `allow` rules therefore match real client IPs, not the Podman bridge
(`10.88.0.0/16`).

Other things that fit well in `chrony.d`:

```conf
# 30-local.conf: keep serving (at stratum 10) if every upstream is lost
local stratum 10 orphan

# 40-log.conf: write statistics to /var/log/chrony (mount a volume if you want to keep them)
log measurements statistics tracking
```

`confdir` fragments are **included** into the configuration. They don't override earlier
settings, so don't repeat a directive that `chrony.conf` already sets.

## Upstream sources (`sourcedir`)

```conf
# /etc/chrony/sources.d/upstream.sources
server time.cloudflare.com iburst nts
server time.nist.gov iburst
server 0.us.pool.ntp.org iburst
server 1.us.pool.ntp.org iburst
```

Rules for `*.sources` files:

- The filename must end in `.sources`.
- Only `server`, `pool` and `peer` directives are allowed.
- Every line must end with a newline, including the last one.

After editing the mounted file, reload without a restart:

```sh
podman exec chrony chronyc -h /run/chrony/chronyd.sock reload sources
```

`reload sources` only re-reads `sourcedir`. It does **not** re-read `chrony.conf` or
`chrony.d`.

## NTS

The `nts` option on the Cloudflare line makes chronyd:

1. connect to `time.cloudflare.com:4460/tcp` (NTS-KE) over TLS, checked against the
   system trust store from `ca-certificates`
2. receive keys and 8 cookies, and save them in `ntsdumpdir`
3. authenticate every NTP exchange (123/udp) with those cookies

Check it:

```sh
podman exec chrony chronyc -h /run/chrony/chronyd.sock -N authdata
```

```
Name/IP address             Mode KeyID Type KLen Last Atmp  NAK Cook CLen
=========================================================================
time.cloudflare.com          NTS     1   30  128   23    0    0    8   64
```

`Mode NTS` with `Cook` > 0 means it's working. `NAK` > 0, or `Cook` stuck at 0, usually
means 4460/tcp is blocked outbound or the clock is so far off that certificate validation
fails.

Only Cloudflare is authenticated. To **require** authentication, add
`authselectmode require` in a `chrony.d` fragment. With the current source list, Cloudflare
would then be the only selectable source, so add more NTS servers first (for example
`nts.netnod.se`, `ptbtime1.ptb.de`).

## Changing the command line

The image defaults are `ENTRYPOINT ["/usr/sbin/chronyd"]` and
`CMD ["-d", "-x", "-f", "/etc/chrony.conf"]`. To make the container control the host clock
instead, drop `-x` and run rootful with `--cap-add=SYS_TIME`. Only do that if no other
service (for example the host's chronyd) manages the clock.
