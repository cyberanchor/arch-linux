#!/bin/bash
# One-screen overview: containers, background jobs, built packages, last test reports.
cd /opt/arch-linux
echo "== git";        git log --oneline -5; git status --short | head
echo "== containers"; podman ps --filter name=hardarch --format '  {{.Names}}  {{.Status}}'
echo "== tmux jobs";  tmux ls 2>/dev/null | sed 's/^/  /' || echo "  none"
echo "== packages in repo/x86_64"; ls /srv/hardarch/repo/x86_64/*.pkg.tar.zst 2>/dev/null | xargs -rn1 basename | sed 's/^/  /'
echo "== selinux build"; grep -c 'Finished making' /srv/hardarch/logs/selinux-build.log 2>/dev/null | sed 's/^/  finished: /'; grep '^EXIT=' /srv/hardarch/logs/selinux-build.log 2>/dev/null | sed 's/^/  /'
echo "== last reports"; ls -t reports/ 2>/dev/null | head -5 | sed 's/^/  /'
