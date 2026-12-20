#!/usr/bin/env bash
set -euo pipefail

# Configure an Ubuntu desktop workstation for headless remote access (SSH + RustDesk).

usage() {
  cat <<'EOF'
Usage:
  sudo ./headless-ubuntu-setup.sh [options]

Options:
  --enable-ssh      Enable and start openssh-server (ssh.service).
  --harden-ssh      Disable SSH password auth & root login (/etc/ssh/sshd_config.d/99-headless-hardening.conf).
                    Verifies target user has a non-empty ~/.ssh/authorized_keys unless --force is passed.
  --mask-sleep      Mask sleep/suspend/hibernate targets so headless hosts never auto-sleep.
  --unmask-sleep    Restore sleep/suspend/hibernate targets.
  --gdm-x11         Set WaylandEnable=false in /etc/gdm3/custom.conf for headless RustDesk login.
  --all             Run --enable-ssh, --mask-sleep, and --gdm-x11.
  --force           Allow --harden-ssh even if ~/.ssh/authorized_keys is empty.
  --dry-run         Print actions without modifying the system.
  -h, --help        Show this help message.
EOF
}

ENABLE_SSH=0
HARDEN_SSH=0
MASK_SLEEP=0
UNMASK_SLEEP=0
GDM_X11=0
FORCE=0
DRY_RUN=0

if [[ $# -eq 0 ]]; then
  usage
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --enable-ssh)   ENABLE_SSH=1; shift ;;
    --harden-ssh)   HARDEN_SSH=1; shift ;;
    --mask-sleep)   MASK_SLEEP=1; shift ;;
    --unmask-sleep) UNMASK_SLEEP=1; shift ;;
    --gdm-x11)      GDM_X11=1; shift ;;
    --all)          ENABLE_SSH=1; MASK_SLEEP=1; GDM_X11=1; shift ;;
    --force)        FORCE=1; shift ;;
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
  if [[ "$HARDEN_SSH" == "0" ]]; then
    echo "[WARN] Password authentication on TCP 22 is still enabled by default."
    echo "       On campus/shared LANs, add your SSH public key to ~/.ssh/authorized_keys and run"
    echo "       --harden-ssh (or disable both ssh.socket and ssh.service and use a loopback FRP/WireGuard tunnel)."
  fi
fi

if [[ "$HARDEN_SSH" == "1" ]]; then
  TARGET_USER="${SUDO_USER:-$USER}"
  TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6 || true)"
  AUTH_KEYS="${TARGET_HOME}/.ssh/authorized_keys"
  if [[ "$FORCE" == "0" && ( -z "$TARGET_HOME" || ! -s "$AUTH_KEYS" ) ]]; then
    echo "Error: $AUTH_KEYS is missing or empty for user '$TARGET_USER'." >&2
    echo "       Add your SSH public key first so you are not locked out, or pass --force to override." >&2
    exit 1
  fi
  SSH_HARDEN_CONF="/etc/ssh/sshd_config.d/99-headless-hardening.conf"
  echo "Writing key-only SSH hardening to $SSH_HARDEN_CONF ..."
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[dry-run] Write $SSH_HARDEN_CONF (PasswordAuthentication no, KbdInteractiveAuthentication no, PermitRootLogin no)"
    echo "[dry-run] sshd -t && systemctl reload-or-restart ssh"
  else
    mkdir -p /etc/ssh/sshd_config.d
    cat <<'EOF' > "$SSH_HARDEN_CONF"
# Managed by headless-linux-remote/scripts/headless-ubuntu-setup.sh
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
    sshd -t
    systemctl reload-or-restart ssh 2>/dev/null || true
  fi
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
