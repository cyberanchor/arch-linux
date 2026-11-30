# fullcheck - functional test of the installed hardarch system

One script per group (`g01-core.sh` ... `g14-lang.sh`), shared helpers in `lib.sh`. Each check prints
`PASS name`, `FAIL name: reason` or `SKIP name: reason`; every script ends with `SUMMARY gNN PASS=.. FAIL=.. SKIP=..`.
Run as root on the installed system (SELinux Enforcing): `bash run-all.sh` or a single group.
Lines `INFO ...` are observations (versions, sysctl values, scores), not verdicts.
The scripts keep temporary files under `/var/tmp/fc-work`, `/root/fc-*` (exec from /tmp, /var/tmp and /home is denied by Tetragon 10-exec-from-writable), and clean up after themselves.
`g13-gui.sh` prints `@@SHOT name@@` markers; the QEMU driver answers them with screendumps, on a laptop they are harmless.
Where an AVC denial is the cause of a FAIL, `ausearch -m avc -ts recent` right after the group shows it.
