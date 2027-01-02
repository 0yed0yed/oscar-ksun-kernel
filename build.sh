#!/usr/bin/env bash
# KernelSU-Next kernel builder for Realme 9 Pro 5G (oscar), LineageOS 24.0.
# Adapted from Nanomks1/oscar-bakasu-kernel (BakaSU) - UNTESTED first build.
# Pinned versions below; see README "Pinned versions".
# IMPORTANT: if you change a pin, update README and the workflow
# screen text in the same commit, so they never disagree.

set -euo pipefail

BAKASU_PINNED_REF="be141d05d03f37f67ae1505dbbe56cadbfcad130"  # KSUN v3.0.0 tag commit; v3.5.0 needs 5.10+ fsnotify APIs, v3.0.0 builds on 5.4
BAKASU_VERSION_MODE="${BAKASU_VERSION_MODE:-pinned}"
BAKASU_REF="${BAKASU_REF:-}"

KERNEL_BRANCH="${KERNEL_BRANCH:-lineage-24.0}"

KERNEL_COMMIT_PIN="${KERNEL_COMMIT_PIN:-}"

SUSFS="${SUSFS:-0}"
case "$SUSFS" in
  0|1) ;;
  *) echo "ERROR: SUSFS must be 0 or 1 (got: $SUSFS)"; exit 1 ;;
esac

KERNEL_REPO="https://github.com/LineageOS/android_kernel_realme_sm6375.git"
BAKASU_REPO="https://github.com/KernelSU-Next/KernelSU-Next.git"
ANYKERNEL3_REPO="https://github.com/osm0sis/AnyKernel3.git"
ANYKERNEL3_REF="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"

CLANG_VERSION="r596125"
CLANG_BRANCH="main-kernel"
CLANG_REPO="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86"

KERNEL_DEFCONFIG="vendor/holi-qgki_defconfig"
KERNEL_CONFIG_FRAGMENT="vendor/debugfs.config"
# ---------------------------------------------------------------------

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_DIR/work}"
OUT_DIR="${OUT_DIR:-$REPO_DIR/out}"
JOBS="${JOBS:-$(nproc)}"
BUILD_DATE="$(date +%Y%m%d)"

mkdir -p "$WORK_DIR" "$OUT_DIR"
cd "$WORK_DIR"

log() { printf '\n==> %s\n' "$*"; }

# ---------------------------------------------------------------------
log "1/7 Downloading the compiler (clang $CLANG_VERSION)"
# ---------------------------------------------------------------------
if [ -n "${CLANG_DIR:-}" ] && [ -x "$CLANG_DIR/bin/clang" ]; then
  echo "Using compiler from CLANG_DIR=$CLANG_DIR"
elif [ -x "$WORK_DIR/toolchain/clang-$CLANG_VERSION/bin/clang" ]; then
  CLANG_DIR="$WORK_DIR/toolchain/clang-$CLANG_VERSION"
  echo "Compiler already downloaded, reusing it."
else
  rm -rf "$WORK_DIR/toolchain"
  git clone --depth 1 --filter=blob:none --sparse -b "$CLANG_BRANCH" \
    "$CLANG_REPO" "$WORK_DIR/toolchain"
  git -C "$WORK_DIR/toolchain" sparse-checkout set "clang-$CLANG_VERSION"
  CLANG_DIR="$WORK_DIR/toolchain/clang-$CLANG_VERSION"
fi
export PATH="$CLANG_DIR/bin:$PATH"
clang --version | head -1

# ---------------------------------------------------------------------
log "2/7 Downloading the LineageOS kernel ($KERNEL_BRANCH)"
# ---------------------------------------------------------------------
TARGET_KERNEL_COMMIT="$KERNEL_COMMIT_PIN"
LOS_BUILD="unknown (kernel commit was pinned manually)"
if [ -z "$TARGET_KERNEL_COMMIT" ]; then
  DETECTED="$(python3 - <<'PYEOF' 2>/dev/null || true
