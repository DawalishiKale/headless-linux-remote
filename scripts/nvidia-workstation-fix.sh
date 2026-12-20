#!/usr/bin/env bash
set -euo pipefail

# Stabilize headless Linux desktop workstations equipped with NVIDIA GPUs
# (especially Turing architecture such as RTX 20 / Quadro RTX x000) against
# Xid 79 ("GPU has fallen off the bus") during idle/wake or NVENC probes.

MODPROBE_CONF="/etc/modprobe.d/nvidia-workstation-stable.conf"
PERSIST_DROPIN_DIR="/etc/systemd/system/nvidia-persistenced.service.d"
PERSIST_DROPIN="${PERSIST_DROPIN_DIR}/persistence.conf"
GRUB_FILE="/etc/default/grub"

ACTION=""
DRY_RUN=0
SKIP_GRUB=0

usage() {
  cat <<'EOF'
Usage:
  ./nvidia-workstation-fix.sh --status
  sudo ./nvidia-workstation-fix.sh --apply [--skip-grub] [--dry-run]
  sudo ./nvidia-workstation-fix.sh --revert [--dry-run]

Options:
  --status     Inspect current NVIDIA driver type, GSP/RTD3 params, PCIe ASPM, and persistence mode.
  --apply      Write modprobe stability options (disable GSP & RTD3, blacklist Turing VirtualLink
               i2c_nvidia_gpu/ucsi_ccg), enable nvidia-persistenced --persistence-mode, and add
               pcie_aspm=off to /etc/default/grub (unless --skip-grub is passed).
  --revert     Remove the modprobe file and systemd drop-in created by --apply (GRUB backup kept).
  --skip-grub  Do not modify /etc/default/grub when running --apply.
  --dry-run    Preview all changes without modifying the system.
  -h, --help   Show this help message.
EOF
}

if [[ $# -eq 0 ]]; then
  usage
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --status)    ACTION="status"; shift ;;
    --apply)     ACTION="apply"; shift ;;
    --revert)    ACTION="revert"; shift ;;
    --skip-grub) SKIP_GRUB=1; shift ;;
    --dry-run)   DRY_RUN=1; shift ;;
    -h|--help)   usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$ACTION" ]]; then
  echo "Error: specify one of --status, --apply, or --revert." >&2
  exit 1
fi

run_cmd() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run]'
    for arg in "$@"; do
      printf ' %q' "$arg"
    done
    printf '\n'
  else
    "$@"
  fi
}

