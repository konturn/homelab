#!/bin/sh
# Emits where each ZFS dataset's space goes, in influx line protocol:
#   zfs_dataset,dataset=mpool/plex used=...i,used_by_dataset=...i,used_by_snapshots=...i,used_by_children=...i,used_by_refreservation=...i,available=...i,collect_ok=1i
#
# used_by_snapshots is the space that only snapshots hold: deleted or
# replaced data that comes back when they expire. df cannot show it (it
# reports a dataset's live data only), and zpool_health.capacity_percent
# includes it without saying so. All values are bytes, after parity.
#
# used includes children, so do not sum it over datasets. Sum
# used_by_dataset + used_by_snapshots instead.
#
# If zfs fails, one point with dataset=_collect and collect_ok=0i is written,
# so a broken collector does not look like an empty result.
#
# zfs list is read-only and needs no root (same as zpool-health.sh).
ZFS=${ZFS:-/usr/sbin/zfs}
out=$("$ZFS" list -Hp -t filesystem,volume \
  -o name,used,usedbydataset,usedbysnapshots,usedbychildren,usedbyrefreservation,available 2>/dev/null)
if [ $? -ne 0 ] || [ -z "$out" ]; then
  echo 'zfs_dataset,dataset=_collect collect_ok=0i'
  exit 0
fi
printf '%s\n' "$out" | awk -F '\t' '
  BEGIN { split("used used_by_dataset used_by_snapshots used_by_children used_by_refreservation available", f, " ") }
  $1 != "" {
    name = $1
    gsub(/[ ,=]/, "\\\\&", name)
    fields = "collect_ok=1i"
    # "-" (not applicable) is left out rather than written as 0.
    for (i = 1; i <= 6; i++)
      if ($(i + 1) ~ /^[0-9]+$/) fields = fields "," f[i] "=" $(i + 1) "i"
    printf "zfs_dataset,dataset=%s %s\n", name, fields
  }
'
exit 0
