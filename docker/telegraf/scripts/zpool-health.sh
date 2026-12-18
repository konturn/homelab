#!/bin/sh
# Emits ZFS pool and device health in influx line protocol.
#
# One zpool_health point per imported pool:
#   zpool_health,pool=mpool health="ONLINE",healthy=1i,collect_ok=1i,size=...i,allocated=...i,free=...i,capacity_percent=84.1
# healthy is 1 only for ONLINE. DEGRADED, FAULTED, UNAVAIL, SUSPENDED,
# REMOVED and OFFLINE are all 0.
#
# size, allocated and free are zpool list -p bytes (raw, parity included for
# raidz) and capacity_percent is allocated/size. That is the pool's real
# fill level, snapshots included. df cannot give it: every dataset reports
# only its own referenced data against the shared free space, so the pool
# root (mpool) reads ~28% while the pool is ~84% full. Alerts:
# disk-space-warning and disk-space-critical.
#
# If zpool itself fails, a single point with pool=_collect and collect_ok=0i
# is written instead of nothing. A pool that silently stops reporting would
# otherwise look the same as a healthy one (an empty result, noDataState OK).
#
# One zpool_device point per leaf device in each pool's config, from
# zpool status -p (exact counts):
#   zpool_device,pool=mpool,vdev=raidz2-1,device=dev12 state="ONLINE",read_errors=6i,write_errors=0i,cksum_errors=0i
# A pool stays ONLINE while a member logs read or checksum errors, so
# zpool_health alone does not see them. Every leaf is written, zeros
# included, so an empty zpool_device result means the collector is broken,
# not that the disks are clean (alert zpool-device-errors: noDataState
# Alerting). Spares that are not in use have no counters and are skipped.
#
# zpool list and zpool status are read-only and work without root on
# OpenZFS >= 0.7 (/dev/zfs is 0666), so this runs as the telegraf user with
# no sudo rule.
ZPOOL=${ZPOOL:-/usr/sbin/zpool}
out=$("$ZPOOL" list -Hp -o name,health,size,alloc,free 2>/dev/null)
if [ $? -ne 0 ] || [ -z "$out" ]; then
  echo 'zpool_health,pool=_collect collect_ok=0i,healthy=0i'
  exit 0
fi
printf '%s\n' "$out" | awk -F '\t' '
  $1 != "" {
    h = ($2 == "ONLINE") ? 1 : 0
    cap = ""
    if ($3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && $5 ~ /^[0-9]+$/ && $3 > 0)
      cap = sprintf(",size=%.0fi,allocated=%.0fi,free=%.0fi,capacity_percent=%.4f", $3, $4, $5, 100 * $4 / $3)
    printf "zpool_health,pool=%s health=\"%s\",healthy=%di,collect_ok=1i%s\n", $1, $2, h, cap
  }
'

"$ZPOOL" status -p 2>/dev/null | awk '
  function esc(s) { gsub(/[ ,=]/, "\\\\&", s); return s }
  function flush(   i, parent, j) {
    # A row is a leaf when the next row is not indented deeper. Its vdev is
    # the nearest shallower row that is not the pool itself (the pool for a
    # top-level disk).
    for (i = 2; i <= n; i++) {
      if (i < n && ind[i+1] > ind[i]) continue
      if (cnt[i] == "") continue
      parent = pool
      for (j = i - 1; j >= 2; j--) if (ind[j] < ind[i]) { parent = nm[j]; break }
      printf "zpool_device,pool=%s,vdev=%s,device=%s state=\"%s\",%s\n", esc(pool), esc(parent), esc(nm[i]), st[i], cnt[i]
    }
    n = 0
  }
  /^ *pool: / { flush(); pool = $2; incfg = 0; next }
  /^[ \t]*NAME[ \t]+STATE[ \t]+READ[ \t]+WRITE[ \t]+CKSUM/ { incfg = 1; n = 0; next }
  incfg && (/^[ \t]*$/ || /^errors:/) { flush(); incfg = 0; next }
  incfg {
    line = $0; sub(/^\t/, "", line)
    match(line, /^ */)
    n++; ind[n] = RLENGTH; nm[n] = $1; st[n] = $2; cnt[n] = ""
    # Section headers (logs, cache, spares, special) and idle spares have no
    # counters. They are kept for the tree but never emitted.
    if (NF >= 5 && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && $5 ~ /^[0-9]+$/)
      cnt[n] = sprintf("read_errors=%di,write_errors=%di,cksum_errors=%di", $3, $4, $5)
    else if (NF == 1) ind[n] = -1
  }
  END { if (incfg) flush() }
'
exit 0