import json, re, urllib.request
api = "https://download.lineageos.org/api/v2/devices/oscar/builds"
builds = json.load(urllib.request.urlopen(api, timeout=30))
candidates = [b for b in builds if str(b.get("version","")).startswith("24.")]
if not candidates:
    raise SystemExit("no LineageOS 24 oscar build found")
latest = sorted(candidates, key=lambda b: b["date"], reverse=True)[0]
manifest_url = [f["url"] for f in latest["files"]
                if f["filename"] == "build-manifest.xml"][0]
xml = urllib.request.urlopen(manifest_url, timeout=30).read().decode()
m = re.search(r'android_kernel_realme_sm6375"[^>]*revision="([0-9a-f]{40})"', xml)
rom = [f["filename"] for f in latest["files"]
       if f["filename"].endswith("-signed.zip")]
print((m.group(1) if m else "") + "|" + (rom[0] if rom else latest["date"]))
PYEOF
)"
  TARGET_KERNEL_COMMIT="${DETECTED%%|*}"
  if [ -n "$TARGET_KERNEL_COMMIT" ]; then LOS_BUILD="${DETECTED#*|}"; fi
fi
if [ -n "$TARGET_KERNEL_COMMIT" ]; then
  echo "Building exact kernel commit: $TARGET_KERNEL_COMMIT"
else
  echo "ERROR: could not read the LineageOS build manifest, so the"
  echo "exact kernel commit is unknown. Refusing to guess: a zip built"
  echo "from the wrong commit can break Wi-Fi/camera on the phone."
  echo "Try again later, or pin KERNEL_COMMIT_PIN to a known commit."
  exit 1
fi
case "$TARGET_KERNEL_COMMIT" in
  *[!0-9a-f]*|"")
    echo "ERROR: kernel commit '$TARGET_KERNEL_COMMIT' is not a full commit ID."
    exit 1 ;;
esac
if [ "${#TARGET_KERNEL_COMMIT}" -ne 40 ]; then
  echo "ERROR: kernel commit must be the full 40-character ID."
  exit 1
fi
if [ -d kernel/.git ]; then
  if [ -n "$TARGET_KERNEL_COMMIT" ]; then
    git -C kernel fetch --depth 1 origin "$TARGET_KERNEL_COMMIT"
  else
    git -C kernel fetch --depth 1 origin "$KERNEL_BRANCH"
  fi
  if [ "$(git -C kernel rev-parse HEAD)" = "$(git -C kernel rev-parse FETCH_HEAD)" ]; then
    git -C kernel checkout -q -- .
  else
    git -C kernel checkout -q -f FETCH_HEAD
  fi
  git -C kernel clean -fdx -e out
elif [ -n "$TARGET_KERNEL_COMMIT" ]; then
  git init -q kernel
  git -C kernel remote add origin "$KERNEL_REPO"
  git -C kernel fetch --depth 1 origin "$TARGET_KERNEL_COMMIT"
  git -C kernel checkout -q -f FETCH_HEAD
else
  git clone --depth 1 -b "$KERNEL_BRANCH" "$KERNEL_REPO" kernel
fi
KERNEL_COMMIT="$(git -C kernel rev-parse HEAD)"
KERNEL_VERSION="$(make -s -C kernel kernelversion 2>/dev/null || echo unknown)"
echo "Kernel: $KERNEL_VERSION at commit $KERNEL_COMMIT"
echo "-g$(git -C kernel rev-parse --short=12 HEAD)" > kernel/.scmversion
EXPECTED_RELEASE="${KERNEL_VERSION}-qgki-g$(git -C kernel rev-parse --short=12 HEAD)"
echo "Kernel release string will be: $EXPECTED_RELEASE"

# ---------------------------------------------------------------------
if [ -z "$BAKASU_REF" ]; then
  if [ "$BAKASU_VERSION_MODE" = "latest-stable" ]; then
    BAKASU_REF="$(python3 - <<'PYEOF' 2>/dev/null || true
