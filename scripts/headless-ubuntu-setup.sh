#!/usr/bin/env bash
set -euo pipefail

# Configure an Ubuntu desktop workstation for headless remote access (SSH + RustDesk).

usage() {
  cat <<'EOF'
Usage:
  sudo ./headless-ubuntu-setup.sh [options]

Options:
  --enable-ssh      Enable and start openssh-server (ssh.service).
  --mask-sleep      Mask sleep/suspend/hibernate targets so headless hosts never auto-sleep.
  --unmask-sleep    Restore sleep/suspend/hibernate targets.
  --gdm-x11         Set WaylandEnable=false in /etc/gdm3/custom.conf for headless RustDesk login.
  --all             Run --enable-ssh, --mask-sleep, and --gdm-x11.
  --dry-run         Print actions without modifying the system.
  -h, --help        Show this help message.
EOF
}

ENABLE_SSH=0
MASK_SLEEP=0
UNMASK_SLEEP=0
GDM_X11=0
DRY_RUN=0

if [[ $# -eq 0 ]]; then
  usage
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --enable-ssh)   ENABLE_SSH=1; shift ;;
    --mask-sleep)   MASK_SLEEP=1; shift ;;
    --unmask-sleep) UNMASK_SLEEP=1; shift ;;
    --gdm-x11)      GDM_X11=1; shift ;;
    --all)          ENABLE_SSH=1; MASK_SLEEP=1; GDM_X11=1; shift ;;
    --dry-run)      DRY_RUN=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$DRY_RUN" == "0" && "$EUID" -ne 0 ]]; then
  echo "Error: run with sudo (or pass --dry-run to preview)." >&2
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

if [[ "$ENABLE_SSH" == "1" ]]; then
  echo "Enabling ssh.service..."
  run_cmd systemctl enable --now ssh
fi

if [[ "$MASK_SLEEP" == "1" ]]; then
  echo "Masking system sleep/suspend/hibernate targets..."
  run_cmd systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
fi

if [[ "$UNMASK_SLEEP" == "1" ]]; then
  echo "Unmasking system sleep/suspend/hibernate targets..."
  run_cmd systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target
fi

if [[ "$GDM_X11" == "1" ]]; then
  GDM_CONF="/etc/gdm3/custom.conf"
  if [[ ! -f "$GDM_CONF" ]]; then
    echo "Error: $GDM_CONF not found (is GDM3 installed?)." >&2
    exit 1
  fi
  echo "Configuring $GDM_CONF with WaylandEnable=false..."
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[dry-run] Update $GDM_CONF: ensure WaylandEnable=false under [daemon]"
  else
    cp -a "$GDM_CONF" "${GDM_CONF}.bak.$(date +%Y%m%d%H%M%S)"
    if grep -Eq '^[#[:space:]]*WaylandEnable=' "$GDM_CONF"; then
      sed -i -E 's/^[#[:space:]]*WaylandEnable=.*/WaylandEnable=false/' "$GDM_CONF"
    else
      awk '/^\[daemon\]/{print; print "WaylandEnable=false"; next}1' "$GDM_CONF" > "${GDM_CONF}.tmp"
      mv "${GDM_CONF}.tmp" "$GDM_CONF"
    fi
    echo "Updated $GDM_CONF (takes effect after restarting gdm3 or rebooting)."
  fi
fi

echo "Done."
