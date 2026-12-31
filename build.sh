#!/bin/sh
# Tiny OS Builder
# Produces a <= 256 MiB hybrid BIOS+UEFI bootable ISO (Rufus-flashable)
# featuring a macOS-inspired Wayland desktop (labwc + top menu bar + floating dock)
# running Chromium on a read-only Alpine Linux SquashFS + ephemeral RAM overlay.
#
# Must be run as root inside Alpine Linux (use Dockerfile or GitHub Actions).

set -eu

ALPINE_VERSION="${ALPINE_VERSION:-3.25}"
ALPINE_MIRROR="${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}"
ARCH="x86_64"
ISO_LABEL="TINYOS"
MAX_ISO_BYTES=$((238 * 1024 * 1024)) # 238 MiB hard cap

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
WORK_DIR="${WORK_DIR:-/tmp/tinyos-build}"
OUT_DIR="${OUT_DIR:-$SCRIPT_DIR/out}"
ROOTFS="$WORK_DIR/rootfs"
INITRD_DIR="$WORK_DIR/initrd"
ISO_DIR="$WORK_DIR/iso"
OUT_ISO="$OUT_DIR/tiny-os.iso"

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: build.sh must be run as root."
    exit 1
fi

echo "==> Installing host build tools..."
apk add --no-cache \
    alpine-base \
    apk-tools \
    squashfs-tools \
    xorriso \
    grub \
    grub-efi \
    grub-bios \
    mtools \
    dosfstools \
    gzip \
    cpio \
    util-linux

echo "==> Preparing clean workspace at $WORK_DIR..."
rm -rf "$WORK_DIR"
mkdir -p "$ROOTFS/etc/apk" "$INITRD_DIR" "$ISO_DIR/boot/grub" "$ISO_DIR/live" "$OUT_DIR"

# Configure Alpine repositories for target rootfs
cat > "$ROOTFS/etc/apk/repositories" <<EOF
${ALPINE_MIRROR}/v${ALPINE_VERSION}/main
${ALPINE_MIRROR}/v${ALPINE_VERSION}/community
EOF

mkdir -p "$ROOTFS/etc/apk/keys"
cp -a /etc/apk/keys/. "$ROOTFS/etc/apk/keys/"

echo "==> Bootstrapping minimal Alpine v${ALPINE_VERSION} rootfs for Tiny OS..."
# apk-tools v3 (Alpine 3.25+) uses --initdb with `add`
apk --root "$ROOTFS" --arch "$ARCH" update || true

# Core packages: macOS-inspired Wayland desktop (labwc + waybar + swaybg + foot) + Chromium
apk --root "$ROOTFS" --arch "$ARCH" add --initdb --no-cache \
    alpine-base \
    busybox-suid \
    openrc \
    linux-lts \
    eudev \
    dbus \
    seatd \
    labwc \
    waybar \
    swaybg \
    foot \
    chromium \
    mesa-dri-gallium \
    mesa-egl \
    mesa-gbm \
    font-dejavu \
    ca-certificates \
    nftables \
    dhcpcd \
    iproute2 \
    util-linux \
    kbd-bkeymaps

# Detect installed kernel version
KVER="$(ls "$ROOTFS/lib/modules" | head -n 1)"
echo "==> Detected kernel version: $KVER"

echo "==> Configuring Tiny OS desktop, hardening, and services..."
cp -a "$SCRIPT_DIR/overlay/etc/." "$ROOTFS/etc/"
cp -a "$SCRIPT_DIR/overlay/usr/." "$ROOTFS/usr/"
chmod +x \
    "$ROOTFS/usr/local/bin/start-browser" \
    "$ROOTFS/usr/local/bin/launch-chromium" \
    "$ROOTFS/usr/local/bin/connect-wifi" \
    "$ROOTFS/etc/skel/.config/labwc/autostart"

# Set hostname & hosts
echo "tinyos" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<EOF
127.0.0.1   localhost tinyos
::1         localhost tinyos
EOF

# Create unprivileged user with access to iGPU, input, and seat
chroot "$ROOTFS" addgroup -S seat 2>/dev/null || true
chroot "$ROOTFS" adduser -D -s /bin/sh -G users browser 2>/dev/null || true
for grp in video render input seat audio; do
    chroot "$ROOTFS" addgroup browser "$grp" 2>/dev/null || true