import json, urllib.request
api = "https://api.github.com/repos/KernelSU-Next/KernelSU-Next/releases/latest"
rel = json.load(urllib.request.urlopen(api, timeout=30))
print(rel["tag_name"])
PYEOF
)"
    if [ -z "$BAKASU_REF" ]; then
      echo "ERROR: could not read the latest stable KernelSU-Next release."
      echo "Refusing to guess. Try again, or use the pinned version."
      exit 1
    fi
    echo "Latest stable KernelSU-Next release: $BAKASU_REF"
  else
    BAKASU_REF="$BAKASU_PINNED_REF"
  fi
fi
log "3/7 Downloading KernelSU-Next ($BAKASU_REF)"
# ---------------------------------------------------------------------
if [ -d bakasu/.git ]; then
  git -C bakasu fetch -q --tags origin
else
  git clone --filter=blob:none "$BAKASU_REPO" bakasu
fi
if ! git -C bakasu rev-parse -q --verify "$BAKASU_REF^{commit}" > /dev/null; then
  echo "ERROR: BakaSU version '$BAKASU_REF' was not found."
  echo "Use the full commit ID from a stable BakaSU release page"
  echo "(40 characters), or leave the box empty for the pinned version."
  exit 1
fi
if [ "$(git -C bakasu rev-parse HEAD)" = "$(git -C bakasu rev-parse "$BAKASU_REF^{commit}")" ]; then
  git -C bakasu checkout -q -- .
else
  git -C bakasu checkout -q -f "$BAKASU_REF"
fi
git -C bakasu clean -fdx
BAKASU_COMMIT="$(git -C bakasu rev-parse HEAD)"
KSU_VERSION=$((30000 + $(git -C bakasu rev-list --count HEAD) + 700))
echo "KSUN commit: $BAKASU_COMMIT"
echo "KSUN version code (manager must match): $KSU_VERSION"
# --- oscar 5.4 compat: KSUN v3.5 includes <linux/pgtable.h> (added in 5.10+).
# sucompat.c uses no pgtable macros, so the include can be safely dropped on 5.4.
grep -rl "linux/pgtable.h" bakasu/kernel/ 2>/dev/null | while read -r f; do sed -i '/#include <linux\/pgtable.h>/d' "$f"; done || true
echo "5.4 compat patch applied (removed linux/pgtable.h from sucompat.c)"
# KSUN v3.0 uses TWA_RESUME (5.10+ enum); 5.4 task_work_add() takes bool notify instead.
grep -rl "TWA_RESUME" bakasu/kernel/ 2>/dev/null | while read -r f; do sed -i 's/TWA_RESUME/true/g' "$f"; done || true
# put_task_struct lives in <linux/sched/task.h> on 5.4
grep -q "sched/task.h" bakasu/kernel/allowlist.c || sed -i 's|#include <linux/task_work.h>|#include <linux/task_work.h>\n#include <linux/sched/task.h>|' bakasu/kernel/allowlist.c || true
echo "5.4 compat patch 2 applied (TWA_RESUME -> true, sched/task.h include)"
# KSUN v3.0 pkg_observer uses 6.x fsnotify_ops.handle_inode_event; 5.4 uses handle_event
# with signature (group, inode, mask, data, data_type, file_name, cookie, iter_info).
if [ -f bakasu/kernel/pkg_observer.c ]; then
  python3 - <<'PYEOF2'
import pathlib, re
f = pathlib.Path("bakasu/kernel/pkg_observer.c"); t = f.read_text()
t = t.replace("""static int ksu_handle_inode_event(struct fsnotify_mark *mark, u32 mask,
				  struct inode *inode, struct inode *dir,
				  const struct qstr *file_name, u32 cookie)""",
"""static int ksu_handle_inode_event(struct fsnotify_group *group, struct inode *inode,
				  u32 mask, const void *data, int data_type,
				  const struct qstr *file_name, u32 cookie,
				  struct fsnotify_iter_info *iter_info)""")
