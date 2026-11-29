#!/bin/bash
# every service with a 50-hardened-malloc.conf drop-in: the main process must have hardened_malloc mapped
for d in /usr/lib/systemd/system/*.service.d/50-hardened-malloc.conf; do
  u=$(basename "$(dirname "$d")" .d); st=$(systemctl is-active "$u" 2>&1); pid=$(systemctl show -p MainPID --value "$u" 2>/dev/null)
  if [ -n "$pid" ] && [ "$pid" != 0 ] && [ -r /proc/$pid/maps ]; then
    if grep -q hardened_malloc /proc/$pid/maps; then echo "MALLOC-OK   $u (pid $pid)"; else echo "MALLOC-NO   $u (pid $pid) NOT mapped"; fi
  else echo "MALLOC-SKIP $u state=$st"; fi
done
