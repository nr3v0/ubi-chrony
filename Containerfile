FROM registry.access.redhat.com/ubi10/ubi-micro:latest AS micro

FROM registry.access.redhat.com/ubi10/ubi:latest AS builder

# Populate a UBI Micro filesystem using the builder's dnf.
# NOTE: chrony is NOT shipped in the UBI repos; it comes from the RHEL 10
# BaseOS repo, so the build host must be a subscribed RHEL system (podman
# passes the entitlement into the build). The RPM is downloaded first without
# --installroot (the subscription-manager plugin only resolves entitlement
# certs for the builder itself), then installed into the Micro root with its
# dependencies pulled from the UBI repos.
# ca-certificates is required for NTS (TLS certificate validation).
COPY --from=micro / /mnt/rootfs/

RUN dnf download -y \
      --destdir=/tmp/rpms \
      --disablerepo='*' \
      --enablerepo=rhel-10-for-$(uname -m)-baseos-rpms \
      chrony \
    && dnf install -y \
      --installroot=/mnt/rootfs \
      --releasever=10 \
      --setopt=reposdir=/etc/yum.repos.d \
      --setopt=install_weak_deps=False \
      --disablerepo='*' \
      --enablerepo=ubi-10-for-$(uname -m)-baseos-rpms \
      --enablerepo=ubi-10-for-$(uname -m)-appstream-rpms \
      --nodocs \
      /tmp/rpms/chrony-*.rpm ca-certificates \
    && dnf clean all --installroot=/mnt/rootfs \
    && rm -rf /mnt/rootfs/var/cache/dnf /mnt/rootfs/var/log/dnf* \
    && mkdir -p /mnt/rootfs/run/chrony \
                /mnt/rootfs/var/log/chrony \
                /mnt/rootfs/etc/chrony.d \
                /mnt/rootfs/etc/chrony/sources.d \
    && chroot /mnt/rootfs /usr/bin/chown chrony:chrony \
         /run/chrony /var/lib/chrony /var/log/chrony \
    && chmod 0750 /mnt/rootfs/run/chrony

FROM registry.access.redhat.com/ubi10/ubi-micro:latest

COPY --from=builder /mnt/rootfs/ /
COPY chrony.conf /etc/chrony.conf
COPY chrony.d/ /etc/chrony.d/
COPY sources.d/ /etc/chrony/sources.d/

EXPOSE 123/udp

ENTRYPOINT ["/usr/sbin/chronyd"]
CMD ["-d", "-x", "-f", "/etc/chrony.conf"]