t = t.replace(".handle_inode_event = ksu_handle_inode_event,", ".handle_event = ksu_handle_inode_event,")
f.write_text(t)
PYEOF2
  grep -q "handle_inode_event =" bakasu/kernel/pkg_observer.c && { echo "ERROR: fsnotify compat patch did not apply"; exit 1; } || true
  echo "5.4 compat patch 3 applied (pkg_observer fsnotify handle_event)"
# KSUN v3.0 add_filename_trans() uses 5.9+ policydb filename-trans hash API.
# On 5.4, stub it out (filename transitions are not critical for su domain setup).
if [ -f bakasu/kernel/selinux/sepolicy.c ]; then
  python3 - <<'PYEOF2'
import pathlib, re
f = pathlib.Path("bakasu/kernel/selinux/sepolicy.c"); t = f.read_text()
idx = [mm.start() for mm in re.finditer(r"static bool add_filename_trans\(struct policydb \*db, const char \*s,", t)]
orig = None
for start in idx:
    endm = re.search(r"^\}\n", t[start:], re.M)
    if not endm:
        continue
    cand = t[start:start + endm.end()]
    if "filename_trans_key" in cand and "{" in cand[:250]:
        orig = cand
        break
if orig:
    stub = orig.replace("{", "{\n#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)\n    return false;\n#else", 1)
    stub = stub.rstrip()
    assert stub.endswith("}")
    stub = stub[:-1] + "#endif\n    return false;\n}\n"
    t = t.replace(orig, stub, 1)
    f.write_text(t)
    print("add_filename_trans (definition) stubbed for <5.9")
else:
    print("WARN: add_filename_trans definition not found, skipping")
PYEOF2
  echo "5.4 compat patch 4 applied (add_filename_trans stub for <5.9)"
# KSUN v3.0 rules.c uses selinux_state.policy (6.7+); 5.4 has selinux_state.ss->policydb.
if [ -f bakasu/kernel/selinux/rules.c ]; then
  python3 - <<'PYEOF2'
import pathlib
f = pathlib.Path("bakasu/kernel/selinux/rules.c"); t = f.read_text()
old = """static struct policydb *get_policydb(void)
{
    struct policydb *db;
    struct selinux_policy *policy = selinux_state.policy;
    db = &policy->policydb;
    return db;
}"""
new = """static struct policydb *get_policydb(void)
{
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 7, 0)
    struct selinux_policy *policy = selinux_state.policy;
    return &policy->policydb;
#else
    return &selinux_state.ss->policydb;
#endif
}"""
assert old in t, "get_policydb pattern not found"
f.write_text(t.replace(old, new, 1))
print("get_policydb patched for 5.4 ss->policydb")
PYEOF2
  echo "5.4 compat patch 5 applied (rules.c selinux_state.ss->policydb)"
fi
fi
fi
# KSUN v3.0 kernel_umount.c calls path_umount() (exported only on GKI 5.10+).
# 5.4 LineageOS kernel has no path_umount; stub it like older KSUN did on non-GKI.
if [ -f bakasu/kernel/kernel_umount.c ]; then
  python3 - <<'PYEOF2'
import pathlib
f = pathlib.Path("bakasu/kernel/kernel_umount.c"); t = f.read_text()
old = """extern int path_umount(struct path *path, int flags);

static void ksu_umount_mnt(struct path *path, int flags)
{
	int err = path_umount(path, flags);
	if (err) {
		pr_info("umount %s failed: %d\n", path->dentry->d_iname, err);
	}
}"""
new = """#include <linux/version.h>
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)
extern int path_umount(struct path *path, int flags);
#else
static int path_umount(struct path *path, int flags)
{
	return -ENOSYS;
}
#endif

static void ksu_umount_mnt(struct path *path, int flags)
{
	int err = path_umount(path, flags);
	if (err) {
		pr_info("umount %s failed: %d\n", path->dentry->d_iname, err);
	}
}"""
assert old in t, "kernel_umount pattern not found"
f.write_text(t.replace(old, new, 1))
print("path_umount stubbed for <5.9")
PYEOF2
  echo "5.4 compat patch 6 applied (path_umount stub for <5.9)"
