#!/usr/bin/env bash
# loraham-images — shrink the sealed raw image to the smallest safe publishable size.
# Mirror of the build-time growth. Never zerofree a mounted fs. Operates on the raw image
# with NOTHING mounted.
#
# Usage: shrink.sh <raw_image>
# shellcheck shell=bash
set -o errexit -o nounset -o pipefail
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$_here/lib.sh"

IMG="${1:?raw image}"
MARGIN_MB=64          # documented safety margin added past the minimal filesystem
trap cleanup_image EXIT INT TERM
platform_load          # ROOT_PART / BOOT_PART from the variant's PLATFORM (absent = pi)

group_begin "shrink: minimise partition $ROOT_PART + truncate image"
attach_loop "$IMG"
P="${LOOPDEV}p${ROOT_PART}"

fsck_checked "$P"

# zerofree the (unmounted) fs to make the tail compress well, then minimise.
command -v zerofree >/dev/null 2>&1 && zerofree "$P" || warn "zerofree unavailable — skipping"

resize2fs -M "$P"
# read resulting geometry
blk_count="$(dumpe2fs -h "$P" 2>/dev/null | awk -F: '/Block count/{gsub(/ /,"",$2);print $2}')"
blk_size="$(dumpe2fs -h "$P" 2>/dev/null | awk -F: '/Block size/{gsub(/ /,"",$2);print $2}')"
[ -n "$blk_count" ] && [ -n "$blk_size" ] || die "could not read fs geometry"
fs_bytes=$(( blk_count * blk_size ))
log "minimised fs: ${blk_count} x ${blk_size} = ${fs_bytes} bytes"

# root partition start (sectors), sector size
p_start="$(partx -g -o START -s -n "$ROOT_PART" "$IMG" | tr -d ' ')"
sec=512
# new size in sectors = fs bytes + margin, then align up to 4 MiB
new_bytes=$(( fs_bytes + MARGIN_MB*1024*1024 ))
align=$(( 4*1024*1024 ))
new_bytes=$(( (new_bytes + align - 1) / align * align ))
new_size_sectors=$(( new_bytes / sec ))
new_end_sector=$(( p_start + new_size_sectors - 1 ))
log "resizing partition $ROOT_PART to ${new_size_sectors} sectors (start=${p_start}, end=${new_end_sector}, size=${new_bytes} bytes)"

# detach before repartitioning to avoid stale kernel geometry
detach_image

# parted refuses a destructive shrink in --script mode; sfdisk -N resizes non-interactively,
# keeping the partition's start, type and attributes (only the size field changes).
printf '%s,%s\n' "$p_start" "$new_size_sectors" | sfdisk --no-reread -f -N "$ROOT_PART" "$IMG"

# re-attach, re-read, fsck again
attach_loop "$IMG"
fsck_checked "${LOOPDEV}p${ROOT_PART}"

# Grow ext4 into the enlarged partition. Without this the MARGIN_MB is unallocated PARTITION
# space and the shipped filesystem stays at its resize2fs -M minimum — i.e. essentially zero
# writable headroom. That breaks the recovery path, which runs BEFORE lhpc-growroot and has to
# write ssh host keys and a NetworkManager AP profile on a box whose expansion just failed; the
# release fs hitting 100% is how firstboot died with ENOSPC once already.
resize2fs "${LOOPDEV}p${ROOT_PART}"
# newly added blocks were never zeroed, so re-zero for the .xz tail, then re-check.
command -v zerofree >/dev/null 2>&1 && zerofree "${LOOPDEV}p${ROOT_PART}" || warn "zerofree unavailable — skipping"
fsck_checked "${LOOPDEV}p${ROOT_PART}"

# Fail closed unless the SHIPPED filesystem really has room for recovery to work.
f_blocks="$(dumpe2fs -h "${LOOPDEV}p${ROOT_PART}" 2>/dev/null | awk -F: '/Free blocks/{gsub(/ /,"",$2);print $2}')"
f_bsize="$(dumpe2fs -h "${LOOPDEV}p${ROOT_PART}" 2>/dev/null | awk -F: '/Block size/{gsub(/ /,"",$2);print $2}')"
[ -n "$f_blocks" ] && [ -n "$f_bsize" ] || die "could not read post-grow fs geometry"
free_mb=$(( f_blocks * f_bsize / 1024 / 1024 ))
log "shipped filesystem free space: ${free_mb} MiB"
[ "$free_mb" -ge 48 ] \
  || die "only ${free_mb} MiB free in the shipped filesystem — recovery (host keys + AP profile) runs before expansion and needs real headroom"
# revalidate fs type
blkid_type="$(blkid -o value -s TYPE "${LOOPDEV}p${ROOT_PART}" || true)"
[ "$blkid_type" = "ext4" ] || die "p${ROOT_PART} fs type is '$blkid_type', expected ext4 after shrink"
boot_type="$(blkid -o value -s TYPE "${LOOPDEV}p${BOOT_PART}" || true)"
case "$boot_type" in vfat|msdos) : ;; *) die "p${BOOT_PART} fs type is '$boot_type', expected vfat" ;; esac
detach_image

# truncate the raw image just past the new partition end
# A GPT (pc) keeps a backup table after the last partition, and gpt_fix (`sgdisk -e`) gives the end the
# same reserve as the front: the table's first usable sector (first-lba). The Debian cloud base has
# first-lba 2048, a plain table 34. Read it here, while the table is intact. An MBR (pi) has none.
gpt_tail=0
if [ "$PTABLE" = gpt ]; then
  gpt_tail="$(sfdisk -d "$IMG" | sed -n 's/^first-lba: *//p')"
  [[ "$gpt_tail" =~ ^[0-9]+$ ]] && [ "$gpt_tail" -ge 34 ] \
    || die "could not read the GPT's first usable sector (first-lba '$gpt_tail') from $IMG"
fi
final_sectors=$(( new_end_sector + 1 + gpt_tail ))
truncate -s $(( final_sectors * sec )) "$IMG"
gpt_fix "$IMG"
log "truncated image to $(( final_sectors * sec )) bytes"
group_end
log "SHRINK OK: $IMG"
