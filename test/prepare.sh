#!/bin/sh
# Builds two versions of the image (markers "one" and "two"), pushes both
# to a throwaway registry on 127.0.0.1:5000 (the VM's 10.0.2.2:5000),
# installs "one" to a disk file with bootc's composefs backend and
# systemd-boot, and boots it in QEMU (SSH on 127.0.0.1:2222; serial console
# in serial.log; QEMU monitor on monitor.sock). For a runner with KVM and
# nix (runner-x86-linux). Run from the repo: test/prepare.sh
set -eu
W=/var/tmp/bootc-musl-test
PATH=$PATH:/run/current-system/sw/bin
nixrun() { nix --extra-experimental-features "nix-command flakes" shell "nixpkgs#$1" -c sh -c "$2"; }

pkill -f "^qemu-system-x86_64 .*bootc-musl-test" || true
rm -rf "$W" && mkdir -p "$W"

podman build --build-arg MARKER=one -t localhost/bootc-musl:one .
podman build --build-arg MARKER=two -t localhost/bootc-musl:two .
podman rm -f bm-registry >/dev/null 2>&1 || true
podman run -d --name bm-registry -p 127.0.0.1:5000:5000 docker.io/library/registry:2
sleep 2
podman push --tls-verify=false localhost/bootc-musl:one docker://127.0.0.1:5000/bootc-musl:one
podman push --tls-verify=false localhost/bootc-musl:two docker://127.0.0.1:5000/bootc-musl:two

truncate -s 8G "$W/disk.raw"
# bootc runs the host's podman in the host's mount namespace with this
# PATH: on NixOS, podman is in /run/current-system/sw/bin.
podman run --rm --privileged --pid=host --security-opt label=type:unconfined_t \
  -e PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/run/current-system/sw/bin \
  -v /dev:/dev -v /var/lib/containers:/var/lib/containers -v "$W:/output" \
  localhost/bootc-musl:one \
  bootc install to-disk --via-loopback --generic-image --composefs-backend \
    --bootloader systemd --filesystem ext4 \
    --target-imgref 10.0.2.2:5000/bootc-musl:one /output/disk.raw

nixrun qemu_kvm '
  q=$(dirname $(readlink -f $(command -v qemu-system-x86_64)))/../share/qemu
  cp $q/edk2-i386-vars.fd '"$W"'/vars.fd && chmod u+w '"$W"'/vars.fd
  exec qemu-system-x86_64 -machine q35 -enable-kvm -cpu host -m 1536 -smp 2 \
    -drive if=pflash,format=raw,readonly=on,file=$q/edk2-x86_64-code.fd \
    -drive if=pflash,format=raw,file='"$W"'/vars.fd \
    -drive file='"$W"'/disk.raw,format=raw,if=virtio \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22 \
    -display none -serial file:'"$W"'/serial.log \
    -monitor unix:'"$W"'/monitor.sock,server,nowait -daemonize'
echo "booting: ssh -p 2222 root@127.0.0.1 (serial: $W/serial.log)"