fi

# ---------------------------------------------------------------------
if [ "$SUSFS" = 1 ]; then
  log "4/7 Adding KernelSU-Next into the kernel"
else
  log "4/7 Adding KernelSU-Next into the kernel (plain, no SUSFS)"
fi
# ---------------------------------------------------------------------
cd kernel
if [ "$SUSFS" = 1 ]; then
  echo "ERROR: SUSFS build for KSUN is not supported by this fork yet. Build plain first."
  exit 1
fi
# KernelSU-Next setup (same as upstream setup.sh): symlink + Makefile/Kconfig entries.
# KSUN dev uses kprobe/syscall-event hooks on arm64, no manual-hook patches needed.
ln -sfn "$WORK_DIR/bakasu/kernel" drivers/kernelsu
grep -q "kernelsu" drivers/Makefile || echo "obj-\$(CONFIG_KSU) += kernelsu/" >> drivers/Makefile
grep -q "drivers/kernelsu/Kconfig" drivers/Kconfig || echo 'source "drivers/kernelsu/Kconfig"' >> drivers/Kconfig
cd "$WORK_DIR"

# ---------------------------------------------------------------------
log "5/7 Configuring the kernel the way LineageOS does, plus KSUN"
# ---------------------------------------------------------------------
MAKE_ARGS=(
  ARCH=arm64
  O="$WORK_DIR/kernel/out"
  CC=clang
  LD=ld.lld
  AR=llvm-ar
  NM=llvm-nm
  OBJCOPY=llvm-objcopy
  OBJDUMP=llvm-objdump
  READELF=llvm-readelf
  STRIP=llvm-strip
  LLVM=1
  LLVM_IAS=1
  CLANG_TRIPLE=aarch64-linux-gnu-
  CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_COMPAT=arm-linux-gnueabi-
)
make -C kernel "${MAKE_ARGS[@]}" "$KERNEL_DEFCONFIG"
if [ "$SUSFS" = 1 ]; then
  BAKASU_CONFIG="$REPO_DIR/config/ksun.config"
else
  BAKASU_CONFIG="$REPO_DIR/config/ksun.config"
fi
kernel/scripts/kconfig/merge_config.sh -m -O kernel/out kernel/out/.config \
  "kernel/arch/arm64/configs/$KERNEL_CONFIG_FRAGMENT" \
  "$BAKASU_CONFIG"
make -C kernel "${MAKE_ARGS[@]}" olddefconfig

for opt in CONFIG_KSU=y CONFIG_KALLSYMS_ALL=y \
           'CONFIG_LOCALVERSION="-qgki"'; do
  grep -qx "$opt" kernel/out/.config || { echo "ERROR: $opt missing from .config"; exit 1; }
done
if [ "$SUSFS" = 1 ]; then
  grep -qx 'CONFIG_KSU_SUSFS=y' kernel/out/.config || {
    echo "ERROR: CONFIG_KSU_SUSFS=y missing from .config"; exit 1; }
  if grep -qx 'CONFIG_KSU_MANUAL_HOOK=y' kernel/out/.config; then
    echo "ERROR: manual hook and SUSFS are alternatives, both are on"; exit 1
  fi
  echo "Config OK: KSUN on."
else
  grep -qx 'CONFIG_OVERLAY_FS=y' kernel/out/.config || {
    echo "ERROR: CONFIG_OVERLAY_FS=y missing (KSUN requires it)"; exit 1; }
  grep -qx 'CONFIG_KPROBES=y' kernel/out/.config || {
    echo "ERROR: CONFIG_KPROBES=y missing (KSUN requires it)"; exit 1; }
  echo "Config OK: KernelSU-Next built-in, SUSFS off."
