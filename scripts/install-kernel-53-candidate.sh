#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
candidate=${ROM3_KERNEL_CANDIDATE_DIR:-"$root/artifacts/kernel-53-candidate"}
stamp=$(date +%Y%m%d-%H%M%S)
backup="/var/backups/rom3-j613/kernel-53-$stamp"
snapshot_root=${ROM3_SNAPSHOT_ROOT:-/var/lib/rom3-j613/snapshots}
snapshot="$snapshot_root/kernel-53-$stamp"
swapfile=/swap/swapfile
swap_active=false
swap_size=
guard=/etc/default/update-m1n1
guard_saved="$guard.rom3-kernel-53-$stamp"
guard_moved=false

die() {
    echo "kernel 53 candidate: $*" >&2
    exit 1
}

restore_guard() {
    if $guard_moved && [[ -e $guard_saved && ! -e $guard ]]; then
        mv "$guard_saved" "$guard"
    fi
    guard_moved=false
}
trap restore_guard EXIT

(( EUID == 0 )) || die "run this script as root"
[[ $(uname -m) == aarch64 ]] || die "an aarch64 host is required"
grep -q 'apple,j613' /proc/device-tree/compatible ||
    die "this candidate is qualified only for apple,j613"
[[ -d $candidate ]] || die "candidate directory not found: $candidate"

(
    cd "$candidate"
    sha256sum -c SHA256SUMS
)

mapfile -t packages < <(find "$candidate" -maxdepth 1 -type f -name '*.pkg.tar.xz' -print | sort)
(( ${#packages[@]} == 5 )) || die "expected five candidate packages, found ${#packages[@]}"

[[ $(findmnt -nro FSTYPE --target /) == btrfs ]] ||
    die "the ROM3 rollback snapshot requires a Btrfs root"
install -d -m755 "$snapshot_root"
install -d -m700 "$backup"

if swapon --show=NAME --noheadings | grep -Fxq "$swapfile"; then
    swap_active=true
    swap_size=$(stat -c %s "$swapfile")
    echo "Temporarily disabling $swapfile for the Btrfs snapshot..."
    if systemctl cat swap-swapfile.swap >/dev/null 2>&1; then
        systemctl stop swap-swapfile.swap
    else
        swapoff "$swapfile"
    fi
fi

if ! btrfs subvolume snapshot -r / "$snapshot"; then
    if $swap_active; then
        if systemctl cat swap-swapfile.swap >/dev/null 2>&1; then
            systemctl start swap-swapfile.swap || swapon "$swapfile" || true
        else
            swapon "$swapfile" || true
        fi
    fi
    die "could not create rollback snapshot $snapshot"
fi

if $swap_active; then
    new_swapfile="${swapfile}.rom3-new-$stamp"
    rm -f -- "$new_swapfile"
    if ! btrfs filesystem mkswapfile --size "${swap_size}" "$new_swapfile"; then
        rm -f -- "$new_swapfile"
        swapon "$swapfile" || true
        die "could not recreate the swapfile; no packages were changed"
    fi
    chmod 600 "$new_swapfile"
    mv -f -- "$new_swapfile" "$swapfile"
    systemctl reset-failed swap-swapfile.swap 2>/dev/null || true
    systemctl start swap-swapfile.swap || swapon "$swapfile"
fi

for path in \
    /boot/efi/m1n1/boot.bin \
    /boot/efi/m1n1/boot-ctxr.bin \
    /usr/lib/asahi-boot/m1n1.bin \
    /etc/m1n1.conf \
    /etc/default/update-m1n1; do
    [[ ! -e $path ]] || cp -a "$path" "$backup/"
done
pacman -Q > "$backup/packages.before"
sha256sum /boot/efi/m1n1/boot.bin > "$backup/boot.bin.sha256" 2>/dev/null || true

echo "Backup: $backup"
echo "Btrfs snapshot: $snapshot"

# This is an isolated qualification transaction against the legacy package
# namespace. All five packages and their installed legacy equivalents are
# checked above; pacman must not try to resolve the not-yet-published ROM3
# replacements individually.
pacman -U --noconfirm --ask=4 --nodeps --nodeps \
    --assume-installed uboot-rom3=2026.07.aurora11-1 \
    "${packages[@]}"

# The old linux-aurora package can leave its boot images unowned. The updater
# refuses to guess which device trees such an image needs, so keep the exact
# orphaned files in the transaction backup and remove them from the boot set.
for path in \
    /boot/vmlinuz-linux-aurora \
    /boot/initramfs-linux-aurora.img; do
    [[ ! -e $path ]] || mv "$path" "$backup/"
done

# update-m1n1 deliberately honours the ROM3 emergency guard. Arm only the
# ephemeral boot.bin.next candidate while keeping the guard for future updates.
if [[ -f $guard ]] &&
    grep -Eq '^[[:space:]]*M1N1_UPDATE_DISABLED=[^[:space:]#]+' "$guard"; then
    [[ ! -e $guard_saved ]] || die "guard backup already exists: $guard_saved"
    mv "$guard" "$guard_saved"
    guard_moved=true
fi

log=/var/log/rom3-kernel-53-stage2-$stamp.log
update-m1n1 2>&1 | tee "$log"
restore_guard

if command -v grub-mkconfig >/dev/null && [[ -e /boot/grub/grub.cfg ]]; then
    grub-mkconfig -o /boot/grub/grub.cfg
fi

[[ -f /boot/efi/m1n1/boot.bin.next ]] ||
    die "update-m1n1 did not produce boot.bin.next; keep the current boot.bin"
[[ -f /boot/efi/m1n1/boot.bin.next.json ]] ||
    die "update-m1n1 did not produce the candidate metadata"
grep -q '7.3.0-1-53-ARCH' /boot/efi/m1n1/boot.bin.next.json ||
    die "boot.bin.next does not target kernel 7.3.0-1-53-ARCH"

echo
echo "Kernel 53 candidate is staged; the live boot.bin was kept."
echo "Candidate: /boot/efi/m1n1/boot.bin.next"
echo "Metadata:  /boot/efi/m1n1/boot.bin.next.json"
echo "Backup:    $backup"
echo "Snapshot:  $snapshot"
echo
echo "Reboot, then run:"
echo "  sudo /usr/share/rom3-j613/verify-live-system.sh"

trap - EXIT
