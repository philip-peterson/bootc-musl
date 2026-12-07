//! mbc: bootable containers on musl (docs/DESIGN.md). A sketch: the
//! commands parse, and each says what it will do.
//!
//! On disk (the `sysimage` partition, mounted at /sysimage):
//!
//! ```text
//! /sysimage/
//!   image                # the tracked image reference
//!   slots/a/ slots/b/    # each: root.erofs, vmlinuz, initramfs, digest
//! ```
//!
//! The bootloader has one entry per slot; which is the default, and its
//! remaining tries, is the bootloader's state (systemd-boot's boot
//! counting, or GRUB's grubenv).

use std::process::ExitCode;

const SYSIMAGE: &str = "/sysimage";

/// One of the two slots.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Slot {
    A,
    B,
}

impl Slot {
    fn other(self) -> Slot {
        match self {
            Slot::A => Slot::B,
            Slot::B => Slot::A,
        }
    }

    fn name(self) -> &'static str {
        match self {
            Slot::A => "a",
            Slot::B => "b",
        }
    }

    /// The slot this boot came from: the initramfs is told by the
    /// bootloader's entry (`mbc.slot=a` on the kernel command line).
    fn booted() -> Option<Slot> {
        let cmdline = std::fs::read_to_string("/proc/cmdline").ok()?;
        cmdline.split_whitespace().find_map(|arg| match arg {
            "mbc.slot=a" => Some(Slot::A),
            "mbc.slot=b" => Some(Slot::B),
            _ => None,
        })
    }
}

const USAGE: &str = "\
usage: mbc <command>

  install --image <ref> <disk>   partition <disk>, put <ref> in slot a, install the bootloader
  upgrade                        pull the tracked image into the other slot, boot it next
  switch <ref>                   track <ref> instead, then upgrade
  rollback                       boot the other slot next time
  status                         the booted, staged and rollback slots";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args.as_slice() {
        ["install", "--image", image, disk] => install(image, disk),
        ["upgrade"] => upgrade(),
        ["switch", image] => switch(image),
        ["rollback"] => rollback(),
        ["status"] => status(),
        ["help" | "--help" | "-h"] => {
            println!("{USAGE}");
            ExitCode::SUCCESS
        }
        _ => {
            eprintln!("{USAGE}");
            ExitCode::from(2)
        }
    }
}

fn install(image: &str, disk: &str) -> ExitCode {
    todo_steps(
        "install",
        &[
            &format!("partition {disk}: EFI (512 MB), sysimage, data"),
            &format!("pull {image} into slot a (as upgrade does)"),
            "install the bootloader, with an entry per slot; slot a the default",
            &format!("write {image} to {SYSIMAGE}/image"),
        ],
    )
}

fn upgrade() -> ExitCode {
    let target = Slot::booted().map_or(Slot::A, Slot::other);
    let dir = format!("{SYSIMAGE}/slots/{}", target.name());
    todo_steps(
        "upgrade",
        &[
            &format!("read the tracked image from {SYSIMAGE}/image"),
            "skopeo copy docker://<image> oci:<tmp>:latest; stop if its digest is the booted slot's",
            "umoci raw unpack --image <tmp>:latest <tmp>/rootfs",
            &format!("mkfs.erofs -zlz4hc {dir}/root.erofs.new <tmp>/rootfs"),
            &format!("copy the kernel (usr/lib/modules/*/vmlinuz) to {dir}, build its initramfs"),
            &format!("rename root.erofs.new over root.erofs in {dir}, write its digest"),
            &format!("make slot {} the next boot's default, with 3 tries", target.name()),
        ],
    )
}

fn switch(image: &str) -> ExitCode {
    println!("mbc switch: would write {image} to {SYSIMAGE}/image, then upgrade");
    upgrade()
}

fn rollback() -> ExitCode {
    let other = Slot::booted().map_or(Slot::B, Slot::other);
    todo_steps(
        "rollback",
        &[&format!("make slot {} the next boot's default", other.name())],
    )
}

fn status() -> ExitCode {
    match Slot::booted() {
        Some(slot) => println!("booted: slot {}", slot.name()),
        None => println!("booted: not an mbc system (no mbc.slot= on the kernel command line)"),
    }
    todo_steps(
        "status",
        &["show each slot's image and digest, and which slot boots next, with its tries left"],
    )
}

/// What a command will do, until it does it.
fn todo_steps(command: &str, steps: &[&str]) -> ExitCode {
    println!("mbc {command}: not implemented yet. It will:");
    for (i, step) in steps.iter().enumerate() {
        println!("  {}. {step}", i + 1);
    }
    ExitCode::from(1)
}

#[cfg(test)]
mod tests {
    use super::Slot;

    #[test]
    fn the_other_slot() {
        assert_eq!(Slot::A.other(), Slot::B);
        assert_eq!(Slot::B.other(), Slot::A);
    }
}
