#!/bin/bash
# Critical system probes must report unavailable services as failures.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/repo/scripts/lib" "$tmp/bin" "$tmp/hardware"
cp "$repo/scripts/verify-setup.sh" "$repo/scripts/apply-system.sh" "$tmp/repo/scripts/"
cp "$repo/scripts/lib/hw.sh" "$tmp/repo/scripts/lib/"

cat >"$tmp/bin/systemctl" <<'STUB'
#!/bin/bash
case "$*" in
    --failed*)
        [ "$VERIFY_PROBES" = available ] || exit 1
        echo 'example.service loaded failed failed Example service' ;;
    "is-active -q ollama") [ "${OLLAMA_ACTIVE:-yes}" = yes ] || exit 3 ;;
    "is-active -q systemd-oomd") [ "${OOMD_ACTIVE:-yes}" = yes ] || exit 3 ;;
    "show ollama -p ExecStartPre --value")
        echo "{ path=/usr/bin/nvidia-modprobe ; argv[]=/usr/bin/nvidia-modprobe -c0 -u ; ignore_errors=yes ; start_time=[n/a] ; stop_time=[n/a] ; pid=1 ; code=exited ; status=${PRE_STATUS:-0} }" ;;
esac
exit 0
STUB
cat >"$tmp/bin/modprobe" <<'STUB'
#!/bin/bash
module=${*: -1}
[[ " ${MISSING_FS-} " != *" ${module#fs-} "* ]]
STUB
cat >"$tmp/bin/modinfo" <<'STUB'
#!/bin/bash
[ "${NVIDIA_MODULE:-present}" = present ]
STUB
cat >"$tmp/bin/journalctl" <<'STUB'
#!/bin/bash
echo "msg=\"inference compute\" id=0 library=${OLLAMA_BACKEND:-CUDA}"
STUB
mkdir -p "$tmp/hardware/etc/modprobe.d" "$tmp/hardware/lib/modules/9.9.9-test"
: >"$tmp/hardware/lib/modules/9.9.9-test/vmlinuz"
printf '/dev/fixture-root / btrfs defaults 0 0\n/dev/fixture-data /mnt/fixture ntfs3 noauto,discard 0 0\n' >"$tmp/hardware/etc/fstab"
printf 'options nvidia NVreg_TemporaryFilePath=/var/tmp\n' >"$tmp/hardware/etc/modprobe.d/nvidia-580xx-storage.conf"
printf 'PreserveVideoMemoryAllocations: 1\nTemporaryFilePath: ""\n' >"$tmp/nvidia-params"
printf 'NVRM version: NVIDIA UNIX Open Kernel Module for x86_64  615.78.08  Release Build  (fixture)\n' >"$tmp/nvidia-version"
cat >"$tmp/bin/nvidia-smi" <<'STUB'
#!/bin/bash
[ "${NVIDIA_SMI:-ok}" != mismatch ] || { echo 'Failed to initialize NVML: Driver/library version mismatch'; exit 18; }
case $* in
    *driver_version*) echo 615.78.08 ;;
    *) echo 8192 ;;
esac
STUB
cat >"$tmp/bin/tuned-adm" <<'STUB'
#!/bin/bash
[ "$VERIFY_PROBES" = available ] || exit 1
echo 'Current active profile: balanced'
STUB
cat >"$tmp/bin/firewall-cmd" <<'STUB'
#!/bin/bash
[ "$VERIFY_PROBES" = available ] || exit 1
case $* in
    --get-default-zone) echo public ;;
    *--list-services) echo dhcpv6-client ;;
    *--list-ports) echo "${VERIFY_PORTS-}" ;;
esac
STUB
printf '#!/bin/bash\nexit 1\n' >"$tmp/bin/curl"
cat >"$tmp/bin/dnf" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >>"${VERIFY_DNF_LOG:-/dev/null}"
exit 1
STUB
chmod +x "$tmp/bin/"*

