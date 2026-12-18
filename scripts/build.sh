#!/usr/bin/env bash
# Reproducible build: Skyworth SK-D847N / SK-D849N firmware based on coolsnowwolf/lede.
#
# Why lede instead of fxfall/ZWRT:
#   coolsnowwolf/lede already carries the full ZTE ZX279133 target (Linux 7.3),
#   including PCIe / WOE / NPU / SQM / PON support in its own patches-7.3 and dtsi.
#   So we only layer the two Skyworth board profiles + their base-files on top.
#   The old ZWRT-only PCIe patches (0001-config, 246, 247, pcie-zx279133.c,
#   modules.mk mt7915e-intree) are NOT used here because they would conflict with
#   lede's own 242-pci-zx279133-pcie.patch / 110-pinctrl-pcie / official mt76.
#
# Usage (in GitHub Actions): DEVICE=sk-d847n or DEVICE=sk-d849n ./scripts/build.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/lede}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"

# ---- device selection ----
DEVICE="${DEVICE:-sk-d847n}"
case "$DEVICE" in
  sk-d847n|sk-d849n) ;;
  *) echo "ERROR: DEVICE must be sk-d847n or sk-d849n (got: $DEVICE)" >&2; exit 1 ;;
esac

LEDE_REPO="${LEDE_REPO:-https://github.com/coolsnowwolf/lede.git}"
LEDE_COMMIT="${LEDE_COMMIT:-master}"      # pin to a commit SHA here for reproducibility
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$(dirname "$WORK_DIR")" "$OUT_DIR"

echo "==> Preparing lede source ($LEDE_REPO @ $LEDE_COMMIT) for $DEVICE ..."
if [ ! -d "$WORK_DIR/.git" ]; then
    DL_CACHE_SAVED=""
    if [ -d "$WORK_DIR" ]; then
        if [ -d "$WORK_DIR/dl" ]; then
            DL_CACHE_SAVED="${WORK_DIR}.dlcache"
            rm -rf "$DL_CACHE_SAVED"
            mv "$WORK_DIR/dl" "$DL_CACHE_SAVED"
        fi
        rm -rf "$WORK_DIR"
    fi
    git clone --depth 1 "$LEDE_REPO" "$WORK_DIR"
    if [ -n "$DL_CACHE_SAVED" ] && [ -d "$DL_CACHE_SAVED" ]; then
        mv "$DL_CACHE_SAVED" "$WORK_DIR/dl"
    fi
fi

git -C "$WORK_DIR" fetch --depth 1 origin "$LEDE_COMMIT"
git -C "$WORK_DIR" checkout -f "$LEDE_COMMIT"
git -C "$WORK_DIR" clean -fd -e dl -e .ccache

# ---- apply the chosen device's overlay (DTS + board profile + base-files) ----
echo "==> Copying $DEVICE overlay ..."
cp -a "$ROOT_DIR/devices/$DEVICE/overlay/." "$WORK_DIR/"

# GitHub web-upload drops the executable bit. Restore +x for hotplug/init scripts
# that procd executes directly (GPIO button/LED default scripts need this too).
echo "==> Restoring executable bits on overlay scripts ..."
SMP_BASE="$WORK_DIR/target/linux/zte/zx279133/base-files/etc"
for f in \
    "$SMP_BASE/hotplug.d/net/30-$DEVICE-rps" \
    "$SMP_BASE/init.d/$DEVICE-smp" \
    "$SMP_BASE/uci-defaults/99-$DEVICE-smp" \
    "$SMP_BASE/uci-defaults/99-zz-$DEVICE-network" \
    "$SMP_BASE/uci-defaults/99-zz-$DEVICE-language" \
    "$SMP_BASE/hotplug.d/firmware/11-mt7916-caldata"
do
    if [ -f "$f" ]; then
        chmod +x "$f" && echo "    +x: $(basename "$f")"
    fi
done

cd "$WORK_DIR"

echo "==> Updating and installing feeds ..."
./scripts/feeds update -a
./scripts/feeds install -a

# ---- LuCI cosmetic fix 1: mobile "Really switch protocol?" confirm button ----
# Root cause: interfaces.js builds the confirm button depends against uci.get(proto),
# but the protocol dropdown falls back to default 'none' during mobile JS init,
# so 'none' != saved proto -> button stays visible. Fix: dropdown defaults to the
# interface's actual saved proto. Cosmetic only - no network/WOE/config change.
echo "==> Patching LuCI interfaces.js (auto-detect current protocol) ..."
IFACE_JS="$WORK_DIR/feeds/luci/modules/luci-mod-network/htdocs/luci-static/resources/view/network/interfaces.js"
if [ -f "$IFACE_JS" ] && grep -q "proto_select.default = 'none';" "$IFACE_JS"; then
    sed -i "s/proto_select.default = 'none';/proto_select.default = uci.get('network', s.section, 'proto') || 'none';/" "$IFACE_JS"
    echo "    OK: patched $IFACE_JS"
else
    echo "    WARN: interfaces.js not found or upstream changed; skip (cosmetic only, safe)"
fi

# ---- LuCI cosmetic fix 2: append build date/time to Firmware Version ----
# No here-doc on purpose (web-upload truncation once broke bash parsing here).
echo "==> Appending build date/time to LuCI Firmware Version ..."
STATUS_JS="$WORK_DIR/feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
BUILD_STAMP="$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M') CST"
if [ -f "$STATUS_JS" ] && grep -q "\[firmware, luciversion.branch\]" "$STATUS_JS"; then
    sed -i "s|\[firmware, luciversion\.branch\]\.filter(Boolean)\.join(' / ')|& + ' (Build $BUILD_STAMP)'|" "$STATUS_JS"
    echo "    OK: firmware version now ends with (Build $BUILD_STAMP)"
else
    echo "    WARN: 10_system.js render pattern not found or file missing; skip (cosmetic only)"
fi

# ---- configure ----
echo "==> Configuring $DEVICE ..."
cp "$ROOT_DIR/defconfigs/$DEVICE" "$WORK_DIR/.config"
rm -rf tmp
make defconfig

# ---- build ----
echo "==> Building ($JOBS jobs) ..."
make -j"$JOBS"

# ---- collect artifacts ----
find_img() {
    find "$WORK_DIR/bin/targets/zte/zx279133" -type f -name "$1" | head -n1
}
[ -n "$(find_img '*-initramfs.itb')" ] || { echo "ERROR: initramfs.itb not found" >&2; exit 1; }
[ -n "$(find_img '*-squashfs-sysupgrade.bin')" ] || { echo "ERROR: sysupgrade.bin not found" >&2; exit 1; }

cp "$(find_img '*-initramfs.itb')"        "$OUT_DIR/$DEVICE-initramfs.itb"
cp "$(find_img '*-squashfs-sysupgrade.bin')" "$OUT_DIR/$DEVICE-sysupgrade.bin"
cp "$(find_img '*.manifest')"             "$OUT_DIR/$DEVICE.manifest"

(
    cd "$OUT_DIR"
    sha256sum "$DEVICE-initramfs.itb" "$DEVICE-sysupgrade.bin" "$DEVICE.manifest" > "$DEVICE.SHA256SUMS"
)

echo "==> Build complete for $DEVICE. Outputs in $OUT_DIR:"
ls -lh "$OUT_DIR/$DEVICE"* 
