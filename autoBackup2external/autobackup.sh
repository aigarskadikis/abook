#!/bin/bash
# autobackup.sh <FS-UUID>
# Syncs every folder mapped to <FS-UUID> in drives.csv onto that drive, then unmounts it.
# Normally started by systemd (autobackup@<uuid>.service) from a udev rule when the drive is plugged in.
#
# Env:  AUTOBACKUP_CONF=/path/drives.csv   (default /etc/autobackup/drives.csv)
#       AUTOBACKUP_DRYRUN=1                (rsync --dry-run, still mounts/unmounts)
#       AUTOBACKUP_NOUNMOUNT=1             (leave the drive mounted afterwards)
#       AUTOBACKUP_NOPOWEROFF=1            (unmount only, skip "Safely Remove" power-off)
#       AUTOBACKUP_LOGDIR=/tmp             (where per-job rsync output/error files are written)
set -uo pipefail

UUID="${1:?usage: $0 <filesystem-uuid>}"
CONF="${AUTOBACKUP_CONF:-/etc/autobackup/drives.csv}"
DRYRUN="${AUTOBACKUP_DRYRUN:-0}"
NOUNMOUNT="${AUTOBACKUP_NOUNMOUNT:-0}"
NOPOWEROFF="${AUTOBACKUP_NOPOWEROFF:-0}"
LOGDIR="${AUTOBACKUP_LOGDIR:-/tmp}"
MOUNT_WAIT=30      # seconds to wait for the desktop automounter before mounting ourselves

log() { echo "[autobackup $UUID] $*"; }
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# ---- one run per drive at a time ----
exec 9>"/run/lock/autobackup-$UUID.lock" 2>/dev/null || exec 9>"/tmp/autobackup-$UUID.lock"
flock -n 9 || { log "another run is already active, exiting"; exit 0; }

