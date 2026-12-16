#!/usr/bin/env bash
set -euo pipefail

# Manage a software X11 virtual display by forcing an unused DRM connector
# (e.g., an unused Intel iGPU HDMI port) online without editing xorg.conf.

DEFAULT_CONNECTOR="card1-HDMI-A-1"
DEFAULT_OUTPUT="HDMI-1"
DEFAULT_WIDTH=2560
DEFAULT_HEIGHT=1600
DEFAULT_RATE=60

usage() {
  cat <<'EOF'
Usage:
  virtual-display.sh status
  virtual-display.sh enable [options]
  virtual-display.sh disable [options]
  virtual-display.sh grub-line [options]

Commands:
  status      List DRM connector status and current xrandr outputs.
  enable      Force an unused DRM connector online and enable a virtual X11 display.
  disable     Turn off the virtual X11 display and restore DRM auto-detect.
  grub-line   Print the kernel video= parameter for headless boot persistence.

Options:
  --connector NAME   DRM sysfs connector (default: card1-HDMI-A-1)
  --output NAME      xrandr output name (default: HDMI-1)
  --width PX         Horizontal resolution (default: 2560)
  --height PX        Vertical resolution (default: 1600)
  --rate HZ          Refresh rate (default: 60)
  --right-of OUT     Place virtual display to the right of OUT (default: auto-detect primary)
  --primary          Set the virtual display as primary
  --display DISP     X11 DISPLAY value (default: current $DISPLAY or :0)
  --dry-run          Print commands without executing them
  -h, --help         Show this help message
EOF
}

run_cmd() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run] %q' "$1"
    shift
    for arg in "$@"; do
      printf ' %q' "$arg"
    done
    printf '\n'
  else
    "$@"
  fi
}

write_drm_status() {
  local sysfs_path="$1"
  local value="$2"
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[dry-run] echo $value | sudo tee $sysfs_path"
    return 0
  fi
  if [[ ! -e "$sysfs_path" ]]; then
    echo "Error: DRM connector path not found: $sysfs_path" >&2
    echo "Run '$0 status' to see available connectors." >&2
    exit 1
  fi
  if [[ "$EUID" -eq 0 ]]; then
    printf '%s\n' "$value" > "$sysfs_path"
  else
    printf '%s\n' "$value" | sudo tee "$sysfs_path" >/dev/null
  fi
}

detect_primary_output() {
  local xdisp="$1"
  local exclude="$2"
  DISPLAY="$xdisp" xrandr --current 2>/dev/null \
    | awk -v ex="$exclude" '/ connected primary / && $1 != ex { print $1; exit }'
}

detect_any_connected_output() {
  local xdisp="$1"
  local exclude="$2"
  DISPLAY="$xdisp" xrandr --current 2>/dev/null \
    | awk -v ex="$exclude" '/ connected / && $1 != ex { print $1; exit }'
}

CMD="${1:-}"
if [[ -z "$CMD" || "$CMD" == "-h" || "$CMD" == "--help" ]]; then
  usage
  exit 0
fi
shift

CONNECTOR="$DEFAULT_CONNECTOR"
OUTPUT="$DEFAULT_OUTPUT"
WIDTH="$DEFAULT_WIDTH"
HEIGHT="$DEFAULT_HEIGHT"
RATE="$DEFAULT_RATE"
RIGHT_OF="AUTO"
SET_PRIMARY=0
XDISP="${DISPLAY:-:0}"
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --connector) CONNECTOR="$2"; shift 2 ;;
    --output)    OUTPUT="$2"; shift 2 ;;
    --width)     WIDTH="$2"; shift 2 ;;
    --height)    HEIGHT="$2"; shift 2 ;;
    --rate)      RATE="$2"; shift 2 ;;
    --right-of)  RIGHT_OF="$2"; shift 2 ;;
    --primary)   SET_PRIMARY=1; shift ;;
    --display)   XDISP="$2"; shift 2 ;;
    --dry-run)   DRY_RUN=1; shift ;;
    -h|--help)   usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

SYSFS_STATUS="/sys/class/drm/${CONNECTOR}/status"

