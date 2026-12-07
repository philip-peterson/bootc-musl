# bootc on musl: an Alpine edge bootc image, booted and updated by bootc's
# composefs backend, with postmarketOS's musl build of systemd (systemd 259+
# supports musl, experimentally). No glibc anywhere.

# --- bootc itself, compiled for musl (Alpine doesn't package it). ---
FROM docker.io/library/alpine:edge AS bootc
ARG BOOTC_VERSION=v1.17.5
RUN apk add --no-cache git cargo rust pkgconf make bash \
      openssl-dev zstd-dev glib-dev ostree-dev linux-headers
RUN git clone --depth 1 --branch "$BOOTC_VERSION" \
      https://github.com/bootc-dev/bootc.git /src
WORKDIR /src
# Our fixes for musl (patches/bootc/), until upstream has them.
COPY patches/bootc/ /patches/
RUN git apply /patches/*.patch
# No SELinux (Alpine doesn't use it): bootc-lib's other default is kept.
# Cargo's downloads and build output are cached between builds, so the
# install (what bootc's `make install` puts in place, without the docs) is
# in the same step.
RUN --mount=type=cache,target=/root/.cargo/registry \
    --mount=type=cache,target=/src/target \
    set -eux; \
    cargo build --release --locked \
      --no-default-features --features bootc-lib/install-to-disk \
      -p bootc -p bootc-initramfs-setup; \
    o=/out/usr; \
    install -D -m 0755 -t $o/bin target/release/bootc; \
    install -d $o/lib/bootc/bound-images.d $o/lib/bootc/kargs.d $o/lib/bootc/install; \
    ln -s ../../../sysroot/ostree/bootc/storage $o/lib/bootc/storage; \
    install -D -m 0755 crates/cli/bootc-generator-stub \
      $o/lib/systemd/system-generators/bootc-systemd-generator; \
    install -D -m 0644 -t $o/lib/systemd/system \
      systemd/*.service systemd/*.timer systemd/*.path systemd/*.target \
      crates/initramfs/*.service; \
    install -D -m 0755 target/release/bootc-initramfs-setup $o/lib/bootc/initramfs-setup; \
    install -D -m 0755 -t $o/lib/dracut/modules.d/51bootc crates/initramfs/dracut/module-setup.sh

# --- The OS. ---
FROM docker.io/library/alpine:edge

# Merged /usr (bootc and systemd both expect it), then postmarketOS's
# systemd repository on top of Alpine's: its key is vendored (keys/pmos,
# from pmbootstrap's pmb/data/keys).
COPY keys/pmos/ /etc/apk/keys/
RUN apk add --no-cache merge-usr && merge-usr && apk del merge-usr \
 && printf '%s\n' \
      https://mirror.postmarketos.org/postmarketos/extra-repos/systemd/master \
      https://mirror.postmarketos.org/postmarketos/master \
      >> /etc/apk/repositories

# systemd and its daemons; the kernel (linux-virt for VMs; linux-lts for
# real machines); dracut and systemd-boot; what bootc runs (skopeo to pull,
# util-linux and e2fsprogs/dosfstools to install, libostree, which bootc
# links even with the composefs backend, podman for its image storage, and
# zstd and chcon, which `bootc container lint` checks for); SSH.
# systemd's getty units run /usr/bin/agetty, which Alpine installs in sbin.
RUN apk add --no-cache \
      systemd systemd-udevd systemd-logind systemd-networkd systemd-resolved \
      systemd-timesyncd dbus dbus-systemd \
      linux-virt dracut systemd-boot \
      skopeo util-linux util-linux-login agetty e2fsprogs dosfstools \
      ostree podman zstd coreutils \
      openssh-server bash ca-certificates \
 && ln -sf ../lib/systemd/systemd /usr/sbin/init \
 && { [ -e /usr/bin/agetty ] || ln -s ../sbin/agetty /usr/bin/agetty; }

# Alpine builds dracut without its systemd modules (Alpine doesn't use
# systemd); bootc's initramfs step is a systemd service, so add them from
# the same dracut-ng release as Alpine's package.
ARG DRACUT_VERSION=113
RUN set -eux; \
    v=$(apk list -I dracut-core | sed -n 's/^dracut-core-\([0-9.]*\)-r.*/\1/p'); \
    test "$v" = "$DRACUT_VERSION" || { echo "dracut is $v, not $DRACUT_VERSION: update DRACUT_VERSION"; exit 1; }; \
    wget -qO- "https://github.com/dracut-ng/dracut-ng/archive/refs/tags/${DRACUT_VERSION}.tar.gz" | tar xz -C /tmp; \
    for m in /tmp/dracut-*/modules.d/*systemd*; do \
      [ -e "/usr/lib/dracut/modules.d/${m##*/}" ] || cp -a "$m" /usr/lib/dracut/modules.d/; \
    done; \
    rm -rf /tmp/dracut-*

COPY --from=bootc /out/ /
COPY files/ /

# The kernel where bootc looks for it, and the initramfs dracut builds
# there; nothing may stay in /boot.
RUN set -eux; kver=$(ls /usr/lib/modules); \
    mv /boot/vmlinuz-virt "/usr/lib/modules/$kver/vmlinuz"; \
    rm -rf /boot/*; \
    dracut --force --kver "$kver" "/usr/lib/modules/$kver/initramfs.img"

# Root logs in over SSH with the admin keys; no passwords. Services on.
# systemd-firstboot is masked: it asks for a timezone, locale and root
# password on the console at first boot and holds the boot until answered;
# an image sets those itself. apk's cache and log go: nothing in /var may
# come from the image.
COPY keys/admin/ /tmp/keys/
RUN install -d /usr/ssh && cat /tmp/keys/*.pub > /usr/ssh/root.keys && rm -rf /tmp/keys \
 && install -d -m 0755 /sysroot \
 && systemctl enable systemd-networkd systemd-resolved systemd-timesyncd sshd \
 && systemctl mask systemd-firstboot.service \
 && rm -rf /var/cache/apk/* /var/log/apk.log

# Which build this is, for telling them apart in tests.
ARG MARKER=dev
RUN install -d /usr/share/bootc-musl && echo "$MARKER" > /usr/share/bootc-musl/marker

LABEL containers.bootc=1
RUN bootc container lint