done

# Copy macOS-style desktop config (labwc theme, top menu bar, floating dock) to user home
mkdir -p "$ROOTFS/home/browser/.config"
cp -a "$ROOTFS/etc/skel/.config/." "$ROOTFS/home/browser/.config/"
chroot "$ROOTFS" chown -R browser:users /home/browser

# Lock root password by default (no remote login)
chroot "$ROOTFS" passwd -l root 2>/dev/null || true

# Enable minimal required OpenRC services
for svc in devfs dmesg mdev hwdrivers; do
    ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/sysinit/$svc" 2>/dev/null || true
done
for svc in udev udev-trigger udev-settle dbus seatd nftables dhcpcd sysctl; do
    ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/default/$svc" 2>/dev/null || true
done

# Auto-launch Tiny OS macOS-inspired Wayland session on tty1
cat > "$ROOTFS/etc/inittab" <<'EOF'
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default

tty1::respawn:/bin/su -l browser -c /usr/local/bin/start-browser

::ctrlaltdel:/sbin/reboot
::shutdown:/sbin/openrc shutdown
EOF

mkdir -p "$ROOTFS/etc/conf.d"
echo 'seatd_opts="-g seat"' > "$ROOTFS/etc/conf.d/seatd"

echo "==> Copying kernel and building minimal initramfs..."
cp "$ROOTFS/boot/vmlinuz-lts" "$ISO_DIR/boot/vmlinuz"

mkdir -p "$INITRD_DIR/bin" "$INITRD_DIR/sbin" "$INITRD_DIR/lib/modules/$KVER" \
         "$INITRD_DIR/dev" "$INITRD_DIR/proc" "$INITRD_DIR/sys" "$INITRD_DIR/run" \
         "$INITRD_DIR/mnt"

cp "$ROOTFS/bin/busybox" "$INITRD_DIR/bin/busybox"
chroot "$INITRD_DIR" /bin/busybox --install -s /bin 2>/dev/null || {
    for cmd in sh mount umount mkdir sleep cat echo cp rm switch_root ls grep head sed ln modprobe depmod; do
        ln -sf busybox "$INITRD_DIR/bin/$cmd"
    done
}

cp "$ROOTFS/sbin/blkid" "$INITRD_DIR/sbin/blkid"
for lib in $(chroot "$ROOTFS" ldd /sbin/blkid 2>/dev/null | awk '{print $3}' | grep '^/'); do
    mkdir -p "$INITRD_DIR$(dirname "$lib")"
    cp -L "$ROOTFS$lib" "$INITRD_DIR$lib"
done
for ld in "$ROOTFS"/lib/ld-musl-*.so.*; do
    cp -L "$ld" "$INITRD_DIR/lib/"
done

MOD_SRC="$ROOTFS/lib/modules/$KVER"
MOD_DST="$INITRD_DIR/lib/modules/$KVER"
for pat in \
    "kernel/drivers/usb/storage" \
    "kernel/drivers/usb/host" \
    "kernel/drivers/usb/common" \
    "kernel/drivers/usb/core" \
    "kernel/drivers/scsi" \
    "kernel/fs/squashfs" \
    "kernel/fs/overlayfs" \
    "kernel/fs/isofs" \
    "kernel/fs/fat" \
    "kernel/fs/nls" \
    "kernel/drivers/block/loop.ko*"
do
    if [ -e "$MOD_SRC/$pat" ]; then
        mkdir -p "$MOD_DST/$(dirname "$pat")"
        cp -a "$MOD_SRC/$pat" "$MOD_DST/$pat"
    fi
done
cp "$MOD_SRC"/modules.* "$MOD_DST/" 2>/dev/null || true

cp "$SCRIPT_DIR/overlay/init" "$INITRD_DIR/init"
chmod +x "$INITRD_DIR/init"

(cd "$INITRD_DIR" && find . | cpio -H newc -o 2>/dev/null | gzip -9 > "$ISO_DIR/boot/initrd.img")