case "$CMD" in
  status)
    echo "=== DRM Connectors ==="
    for c in /sys/class/drm/card*-*; do
      [[ -f "$c/status" ]] || continue
      printf '%-22s %s\n' "$(basename "$c")" "$(cat "$c/status")"
    done
    echo
    echo "=== xrandr Outputs (DISPLAY=$XDISP) ==="
    DISPLAY="$XDISP" xrandr --current | grep -E 'Screen |connected|\*'
    ;;

  enable)
    command -v cvt >/dev/null 2>&1 || { echo "Error: cvt not found (install x11-xserver-utils)." >&2; exit 1; }
    command -v xrandr >/dev/null 2>&1 || { echo "Error: xrandr not found (install x11-xserver-utils)." >&2; exit 1; }

    # Reduced blanking (-r) keeps pixel clock under HDMI 1.4 300 MHz limit for 2560x1600@60.
    modeline_raw="$(cvt -r "$WIDTH" "$HEIGHT" "$RATE" | awk '/^Modeline / { sub(/^Modeline /, ""); print }')"
    if [[ -z "$modeline_raw" ]]; then
      echo "Error: failed to generate modeline for ${WIDTH}x${HEIGHT}@${RATE}" >&2
      exit 1
    fi

    # Extract mode name (quoted first token) and timing parameters.
    mode_name="$(awk '{ gsub(/"/, "", $1); print $1 }' <<< "$modeline_raw")"
    read -r -a mode_params <<< "$(awk '{ $1=""; sub(/^ +/, ""); print }' <<< "$modeline_raw")"

    echo "Forcing DRM connector ${CONNECTOR} online..."
    write_drm_status "$SYSFS_STATUS" "on"

    if ! DISPLAY="$XDISP" xrandr --current 2>/dev/null | grep -Fq "  ${mode_name} "; then
      run_cmd env DISPLAY="$XDISP" xrandr --newmode "$mode_name" "${mode_params[@]}" || true
    fi
    run_cmd env DISPLAY="$XDISP" xrandr --addmode "$OUTPUT" "$mode_name"

    xrandr_args=(--output "$OUTPUT" --mode "$mode_name")
    if [[ "$SET_PRIMARY" == "1" ]]; then
      xrandr_args+=(--primary)
    fi

    if [[ "$RIGHT_OF" == "AUTO" ]]; then
      ref_out="$(detect_primary_output "$XDISP" "$OUTPUT")"
      if [[ -z "$ref_out" ]]; then
        ref_out="$(detect_any_connected_output "$XDISP" "$OUTPUT")"
      fi
      if [[ -n "$ref_out" ]]; then
        xrandr_args+=(--right-of "$ref_out")
      fi
    elif [[ "$RIGHT_OF" != "none" ]]; then
      xrandr_args+=(--right-of "$RIGHT_OF")
    fi

    run_cmd env DISPLAY="$XDISP" xrandr "${xrandr_args[@]}"
    echo "Virtual display enabled: ${OUTPUT} (${WIDTH}x${HEIGHT}@${RATE}Hz, mode ${mode_name})"
    ;;

  disable)
    command -v xrandr >/dev/null 2>&1 || { echo "Error: xrandr not found." >&2; exit 1; }
    run_cmd env DISPLAY="$XDISP" xrandr --output "$OUTPUT" --off || true
    write_drm_status "$SYSFS_STATUS" "detect"
    echo "Virtual display disabled: ${OUTPUT} (DRM ${CONNECTOR} restored to detect)"
    ;;

  grub-line)
    # Strip leading cardN- prefix if provided (kernel video= expects e.g. HDMI-A-1).
    kernel_conn="${CONNECTOR#card*-}"
    param="video=${kernel_conn}:${WIDTH}x${HEIGHT}MR@${RATE}e"
    cat <<EOF
Add the following kernel parameter to GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub:

  ${param}

Example:
  GRUB_CMDLINE_LINUX_DEFAULT="quiet splash ${param}"

Then apply and reboot:
  sudo update-grub
  sudo reboot
EOF
    ;;

  *)
    echo "Unknown command: $CMD" >&2
    usage >&2
    exit 1
    ;;
esac
