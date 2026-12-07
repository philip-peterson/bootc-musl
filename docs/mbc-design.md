# Proposal: bootable containers on musl (a bootc alternative)

> **Superseded (2026-12-06):** bootc itself turned out to run on musl,
> with postmarketOS's systemd and bootc's composefs backend: see the
> README. Kept for the record.

Status: a sketch (2026-12-06), from DesktopLinuxNotes' MUSL_BOOTABLE_CONTAINERS.md. Name: **mbc**
("musl bootable containers"); rename freely.

## The problem

bootc is the nicest way to run an OS today: the OS is an OCI image built
from a `Containerfile`, machines pull it like any container, and an update
is atomic with a rollback. But it only exists for glibc + systemd:

- **It assumes systemd:** its update timer, and the initramfs step that
  mounts the deployment as root (`ostree-prepare-root`), live in a
  systemd world. musl distros don't run systemd (Alpine: OpenRC, Void:
  runit, Chimera: dinit), and systemd doesn't officially support musl.
- **Every base image is glibc:** Fedora, CentOS Stream and what's built on
  them.

Alpine's diskless mode is the closest musl thing (a read-only system in
RAM), but it's not "the OS is a container image, updated atomically from
a registry".

## The design

**An OCI image in, one read-only file per version out, two slots, the
bootloader chooses.** No ostree, no systemd.

1. **The image** is an ordinary OCI image built from a `Containerfile`,
   `FROM alpine` (or Chimera, or Void-musl), plus a kernel and modules.
   The same convention as bootc: the kernel at
   `/usr/lib/modules/<version>/vmlinuz`, and `/etc` and `/var` treated
   specially (below).
2. **Pulling** (`mbc upgrade`): `skopeo` fetches the image into an OCI
   layout, `umoci` flattens its layers into a root tree, and
   `mkfs.erofs` packs that into **one compressed read-only file**,
   `/sysimage/slots/<b>/root.erofs`, beside its kernel and an initramfs
   that mbc generates. The running slot is never touched.
3. **Booting:** two boot entries, one per slot. The initramfs (an
   `mkinitfs` feature on Alpine) mounts the chosen slot's `root.erofs`
   read-only as `/`, `/etc` as an overlay (the image's `/etc` below, the
   machine's changes above, as bootc does), and the persistent `/var`
   from the data partition.
4. **Switching:** mbc makes the new slot the next boot's default, with
   **boot counting**: the entry gets 3 tries, and an init service (OpenRC
   or runit) marks the slot good once the system is up. If it never comes
   up, the bootloader falls back to the old slot by itself. systemd-boot
   implements boot counting in the bootloader alone (renamed entry files,
   `+3-0`), with no systemd init needed; GRUB can do it with
   `grubenv` variables.
5. **Rollback** (`mbc rollback`): make the other slot the default again.
   It's still there, untouched.

### Commands

```
mbc install --image <ref> /dev/sdX    # partition, first slot, bootloader
mbc upgrade                           # pull the tracked image into the other slot
mbc switch <ref>                      # track a different image, then upgrade
mbc rollback                          # boot the other slot next time
mbc status                            # booted, staged and rollback slots, with digests
```

### Disk layout

| Partition | Holds |
|---|---|
| EFI (512 MB) | the bootloader and its entries |
| `sysimage` | `slots/a/`, `slots/b/`: each a `root.erofs`, kernel, initramfs, and the image digest |
| `data` | `/var` (including `/var/home`), and the `/etc` overlay's upper layer |

A slot is one file, so an update never half-writes the running system,
and one version costs about its compressed size: an Alpine kiosk
(`cage` + a browser) should be a few hundred MB, not bootc's
multi-GB ostree deployments.

## Why not ostree

ostree *is* packaged for Alpine, and bootc's model (deployments sharing
files through hardlinks) saves space between versions. But it brings the
`ostree-prepare-root` boot step, ostree's repo maintenance, and the
OCI-to-ostree import (`ostree-ext`, part of bootc). Two erofs files are
plainer to build, to boot from any initramfs, and to reason about. The
cost is disk space: two full images, not one plus a diff, which is fine
at a few hundred MB each.

## What it is not

- **Not a package manager.** You change the system by changing the
  `Containerfile` and rebuilding, as with bootc; `apk add` on the machine
  goes nowhere (`/` is read-only).
- **Not tied to Alpine.** Any musl distro whose image carries a kernel
  works; the initramfs and the init service are the per-distro parts.

## Prior art

- **bootc / ostree** (Fedora, CentOS): the model this copies.
- **A/B updates:** ChromeOS and Android (two system partitions, a
  bootloader with try counts), RAUC and SWUpdate (embedded Linux), and
  systemd-sysupdate (image files per version, but systemd-only).
- **Alpine diskless mode:** a read-only system with a small saved
  overlay, on musl today.

## To check before building

- **Alpine's packages:** `skopeo`, `umoci`, `erofs-utils` and a
  standalone systemd-boot (I believe Alpine ships one for EFI stubs,
  but not certainly), all on musl.
- **mkinitfs:** whether a custom feature can mount an erofs file from a
  partition and set up the `/etc` overlay, or whether mbc should ship its
  own small initramfs.
- **Signatures:** whether to verify images (`cosign`, or a registry
  signature policy for `skopeo`) before switching, as bootc can.

## Plan

1. A Proxmox VM on zeus, booting a hand-built two-slot Alpine disk, to
   prove the initramfs and boot counting.
2. `mbc` itself: a small Rust program (static musl binary) wrapping
   skopeo, umoci and mkfs.erofs, with `install`, `upgrade`, `rollback`
   and `status`.
3. A first real image: an Alpine Guacamole kiosk (`cage` + a browser),
   built by CI on the forge, installed on the iMac.