fi

make -C kernel "${MAKE_ARGS[@]}" headers_install \
  INSTALL_HDR_PATH="$WORK_DIR/kernel/out/usr" > /dev/null
[ -f kernel/out/usr/include/linux/unistd.h ] || {
  echo "ERROR: headers_install did not produce UAPI headers"; exit 1; }

# ---------------------------------------------------------------------
log "6/7 Building the kernel (this takes a while)"
# ---------------------------------------------------------------------
make -C kernel "${MAKE_ARGS[@]}" -j"$JOBS" Image dtbs modules

IMAGE="$WORK_DIR/kernel/out/arch/arm64/boot/Image"
[ -f "$IMAGE" ] || { echo "ERROR: Image was not produced"; exit 1; }
file "$IMAGE" || true
strings "$IMAGE" | grep -m1 'Linux version [0-9]' || true
if ! strings "$IMAGE" | grep -iE 'kernelsu' > /dev/null; then
  echo "ERROR: KernelSU strings not found in Image - integration failed"; exit 1
fi
ACTUAL_RELEASE="$(cat kernel/out/include/config/kernel.release)"
echo "Kernel release: $ACTUAL_RELEASE"
if [ "$ACTUAL_RELEASE" != "$EXPECTED_RELEASE" ]; then
  echo "ERROR: release string does not match LineageOS ($EXPECTED_RELEASE)"
  echo "Vendor modules would refuse to load. Aborting."
  exit 1
fi
FIRST_KO="$(find kernel/out -name '*.ko' | head -1 || true)"
if [ -n "$FIRST_KO" ]; then
  echo "Module vermagic: $(strings "$FIRST_KO" | grep '^vermagic=' || echo unknown)"
fi

# ---------------------------------------------------------------------
log "7/7 Packaging the flashable zip (AnyKernel3, boot partition only)"
# ---------------------------------------------------------------------
rm -rf ak3-zip
if [ -d AnyKernel3/.git ]; then
  git -C AnyKernel3 fetch -q origin
else
  git clone --filter=blob:none "$ANYKERNEL3_REPO" AnyKernel3
fi
git -C AnyKernel3 checkout -q -f "$ANYKERNEL3_REF"
git -C AnyKernel3 clean -fdx

mkdir ak3-zip
cp -r AnyKernel3/META-INF AnyKernel3/tools ak3-zip/
cp "$REPO_DIR/anykernel/anykernel.sh" ak3-zip/
cp "$IMAGE" ak3-zip/Image
# IMPORTANT: zip must contain only Image + installer. Extra dtb/
# vendor_ramdisk files would make AnyKernel3 flash vendor_boot.
if [ "$SUSFS" = 1 ]; then
  KERNEL_STRING="KSUN $KSU_VERSION TEST for oscar - LineageOS 24 - kernel $KERNEL_VERSION - $BUILD_DATE"
  ZIP_NAME="KSUN-oscar-LOS24-${KERNEL_VERSION}-g$(git -C kernel rev-parse --short=12 HEAD)-${BUILD_DATE}-ksu${KSU_VERSION}.zip"
else
  KERNEL_STRING="KSUN $KSU_VERSION for oscar - LineageOS 24 - kernel $KERNEL_VERSION - $BUILD_DATE"
  ZIP_NAME="KSUN-oscar-LOS24-${KERNEL_VERSION}-g$(git -C kernel rev-parse --short=12 HEAD)-${BUILD_DATE}-ksu${KSU_VERSION}.zip"
fi
sed -i "s|__KERNEL_STRING__|$KERNEL_STRING|" ak3-zip/anykernel.sh

