# mbc: bootable containers on musl

**A sketch, nothing works yet.** bootc's model (the OS is an OCI image
built from a `Containerfile`, updated atomically with a rollback) for musl
systems, which bootc doesn't support: no systemd, no ostree.

How it works, in short ([docs/DESIGN.md](docs/DESIGN.md) has the whole
design):

- Each image version becomes **one read-only erofs file** in one of **two
  slots** on a `sysimage` partition.
- `mbc upgrade` pulls the tracked image into the idle slot (`skopeo`,
  `umoci`, `mkfs.erofs`); the running slot is never touched.
- The bootloader boots the new slot with **boot counting**: if the system
  doesn't come up 3 times, it falls back to the old slot by itself.
- An initramfs mounts the slot as `/`, `/etc` as an overlay, and `/var`
  from the data partition.

## What's here

| Path | What |
|---|---|
| `src/main.rs` | the `mbc` CLI: `install`, `upgrade`, `switch`, `rollback`, `status`, all stubs |
| `initramfs/mbc-init` | the initramfs's job, as a busybox `sh` sketch: mount the slot, the `/etc` overlay and `/var`, then `switch_root` |
| `examples/kiosk/Containerfile` | a first image: an Alpine Guacamole kiosk (`cage` + Chromium) |
| `docs/DESIGN.md` | the design, from DesktopLinuxNotes' `MUSL_BOOTABLE_CONTAINERS.md` |

## Next

1. A VM on zeus booting a hand-built two-slot Alpine disk, to prove the
   initramfs and boot counting.
2. Fill in `mbc upgrade` and `mbc rollback`, then `install`.
3. Build the kiosk image in CI and install it on the iMac.

## Building

```
cargo build --release --target x86_64-unknown-linux-musl   # a static binary
```
