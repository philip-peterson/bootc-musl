# bootc-musl: bootc on a musl system

**It works:** an Alpine edge image, with no glibc anywhere, installed,
booted, upgraded and rolled back by [bootc](https://bootc-dev.github.io/bootc/)
(tested 2026-12-06, in QEMU with KVM on runner-x86-linux).

How it fits together:

- **Alpine edge, usr-merged** with Alpine's `merge-usr`: bootc and systemd
  both expect `/bin`, `/sbin` and `/lib` to be links into `/usr`.
- **systemd from postmarketOS**, which builds it for musl on top of Alpine
  (systemd 263~rc1 at the time). Mainline systemd builds on musl since 259,
  experimentally; what needs glibc's NSS (DynamicUser=, homed, userdbd…) is
  missing, and bootc doesn't need any of it.
- **bootc, compiled for musl** in the build's first stage (Alpine doesn't
  package it), with one patch (`patches/bootc/`).
- **bootc's composefs backend and systemd-boot**, not ostree and GRUB: the
  ostree backend needs `bootupd` for GRUB, which Alpine doesn't have.
- **dracut** for the initramfs, with its systemd modules added back:
  Alpine builds dracut without them, and bootc's root setup in the
  initramfs is a systemd service.

The image is 707 MB; a Fedora bootc image with a desktop app is several GB.

## What was tested

`test/prepare.sh` builds two versions (markers `one` and `two`), pushes
them to a throwaway registry, installs `one` to a disk file with
`bootc install to-disk --composefs-backend --bootloader systemd`, and boots
it in QEMU. Then, over SSH:

| Step | Result |
|---|---|
| Boot `one` | systemd `running`, no failed units; `bootc status`: booted from composefs (verity digest), BLS boot entries |
| `bootc switch …:two`, reboot | marker `two`; `one` listed as the rollback; a local edit in `/etc` kept |
| `bootc rollback`, reboot | marker `one` again; `two` is the rollback; the `/etc` edit still there |

## What it took (the musl port, so far)

1. **bootc didn't compile:** it compared `statfs`'s `f_type` with the
   `*_MAGIC` constants directly, which only type-checks on glibc (signed
   there, unsigned on musl). `patches/bootc/0001-…`: compare both as `u64`.
2. **dracut without systemd modules:** added from the same dracut-ng
   release as Alpine's package (the build checks the versions match).
3. **What bootc needs at runtime:** libostree (linked even with the
   composefs backend), podman (its image storage for `switch`/`upgrade`),
   skopeo, zstd, coreutils' `chcon`.
4. **Distro gaps, not musl's:** Alpine has no systemd unit for sshd
   without PAM (`files/…/sshd.service`), and systemd's getty units run
   `/usr/bin/agetty`, which Alpine installs in sbin (a link; added after
   the boot test, checked in a build but not yet booted). `systemd-firstboot`
   is masked: it held the first boot at a timezone prompt.
5. **Installing from a NixOS host:** `bootc install` runs the host's
   podman in the host's mount namespace with the container's `PATH`; on
   NixOS add `/run/current-system/sw/bin` (as `test/prepare.sh` does).

## Layout

| Path | What |
|---|---|
| `Containerfile` | stage 1 compiles bootc for musl; stage 2 is the OS |
| `files/` | composefs marker, dracut and bootc install config, console kargs, DHCP for wired interfaces, sshd unit and keys config |
| `keys/pmos/` | postmarketOS's repository key (from pmbootstrap's `pmb/data/keys`) |
| `keys/admin/` | root's SSH keys, the same set as guacamole-bootc |
| `patches/bootc/` | fixes to bootc for musl, applied at build time |
| `test/prepare.sh` | the two-version install-and-boot test |
| `docs/mbc-design.md` | the earlier idea (our own A/B tool), before bootc turned out to work |

## Not done yet

- Real hardware: `linux-lts` instead of `linux-virt`, firmware, and the
  iMac's Radeon (the kiosk use).
- CI on the forge and a registry name, like guacamole-bootc's.
- Offering the `f_type` patch to bootc upstream (not sent; ask first).
- The lint's remaining warnings: Alpine's users have no sysusers.d
  entries, and some `/var` content has no tmpfiles.d entry.
- It rests on two moving targets: Alpine edge, and postmarketOS's systemd
  repository (a release candidate when tested).