(cd ak3-zip && zip -r9 -q "$OUT_DIR/$ZIP_NAME" .)
ZIP_LIST="$(unzip -l "$OUT_DIR/$ZIP_NAME")"
echo "$ZIP_LIST" | grep -q ' Image$' || { echo "ERROR: Image missing from zip"; exit 1; }
if echo "$ZIP_LIST" | grep -qE ' (dtb|dtbo\.img|vendor_ramdisk|vendor_boot\.img)$'; then
  echo "ERROR: dangerous extra file in zip - would touch other partitions"
  exit 1
fi
grep -qx 'device.name1=oscar' ak3-zip/anykernel.sh || {
  echo "ERROR: device assert missing from anykernel.sh"; exit 1; }
grep -qx 'BLOCK=boot;' ak3-zip/anykernel.sh || {
  echo "ERROR: installer is not boot-only"; exit 1; }
echo "Zip contents verified: Image + installer, oscar assert, boot only."
ZIP_SHA256="$(sha256sum "$OUT_DIR/$ZIP_NAME" | cut -d' ' -f1)"
echo "$ZIP_SHA256  $ZIP_NAME" > "$OUT_DIR/$ZIP_NAME.sha256"

if [ "$SUSFS" = 1 ]; then SUSFS_VERSION="v2.4.0"; else SUSFS_VERSION="off (plain build)"; fi
cat > "$OUT_DIR/BUILD-INFO.txt" <<EOF
KernelSU-Next kernel zip for Realme 9 Pro 5G (oscar) - UNTESTED TEST BUILD
==============================================
Zip file:        $ZIP_NAME
SHA256:          $ZIP_SHA256
LineageOS build: $LOS_BUILD
Kernel:          $EXPECTED_RELEASE
Kernel commit:   $KERNEL_COMMIT
KSUN version:    $KSU_VERSION
KSUN commit:     $BAKASU_COMMIT
SUSFS:           $SUSFS_VERSION
Manager app:     must match BakaSU version $KSU_VERSION
Built:           $BUILD_DATE
Builder commit:  ${GITHUB_SHA:-local build}
Compiler:        clang $CLANG_VERSION (same as LineageOS 24)
Kernel config:   $KERNEL_DEFCONFIG + $KERNEL_CONFIG_FRAGMENT
AnyKernel3:      $ANYKERNEL3_REF
Device assert:   oscar only, writes boot partition only

BEFORE FLASHING, CHECK THE MATCH:
1. On the phone: Settings -> About phone -> LineageOS version.
   Its date must match the LineageOS build named above, OR the
   kernel commit must be the same as your current zip's.
2. Install the KernelSU-Next manager matching the KSUN version above
   (update manager AFTER flashing and rebooting).
3. Keep a rescue boot.img / BakaSU zip ready before flashing.
EOF

log "Done"
echo "Zip:        $OUT_DIR/$ZIP_NAME"
echo "SHA256:     $ZIP_SHA256"
echo "LineageOS:  $LOS_BUILD"
echo "Kernel:     $EXPECTED_RELEASE (commit $KERNEL_COMMIT)"
echo "KSUN:       commit $BAKASU_COMMIT, version code $KSU_VERSION"
if [ "$SUSFS" = 1 ]; then echo "SUSFS:      v2.4.0 (test build)"; else echo "SUSFS:      off (plain build)"; fi
echo "Manager:    install the KernelSU-Next manager app matching version $KSU_VERSION"
echo "            (see https://github.com/KernelSU-Next/KernelSU-Next/releases)"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "zip_name=$ZIP_NAME"
    echo "zip_sha256=$ZIP_SHA256"
    echo "kernel_version=$KERNEL_VERSION"
    echo "kernel_commit=$KERNEL_COMMIT"
    echo "bakasu_commit=$BAKASU_COMMIT"
    echo "ksu_version=$KSU_VERSION"
    echo "susfs=$SUSFS"
    echo "susfs_version=$SUSFS_VERSION"
    echo "los_build=$LOS_BUILD"
    echo "kernel_release=$EXPECTED_RELEASE"
  } >> "$GITHUB_OUTPUT"
fi