run_probe() {
    output=$(PATH="$tmp/bin:$PATH" HW_ROOT="$tmp/hardware" FORM_FACTOR=laptop NVIDIA_DRIVER=none \
        NO_COLOR=1 VERIFY_PROBES="$1" bash "$tmp/repo/scripts/verify-setup.sh" 2>/dev/null) && status=0 || status=$?
    [ "$status" -eq 1 ] || { echo 'FAIL: verifier did not report fixture failures' >&2; exit 1; }
}

expect() {
    [[ $output == *"$1"* ]] || { echo "FAIL: verifier omitted '$1'" >&2; exit 1; }
}

run_probe unavailable
expect '✗ cannot query system units'
expect '✗ tuned has no active profile'
expect '✗ cannot query firewalld'
[[ $output != *'✓ no failed system units'* && $output != *'✓ tuned:'* ]] ||
    { echo 'FAIL: unavailable probes reported success' >&2; exit 1; }

run_probe available
expect '✗ failed system units: example.service'
expect '✓ tuned: balanced'
expect '✓ firewall (public): dhcpv6-client service; no explicit ports'
export VERIFY_PORTS=8080/tcp
run_probe available
expect '→ firewall (public): services=dhcpv6-client; ports=8080/tcp'
[[ $output != *'✓ firewall'* ]] || { echo 'FAIL: explicit firewall ports were ignored' >&2; exit 1; }
# systemd-oomd's kills: without selinuxfs there is no policy to ask
expect '→ SELinux is off'
# the two permissions a kill needs are asked from the loaded SELinux policy; a FIFO held open stands in
# for selinuxfs' access node, where each query reads the next prepared answer
selinuxfs="$tmp/hardware/sys/fs/selinux"
mkdir -p "$selinuxfs/class/capability/perms" "$selinuxfs/class/file/perms"
printf 4 >"$selinuxfs/class/capability/index"
printf 2 >"$selinuxfs/class/capability/perms/dac_override"
printf 6 >"$selinuxfs/class/file/index"
printf 3 >"$selinuxfs/class/file/perms/write"
policy_answers() {  # allowed-mask for the capability query, then for the file query
    exec 8>&-
    rm -f "$selinuxfs/access"
    mkfifo "$selinuxfs/access"
    exec 8<>"$selinuxfs/access"
    printf '%s ffffffff 0 ffffffff 1 0\n' "$@" >&8
}
policy_answers 22 80057
run_probe available
expect "✓ SELinux lets systemd-oomd write a unit's cgroup.kill"
# Fedora 45's answers: only the kill capability, no write on cgroup files
policy_answers 20 80053
run_probe available
expect "✗ SELinux denies systemd-oomd the write to a unit's cgroup.kill"
policy_answers 22 80053
run_probe available
expect "✗ SELinux denies systemd-oomd the write to a unit's cgroup.kill"
policy_answers 20 80057
run_probe available
expect "✗ SELinux denies systemd-oomd the write to a unit's cgroup.kill"
policy_answers unknown unknown
run_probe available
expect '✗ cannot ask the SELinux policy'
# a stopped systemd-oomd has no kills to allow
policy_answers 20 80053
OOMD_ACTIVE=no run_probe available
expect '→ systemd-oomd is not running'
[[ $output != *'cgroup.kill'* ]] || { echo 'FAIL: the SELinux policy was asked for a stopped systemd-oomd' >&2; exit 1; }
exec 8>&-
rm -rf "$tmp/hardware/sys"
# emulation set up: the ES-DE AppImage must be there; any user-run dnf query must not wait on a key import prompt
mkdir -p "$tmp/home/ES-DE/custom_systems" "$tmp/home/Applications"
: >"$tmp/dnf.log"
run_home() {
    output=$(HOME="$tmp/home" VERIFY_DNF_LOG="$tmp/dnf.log" PATH="$tmp/bin:$PATH" HW_ROOT="$tmp/hardware" FORM_FACTOR=laptop \
        NVIDIA_DRIVER=none NO_COLOR=1 VERIFY_PROBES=available bash "$tmp/repo/scripts/verify-setup.sh" 2>/dev/null) || true
}
run_home
expect '✗ emulation is set up, but ~/Applications/ES-DE_x64.AppImage is missing'
printf '#!/bin/sh\nexit 0\n' >"$tmp/home/Applications/ES-DE_x64.AppImage"
chmod +x "$tmp/home/Applications/ES-DE_x64.AppImage"
run_home
expect '✓ ES-DE AppImage installed'
! grep -v -- '--assumeno' "$tmp/dnf.log" | grep . >/dev/null || { echo 'FAIL: a dnf query can wait on a prompt' >&2; exit 1; }

