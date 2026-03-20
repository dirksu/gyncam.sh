#!/usr/bin/env bash
set -euo pipefail

# gyncam.sh – Pi USB Kamera Preview + Snapshot + SMB Upload
# Uses GStreamer for stable video and snapshots

# --- CONFIG ---
DEV="/dev/video0"
DISPLAY_WIDTH=1280
DISPLAY_HEIGHT=800
PREVIEV_WIDTH=1200
PREVIEV_HEIGHT=720
FPS=10
SNAP_WIDTH=3840
SNAP_HEIGHT=2160
SNAP_DIR="/tmp/snapshots"
LOG_FILE="/var/log/gyncam.log"
SMB_SERVER="//SPRECHZIMMER/ImportKolposkop"
SMB_USER="Praxis"
SMB_PASS="praxis"
TIMEOUT=5   # timeout for upload

mkdir -p "$SNAP_DIR"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') | $*" | tee -a "$LOG_FILE"
}

cleanup() {
    log "Cleanup and exit"
    pkill -f "gst-launch-1.0.*$DEV"
    exit 0
}

# --- SMB Upload Wrapper ---
upload_smb() {
    local file="$1"
    local base
    base=$(basename "$file")

    log "Uploading $file as user..."

    OUTPUT=$(smbclient "$SMB_SERVER" \
        -U "$SMB_USER%$SMB_PASS" \
        -c "put \"$file\" \"$base\"" 2>&1)

    echo "$OUTPUT" >> "$LOG_FILE"

    if echo "$OUTPUT" | grep -qi "NT_STATUS"; then
        log "ERROR: SMB failed"
        return 1
    fi

    if ! echo "$OUTPUT" | grep -qi "putting file"; then
        log "ERROR: File not transferred"
        return 1
    fi

    log "Upload OK"
}

snapshot() {
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    FILE="$SNAP_DIR/snapshot_$TIMESTAMP.jpg"
    TMP="$FILE.tmp"

    log "Snapshot triggered: $FILE"

    # Preview hart stoppen (wichtig!)
    kill $GST_PID 2>/dev/null
    wait $GST_PID 2>/dev/null

    # Snapshot (MJPEG korrekt!)
    if gst-launch-1.0 -e -q \
        v4l2src device="$DEV" num-buffers=1 ! \
        image/jpeg,width=$SNAP_WIDTH,height=$SNAP_HEIGHT,framerate=$FPS/1 ! \
        jpegparse ! \
        filesink location="$TMP"; then

        # prüfen ob wirklich Daten drin sind
        if [[ -s "$TMP" ]]; then
            mv "$TMP" "$FILE"
            log "Snapshot saved: $FILE"
            upload_smb "$FILE"
        else
            log "ERROR: Snapshot empty!"
            rm -f "$TMP"
        fi
    else
        log "ERROR: gst-launch failed"
    fi

    # Preview neu starten
    log "Restarting preview..."
    gst-launch-1.0 -v \
      v4l2src device="$DEV" ! \
      image/jpeg,width=$PREVIEV_WIDTH,height=$PREVIEV_HEIGHT,framerate=$FPS/1 ! \
      jpegdec ! videoconvert !  videoscale ! \
      video/x-raw,width=$DISPLAY_WIDTH,height=$DISPLAY_HEIGHT,format=RGB ! \
      kmssink &
    GST_PID=$!
    sleep 1
}

# --- Start Preview ---
log "Starting preview..."

gst-launch-1.0 -v \
  v4l2src device=/dev/video0 ! \
  image/jpeg,width=$PREVIEW_WIDTH,height=$PREVIEW_HEIGHT,framerate=$FPS/1 ! \
  jpegdec ! videoconvert ! videoscale ! \
  video/x-raw,width=$DISPLAY_WIDTH,height=$DISPLAY_HEIGHT,format=RGB ! \
  kmssink &
GST_PID=$!
sleep 1  # kurz warten
log "Ready (s=snapshot, q=quit)"

# --- Key Loop ---
exec < /dev/tty
while true; do
    read -rsn1 key < /dev/tty || true

    case "$key" in
        s)
            snapshot
            ;;
        q)
            cleanup
            ;;
    esac
done