echo "==> Aggressively stripping unnecessary files to fit under 238 MiB..."
rm -rf "$ROOTFS/boot"/*

# Remove huge linux-firmware blobs (easily 500-800 MB of already-compressed files!)
rm -rf "$ROOTFS/lib/firmware"/*

if [ -d "$ROOTFS/usr/lib/chromium/locales" ]; then
    find "$ROOTFS/usr/lib/chromium/locales" -type f ! -name 'en-US.pak' -delete
fi

rm -rf \
    "$ROOTFS/usr/share/doc" \
    "$ROOTFS/usr/share/man" \
    "$ROOTFS/usr/share/info" \
    "$ROOTFS/usr/share/locale" \
    "$ROOTFS/usr/share/gtk-doc" \
    "$ROOTFS/usr/share/gir-1.0" \
    "$ROOTFS/usr/share/misc" \
    "$ROOTFS/usr/include" \
    "$ROOTFS/var/cache/apk"/* \
    "$ROOTFS/tmp"/* \
    "$ROOTFS/usr/lib/gstreamer-1.0" \
    "$ROOTFS/lib/modules/$KVER/kernel/sound" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/media" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/bluetooth" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/infiniband" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/gpu/drm/nouveau" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/gpu/drm/xe" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/wireless" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/staging" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/scsi/qla*" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/scsi/lpfc" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/scsi/bfa" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/scsi/mpt3sas" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/mellanox" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/qlogic" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/broadcom" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/marvell" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/chelsio" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/cisco" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/netronome" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/pensando" \
    "$ROOTFS/lib/modules/$KVER/kernel/drivers/net/ethernet/solarflare" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/ceph" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/cifs" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/nfs" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/nfsd" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/btrfs" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/xfs" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/ocfs2" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/gfs2" \
    "$ROOTFS/lib/modules/$KVER/kernel/fs/f2fs" \
    "$ROOTFS/lib/modules/$KVER/kernel/net/ceph" \
    "$ROOTFS/lib/modules/$KVER/kernel/net/mac80211" \
    "$ROOTFS/lib/modules/$KVER/kernel/net/wireless"

echo "==> Top 15 largest files in /usr/lib:"
find "$ROOTFS/usr/lib" -type f -exec du -h {} + 2>/dev/null | sort -hr | head -n 15

echo "==> Top 15 largest directories in rootfs (after stripping):"
du -xhd 3 "$ROOTFS" 2>/dev/null | sort -hr | head -n 15

echo "==> Compressing Tiny OS rootfs with SquashFS (xz + x86 BCJ filter)..."
mksquashfs "$ROOTFS" "$ISO_DIR/live/filesystem.squashfs" \
    -comp xz \
    -Xbcj x86 \
    -b 1M \
    -noappend

echo "==> Writing GRUB bootloader configuration..."
cat > "$ISO_DIR/boot/grub/grub.cfg" <<EOF
set timeout=3
set default=0

menuentry "Tiny OS (Run in RAM - unplug USB after boot)" {
    linux /boot/vmlinuz quiet loglevel=3 toram bootlabel=${ISO_LABEL}
    initrd /boot/initrd.img
}

menuentry "Tiny OS (Low RAM mode - stream read-only from USB)" {
    linux /boot/vmlinuz quiet loglevel=3 bootlabel=${ISO_LABEL}
    initrd /boot/initrd.img
}
EOF

echo "==> Building hybrid BIOS+UEFI bootable ISO..."
grub-mkrescue \
    -o "$OUT_ISO" \
    "$ISO_DIR" \
    -- -volid "$ISO_LABEL"

echo ""
echo "========================================"
echo "  Tiny OS Build Size Breakdown"
echo "========================================"
ls -lh "$ISO_DIR/boot/vmlinuz" "$ISO_DIR/boot/initrd.img" "$ISO_DIR/live/filesystem.squashfs" "$OUT_ISO"
echo ""

ISO_BYTES="$(stat -c%s "$OUT_ISO")"
ISO_MB=$((ISO_BYTES / 1024 / 1024))
echo "Final ISO size: ${ISO_MB} MiB (${ISO_BYTES} bytes) / 238 MiB limit"

sha256sum "$OUT_ISO" > "$OUT_ISO.sha256"
echo "SHA-256 written to: $OUT_ISO.sha256"

if [ "$ISO_BYTES" -gt "$MAX_ISO_BYTES" ]; then
    echo ""
    echo "ERROR: Final ISO exceeds the 238 MiB limit!"
    exit 1
fi

echo ""
echo "SUCCESS: $OUT_ISO fits within 238 MiB and is ready to flash with Rufus!"