# ---- read mapping ----
[[ -r "$CONF" ]] || { log "config $CONF not readable"; exit 1; }
SRCS=(); SUBS=(); DELS=()
while IFS=, read -r c_uuid c_src c_sub c_del _rest; do
    c_uuid=$(trim "$c_uuid")
    [[ -z "$c_uuid" || "$c_uuid" == \#* || "$c_uuid" == uuid ]] && continue
    [[ "${c_uuid,,}" == "${UUID,,}" ]] || continue
    SRCS+=("$(trim "$c_src")"); SUBS+=("$(trim "$c_sub")"); DELS+=("$(trim "${c_del:-no}")")
done < "$CONF"
if (( ${#SRCS[@]} == 0 )); then log "no mapping in $CONF, nothing to do"; exit 0; fi

# ---- locate device ----
DEV=""
for _ in $(seq 20); do
    [[ -e "/dev/disk/by-uuid/$UUID" ]] && { DEV=$(readlink -f "/dev/disk/by-uuid/$UUID"); break; }
    sleep 0.5
done
[[ -n "$DEV" ]] || { log "device with UUID $UUID not found"; exit 1; }

mountpoint_of() { findmnt -rn -o TARGET --source "$DEV" | head -n1; }

# ---- wait for automount, else mount via udisks ----
MP=""
for ((i = 0; i < MOUNT_WAIT; i++)); do
    MP=$(mountpoint_of); [[ -n "$MP" ]] && break
    sleep 1
done
if [[ -z "$MP" ]]; then
    log "not automounted, mounting $DEV via udisksctl"
    udisksctl mount -b "$DEV" --no-user-interaction || { log "mount failed"; exit 1; }
    MP=$(mountpoint_of)
fi
[[ -n "$MP" ]] || { log "could not determine mount point"; exit 1; }
FSTYPE=$(findmnt -rn -o FSTYPE --source "$DEV" | head -n1)
log "device $DEV mounted at $MP ($FSTYPE)"
[[ -w "$MP" ]] || { log "$MP is not writable"; exit 1; }

# ---- rsync options by filesystem ----
case "$FSTYPE" in
    ext2|ext3|ext4|xfs|btrfs|f2fs|zfs)
        RSYNC_OPTS=(-aH) ;;
    *)  # ntfs / fuseblk / exfat / vfat: no unix owners/permissions, coarse timestamps
        RSYNC_OPTS=(-rt --modify-window=2) ;;
esac
RSYNC_OPTS+=(--verbose --partial --human-readable --info=stats1,progress0
             --exclude='System Volume Information' --exclude='$RECYCLE.BIN')
[[ "$DRYRUN" == 1 ]] && RSYNC_OPTS+=(--dry-run --itemize-changes)

# ---- run jobs ----
FAILED=0
for idx in "${!SRCS[@]}"; do
    src="${SRCS[$idx]%/}/"; sub="${SUBS[$idx]}"; del="${DELS[$idx],,}"
    dst="$MP/${sub#/}"; dst="${dst%/}/"
    opts=("${RSYNC_OPTS[@]}")
    [[ "$del" == yes || "$del" == y || "$del" == true || "$del" == 1 ]] && opts+=(--delete)
    if [[ ! -d "$src" ]]; then log "SKIP: source $src does not exist"; FAILED=1; continue; fi
    mkdir -p "$dst" || { log "FAIL: cannot create $dst"; FAILED=1; continue; }
    # per-job log files: progress (stdout) and errors / files not synced (stderr)
    name="${sub#/}"; name="${name%/}"
    [[ -n "$name" ]] || name=$(basename "${src%/}")
    name="${name//\//_}"
    stamp=$(date +%Y.%m.%d.%H.%M)
    out_log="$LOGDIR/output_${name}_${stamp}.txt"
    err_log="$LOGDIR/error_${name}_${stamp}.txt"
    log "rsync $src -> $dst (delete=$del)"
    log "progress: $out_log  errors: $err_log"
    start=$(date +%s)
    if rsync "${opts[@]}" "$src" "$dst" > "$out_log" 2> "$err_log"; then
        log "OK: $src done in $(( $(date +%s) - start ))s"
    else
        rc=$?
        log "FAIL: rsync exit code $rc for $src (see $err_log)"; FAILED=1
    fi
done

# ---- unmount ----
sync
if [[ "$NOUNMOUNT" == 1 ]]; then
    log "leaving $MP mounted (AUTOBACKUP_NOUNMOUNT=1)"
else
    for _ in 1 2 3 4 5 6; do
        [[ -z "$(mountpoint_of)" ]] && break
        udisksctl unmount -b "$DEV" --no-user-interaction >/dev/null 2>&1 || umount "$DEV" 2>/dev/null || sleep 5
    done
    if [[ -n "$(mountpoint_of)" ]]; then log "WARNING: could not unmount $DEV (busy?)"; FAILED=1
    else
        log "unmounted $DEV"
        # ---- "Safely Remove" (same as Thunar): power off the whole drive ----
        if [[ "$NOPOWEROFF" == 1 ]]; then
            log "not powering off (AUTOBACKUP_NOPOWEROFF=1) - safe to unplug"
        else
            DISK=$(lsblk -no PKNAME "$DEV" | head -n1)
            DISK=${DISK:+/dev/$DISK}; DISK=${DISK:-$DEV}     # unpartitioned drive: DEV is the disk
            if lsblk -nr -o MOUNTPOINT "$DISK" | grep -q .; then
                log "not powering off $DISK: other partitions still mounted - safe to unplug"
            elif udisksctl power-off -b "$DISK" --no-user-interaction; then
                log "drive $DISK safely removed (powered off) - unplug it"
            else
                log "WARNING: power-off of $DISK failed - drive is unmounted, safe to unplug"
            fi
        fi
    fi
fi

(( FAILED )) && log "finished WITH ERRORS" || log "finished successfully"
exit "$FAILED"