# the next kernel must have every filesystem driver /etc/fstab names, noauto entries included
run_probe available
expect '✓ kernel 9.9.9-test has the filesystem drivers /etc/fstab uses'
MISSING_FS=ntfs3 run_probe available
expect '✗ kernel 9.9.9-test lacks the filesystem drivers: ntfs3'
run_nvidia() {
    output=$(PATH="$tmp/bin:$PATH" HW_ROOT="$tmp/hardware" FORM_FACTOR=desktop NVIDIA_DRIVER=current NO_COLOR=1 \
        NVIDIA_PARAMS_FILE="$tmp/nvidia-params" NVIDIA_VERSION_FILE="$tmp/nvidia-version" \
        NVIDIA_VRAM_STATE="$tmp/vram-state/total-mib" VERIFY_PROBES=available \
        bash "$tmp/repo/scripts/verify-setup.sh" 2>/dev/null) || true
}
run_nvidia
# the loaded module's version, not the one modinfo reads from the disk
expect '✓ NVIDIA driver 615.78.08 loaded'
[[ $output != *'differs from the loaded'* ]] || { echo 'FAIL: a matching driver was reported as waiting for a reboot' >&2; exit 1; }
NVIDIA_SMI=mismatch run_nvidia
expect '→ the installed NVIDIA driver differs from the loaded 615.78.08: reboot to load it'
run_nvidia
expect '→ NVIDIA saves video memory to /var/tmp from the next boot'
[[ $output != *"no NVIDIA module for kernel"* && $output != *"ollama is enabled but not running"* ]] ||
    { echo 'FAIL: a built NVIDIA module or a running ollama was reported' >&2; exit 1; }
expect '✓ ollama computes on CUDA'
NVIDIA_MODULE=missing OLLAMA_ACTIVE=no run_nvidia
expect '→ no NVIDIA module for kernel 9.9.9-test yet'
expect '✗ ollama is enabled but not running'
# a failed nvidia-modprobe pre-command is named as the cause of a Vulkan start
OLLAMA_BACKEND=Vulkan PRE_STATUS=1 run_nvidia
expect '✗ ollama computes on Vulkan, not CUDA: nvidia-modprobe exited 1 before the start'
OLLAMA_BACKEND=Vulkan run_nvidia
expect '✗ ollama computes on Vulkan, not CUDA (sudo bash scripts/ollama-setup.sh adds nvidia-uvm.conf)'

# STRATA_REV=latest: the verifier says when Strata has a newer release than the checkout
vgit() { git -c user.name=fixture -c user.email=fixture@invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
git init -q -b main "$tmp/strata-origin"
vgit -C "$tmp/strata-origin" commit -q --allow-empty -m one && vgit -C "$tmp/strata-origin" tag v0.1.0
vgit -C "$tmp/strata-origin" commit -q --allow-empty -m two && vgit -C "$tmp/strata-origin" tag v0.2.0
git clone -q "$tmp/strata-origin" "$tmp/strata" && git -C "$tmp/strata" reset -q --hard v0.1.0
printf 'STRATA_REV=latest\nSTRATA_DIR=%s\n' "$tmp/strata" >"$tmp/repo/setup.conf"
run_probe available
expect '→ Strata v0.2.0 is out (installed: v0.1.0)'
git -C "$tmp/strata" reset -q --hard v0.2.0
run_probe available
expect '✓ Strata runs its newest release, v0.2.0'
echo 'All setup verification tests passed.'
