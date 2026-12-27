#!/usr/bin/env bash
# Boot an agentos image in a throwaway KVM VM and check it. Needs only Linux, podman, sudo and /dev/kvm.
#
#   test/boot.sh IMAGE                 install, boot and check
#   test/boot.sh IMAGE UPGRADE_IMAGE   install IMAGE, upgrade to UPGRADE_IMAGE, check that, and roll back
#
# UPGRADE_IMAGE must be pullable from inside the VM. KEEP=1 leaves the VM running and prints its SSH command.
set -euo pipefail
image=${1:?usage: test/boot.sh IMAGE [UPGRADE_IMAGE]}
upgrade=${2:-}
port=${PORT:-2222}
dir=$(mktemp -d /var/tmp/agentos-boot.XXXXXX) # not /tmp: that is RAM on many distros, and this holds a disk image
vm=${dir##*/}

finish() {
  rc=$?
  if [ $rc -ne 0 ]; then echo "FAILED. Last console lines:" >&2; sudo tail -n 40 "$dir/serial.log" >&2 || true; fi
  if [ -n "${KEEP:-}" ]; then echo "Kept: ssh -i $dir/key -p $port agent@127.0.0.1   (stop: sudo podman rm -f $vm; sudo rm -rf $dir)"
  else sudo podman rm -f "$vm" >/dev/null 2>&1 || true; sudo rm -rf "$dir"; fi
}
trap finish EXIT

in_vm() { ssh -i "$dir/key" -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=3 agent@127.0.0.1 "$@"; }
boot_id() { in_vm cat /proc/sys/kernel/random/boot_id 2>/dev/null || true; }
wait_boot() { # wait_boot OLD_BOOT_ID: until SSH answers from a different boot
  local id
  for _ in $(seq 90); do id=$(boot_id); if [ -n "$id" ] && [ "$id" != "$1" ]; then return 0; fi; sleep 2; done
  echo "VM did not come up" >&2; return 1
}
reboot_vm() { local old; old=$(boot_id); in_vm sudo systemctl reboot || true; wait_boot "$old"; }
build() { in_vm cat /usr/share/agentos/build; }

check() {
  echo "== check $(build)"
  in_vm bash -s <<'CHECK'
set -euxo pipefail
timeout 120 systemctl is-system-running --wait || { systemctl --failed; exit 1; }
timeout 60 sh -c 'until test -S "$XDG_RUNTIME_DIR/wayland-0"; do sleep 1; done'
test "$(getenforce)" = Enforcing
test "$(findmnt -no FSTYPE /tmp)" != tmpfs
docker info >/dev/null
for tool in hc claude codex agy cargo brew node uv gh; do "$tool" --version </dev/null; done
test -O /home/linuxbrew/.linuxbrew/bin/brew
agent-screen create ci --replace
agent-screen shot ci /tmp/ci.png
test -s /tmp/ci.png
agent-screen destroy ci
cd /tmp
playwright-cli open 'data:text/html,<h1>ok</h1>'
playwright-cli close
CHECK
}

echo "== install $image"
ssh-keygen -q -t ed25519 -N '' -f "$dir/key"
printf '#cloud-config\nssh_authorized_keys:\n  - %s\n' "$(cat "$dir/key.pub")" > "$dir/user-data"
printf 'instance-id: %s\nlocal-hostname: agentos-test\n' "$vm" > "$dir/meta-data"
truncate -s 32G "$dir/disk.raw"
sudo podman run --rm --privileged --pid=host --security-opt label=type:unconfined_t \
  -v /dev:/dev -v /var/lib/containers:/var/lib/containers -v "$dir:/out" "$image" \
  bootc install to-disk --via-loopback --generic-image --filesystem xfs --wipe --skip-fetch-check /out/disk.raw

echo "== boot"
sudo podman build -q --network=host -t localhost/agentos-qemu - <<'QEMU'
FROM registry.fedoraproject.org/fedora-minimal:45
RUN dnf -y --setopt=install_weak_deps=False install qemu-system-x86-core qemu-device-display-virtio-vga edk2-ovmf xorriso
QEMU
sudo podman run -d --name "$vm" --network=host --device /dev/kvm --security-opt label=disable -v "$dir:/vm" -w /vm localhost/agentos-qemu sh -c '
  xorrisofs -quiet -V cidata -J -r -o seed.iso user-data meta-data
  cp /usr/share/edk2/ovmf/OVMF_VARS.fd vars.fd
  exec qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 4 -m 6144 -display none -vga virtio -serial file:serial.log \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/ovmf/OVMF_CODE.fd -drive if=pflash,format=raw,file=vars.fd \
    -drive file=disk.raw,format=raw,if=virtio -cdrom seed.iso \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:'"$port"'-:22 '"${QEMU_EXTRA:-}" >/dev/null
wait_boot none

if [ -z "$upgrade" ]; then
  check
else # the older image may not meet newer checks, so check only what it upgrades to
  before=$(build)
  echo "== upgrade $before -> $upgrade"
  in_vm sudo bootc switch "$upgrade"
  reboot_vm
  [ "$(build)" != "$before" ] || { echo "still on $before after the upgrade" >&2; exit 1; }
  check
  echo "== roll back"
  in_vm sudo bootc rollback
  reboot_vm
  [ "$(build)" = "$before" ]
fi
echo "== PASS"

