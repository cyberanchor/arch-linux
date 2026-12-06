# CVE check of the image package set

Run on any machine with Python 3 (no third-party modules). Inputs:

    # package list of the image (pacman -Q of the rootfs), written by build-rootfs.sh
    /srv/hardarch/work/rootfs-hardarch-packages.txt
    # pkgname -> pkgbase map
zstd -dc < /srv/hardarch/repo/hardarch/x86_64/hardarch.db > hardarch.db.tar
python3 -I repo_meta.py hardarch.db.tar > repo-meta.json
    # feeds
    curl -o issues-all.json https://security.archlinux.org/issues/all.json
    curl -o debian.json     https://security-tracker.debian.org/tracker/data/json
    curl -o kev.json        https://raw.githubusercontent.com/cisagov/kev-data/develop/known_exploited_vulnerabilities.json

    python3 -I scan_arch_tracker.py issues-all.json kev.json rc2=rootfs-hardarch-packages.txt
    python3 -I scan_debian.py debian.json kev.json repo-meta.json rootfs-hardarch-packages.txt deb-rc2

`scan_arch_tracker.py` holds a port of libalpm `vercmp` (checked against pacman's `vercmp` on 17 pairs, all equal).
How to read the results and their limits: `reports/20261206T2120Z-cve-scan-rc2.md`.