show_status() {
  echo "=== NVIDIA Kernel Module ==="
  if command -v modinfo >/dev/null 2>&1; then
    modinfo nvidia 2>/dev/null | grep -E '^(filename|version|license):' || echo "nvidia module not found"
  fi

  echo ""
  echo "=== Driver Runtime Parameters (/proc/driver/nvidia/params) ==="
  if [[ -r /proc/driver/nvidia/params ]]; then
    grep -E '^(EnableGpuFirmware|DynamicPowerManagement|DynamicPowerManagementVideoMemoryThreshold|PreserveVideoMemoryAllocations):' /proc/driver/nvidia/params || true
  else
    echo "/proc/driver/nvidia/params not readable"
  fi

  echo ""
  echo "=== PCIe Power & ASPM ==="
  for dev in /sys/bus/pci/devices/*; do
    [[ -r "$dev/vendor" && "$(cat "$dev/vendor" 2>/dev/null)" == "0x10de" ]] || continue
    [[ -r "$dev/class" && "$(cat "$dev/class" 2>/dev/null)" == 0x03* ]] || continue
    echo "GPU PCI $(basename "$dev"): power/control=$(cat "$dev/power/control" 2>/dev/null), link=$(cat "$dev/current_link_speed" 2>/dev/null) (max $(cat "$dev/max_link_speed" 2>/dev/null))"
  done
  [[ -r /sys/module/pcie_aspm/parameters/policy ]] && echo "PCIe ASPM policy: $(cat /sys/module/pcie_aspm/parameters/policy)"
  echo "Kernel cmdline: $(cat /proc/cmdline)"

  echo ""
  echo "=== Persistence & Stability Files ==="
  if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi --query-gpu=name,driver_version,persistence_mode,temperature.gpu,power.draw --format=csv 2>/dev/null || true
  fi
  ls -la "$MODPROBE_CONF" "$PERSIST_DROPIN" 2>&1 || true

  if command -v modinfo >/dev/null 2>&1 && modinfo nvidia 2>/dev/null | grep -q -- '-open/'; then
    echo ""
    echo "[WARN] Open kernel module (nvidia-*-open) is currently active."
    echo "       On Turing GPUs (RTX 20 / Quadro RTX x000), NVreg_EnableGpuFirmware=0 only takes effect"
    echo "       with the closed-source proprietary driver (e.g. 'sudo apt install nvidia-driver-595' on Ubuntu"
    echo "       or 'nvidia-dkms' / 'nvidia-lts' on Arch Linux)."
  fi
}

rebuild_boot_images() {
  if command -v update-initramfs >/dev/null 2>&1; then
    run_cmd update-initramfs -u
  elif command -v mkinitcpio >/dev/null 2>&1; then
    run_cmd mkinitcpio -P
  else
    echo "[WARN] Neither update-initramfs nor mkinitcpio found; rebuild initramfs manually."
  fi
}

rebuild_grub() {
  if command -v update-grub >/dev/null 2>&1; then
    run_cmd update-grub
  elif command -v grub-mkconfig >/dev/null 2>&1 && [[ -f /boot/grub/grub.cfg ]]; then
    run_cmd grub-mkconfig -o /boot/grub/grub.cfg
  else
    echo "[WARN] GRUB update tool not found; regenerate GRUB config manually."
  fi
}

if [[ "$ACTION" == "status" ]]; then
  show_status
  exit 0
fi

if [[ "$DRY_RUN" == "0" && "$EUID" -ne 0 ]]; then
  echo "Error: run with sudo (or pass --dry-run to preview)." >&2
  exit 1
fi

if [[ "$ACTION" == "apply" ]]; then
  echo "1. Writing $MODPROBE_CONF ..."
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[dry-run] Write $MODPROBE_CONF (NVreg_EnableGpuFirmware=0, NVreg_DynamicPowerManagement=0x00, blacklist i2c_nvidia_gpu & ucsi_ccg)"
  else
    cat <<'EOF' > "$MODPROBE_CONF"
# Managed by headless-linux-remote/scripts/nvidia-workstation-fix.sh
# 1. Disable GSP firmware on Turing desktop GPUs (effective with closed-source driver)
options nvidia NVreg_EnableGpuFirmware=0
# 2. Disable laptop RTD3 runtime power-off on AC-powered desktop workstations (prevents Xid 79 on idle/wake)
options nvidia NVreg_DynamicPowerManagement=0x00
# 3. Blacklist deprecated Turing VirtualLink USB-C controller modules that trigger I2C timeouts
blacklist i2c_nvidia_gpu
blacklist ucsi_ccg
EOF
  fi

  echo "2. Enabling persistence mode on nvidia-persistenced.service ..."
  if [[ -x /usr/bin/nvidia-persistenced ]]; then
    run_cmd mkdir -p "$PERSIST_DROPIN_DIR"
    if [[ "$DRY_RUN" == "1" ]]; then
      echo "[dry-run] Write $PERSIST_DROPIN with --persistence-mode"
    else
      cat <<'EOF' > "$PERSIST_DROPIN"
[Service]
ExecStart=
ExecStart=/usr/bin/nvidia-persistenced --user nvidia-persistenced --persistence-mode --verbose
EOF
    fi
    run_cmd systemctl daemon-reload
    run_cmd systemctl enable --now nvidia-persistenced.service
  else
    echo "   /usr/bin/nvidia-persistenced not found; skipping systemd drop-in."
  fi

  if [[ "$SKIP_GRUB" == "0" && -f "$GRUB_FILE" ]]; then
    echo "3. Checking pcie_aspm=off in $GRUB_FILE ..."
    if grep -Eq '^GRUB_CMDLINE_LINUX_DEFAULT=.*pcie_aspm=off' "$GRUB_FILE"; then
      echo "   pcie_aspm=off already present in $GRUB_FILE."
    elif [[ "$DRY_RUN" == "1" ]]; then
      echo "[dry-run] Backup $GRUB_FILE and append pcie_aspm=off to GRUB_CMDLINE_LINUX_DEFAULT"
    else
      cp -a "$GRUB_FILE" "${GRUB_FILE}.bak.$(date +%Y%m%d%H%M%S)"
      sed -i -E 's/^(GRUB_CMDLINE_LINUX_DEFAULT="[^"]*)"/\1 pcie_aspm=off"/' "$GRUB_FILE"
      rebuild_grub
    fi
  else
    echo "3. Skipping GRUB update."
  fi

  echo "4. Rebuilding initramfs ..."
  rebuild_boot_images

  if command -v modinfo >/dev/null 2>&1 && modinfo nvidia 2>/dev/null | grep -q -- '-open/'; then
    echo ""
    echo "[IMPORTANT] You are still running an open kernel module (nvidia-*-open)."
    echo "            To fully disable GSP on Turing GPUs, also switch to the closed-source driver before rebooting:"
    echo "            Ubuntu: sudo apt update && sudo apt install -y nvidia-driver-595"
    echo "            Arch:   sudo pacman -S nvidia-dkms (or nvidia-lts)"
  fi
  echo "Done. Reboot to apply kernel module and GRUB changes."
elif [[ "$ACTION" == "revert" ]]; then
  echo "Removing $MODPROBE_CONF and $PERSIST_DROPIN ..."
  run_cmd rm -f "$MODPROBE_CONF" "$PERSIST_DROPIN"
  run_cmd systemctl daemon-reload
  rebuild_boot_images
  echo "Reverted modprobe and nvidia-persistenced drop-in. Remove pcie_aspm=off from $GRUB_FILE manually if desired, then reboot."
fi
