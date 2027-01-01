# KernelSU-Next kernel builder for oscar (LineageOS 24) - TEST BUILD, UNTESTED

Adapted from Nanomks1/oscar-bakasu-kernel. Replaces BakaSU with KernelSU-Next
(plain build, no SUSFS yet). KSUN dev on arm64 uses kprobe/syscall-event hooks,
so no manual-hook patches are applied; integration is symlink + Makefile/Kconfig.

## Build it yourself (GitHub Actions, ~25-40 min)
1. Create a new repo on your GitHub account and upload all files in this folder.
2. Repo -> Actions tab -> enable workflows ("I understand workflows, enable them").
3. Actions -> "Build KSUN kernel zip (TEST)" -> Run workflow.
   - KernelSU-Next version: latest-stable (auto-detected)
   - Build type: plain (only option in this fork)
   - Publish Release: ticked
4. When done, open the Release and download the KSUN-*.zip + BUILD-INFO.txt.
   Verify the SHA256 printed in the release notes against the file.

## Before flashing (IMPORTANT)
- This is the FIRST build for this device/ROM combo: untested, may fail to
  compile (build log will say) or fail to boot.
- Back up Boot in OrangeFox first, and keep your known-good BakaSU-SUSFS zip
  (or stock boot.img for your exact LOS build) on the phone + PC as rescue.
- Flash from OrangeFox: Install -> KSUN zip -> Reboot.
- After boot, install the KernelSU-Next manager matching the version in
  BUILD-INFO.txt. Root grants/modules from BakaSU do NOT carry over:
  re-grant apps and reinstall modules you need.
- If it bootloops: OrangeFox -> restore Boot backup, or fastboot flash boot
  with stock boot.img.
- Never relock the bootloader with a custom ROM/kernel.
