# Updates

Owner's decision: the system is updated manually. The laptop has no Arch mirrors and no network repositories.
`/etc/pacman.conf` has a single repository:

    [hardarch]
    Server = file:///var/lib/hardarch-repo/$arch
    SigLevel = Required DatabaseRequired

`/etc/pacman.d/gnupg` holds one key: the hardarch repository key (public part in `keys/hardarch-repo.asc`,
on the image `/usr/share/hardarch/hardarch-repo.asc`). It is added with `pacman-key --add` and locally signed (`--lsign-key`).
The image has no Arch Linux keys. pacman will not install a package that is not signed by this key.

## What an update looks like

1. On the build server: `tools/repo-build.sh` builds and signs `/srv/hardarch/repo/hardarch/x86_64/`
   (packages `*.pkg.tar.zst` + `*.sig`, `hardarch.db(.sig)`). The directory is carried over on a USB stick or fetched over ssh.
2. On the laptop: `sudo hardarch-update /run/media/<user>/<stick>/hardarch` or
   `sudo hardarch-update build@server:/srv/hardarch/repo/hardarch`.
3. The script copies the repository to `/var/lib/hardarch-repo.new`, checks the signature of `hardarch.db` against the pinned key
   fingerprint, swaps the directory (the old one stays as `.old`) and runs `pacman -Syu`. pacman itself checks every package signature.
4. pacman hooks remount `/usr` and `/boot` read-write for the transaction and set them back to `ro`. After the update:
   `hardarch-aide-update` once the changes are reviewed, and a reboot when the kernel changes (modules are signed with the key of
   that exact build, so the kernel and LKRG are only updated together).

## What this does not protect against

- Rollback to an old repository (freeze/rollback): the signature of an old database stays valid. `pacman -Syu` does not downgrade
  by itself, but the owner must compare the repository version (date in `hardarch.db`, changelog) with the expected one.
- Getting the key the first time. The ISO trusts the key it was built with. Verify the public key fingerprint over an
  independent channel.
- The repository signing key was created on the build server (`/opt/arch-linux/private/repo-key/`, no passphrase). For real use
  replace it with a key kept offline: generate a new one, put the public part into `keys/hardarch-repo.asc`, rebuild the
  repository (`tools/repo-build.sh` re-signs everything) and the image.
  Changing the key on an installed system: `pacman-key --add`, `--lsign-key`, then `--delete` the old one.
