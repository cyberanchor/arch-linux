# LibreWolf and qTox incident impact model

2026-12-21, archvm `1b0a17c`. This is a defensive planning exercise using hypothetical loss of trust at a
specified boundary. It makes no claim that an incident occurred or that any particular version is affected.
No untrusted site was visited, no client was run and no real profile was used.

## What is present

- `packages/archvm-apps.txt:2` requests the distribution's LibreWolf package. PLAN C4's version is a research
  note. There is no installed manifest for archvm here. The shared `containers/librewolf/` belongs to the
  hardarch setup. PLAN A3/C3/C4 target a native browser, its own display, preferences and later source patches.
- The same list requests Podman, crun and 7zip. The qTox image, unit template, launcher and profile helper are
  future work. [RESEARCH-TOX.md, section 3](RESEARCH-TOX.md) describes an intended deployment. The existing
  Tor socket declaration does not establish that a working container can use it. KI-AV-005 is still open.
- Review the exact installed LibreWolf build and upstream base, kernel release and configuration, Alpine image
  digest, qTox, toxcore, Qt and dependent package versions at release time. Record patch revisions, build dates
  and the last successful update. Track kernel maintenance against the [kernel release channels](https://www.kernel.org/category/releases.html).
  Rebuild the immutable image and retest whenever the approved package set changes.

## Impact under explicit assumptions

The [Mozilla process model](https://source.firefox.dev/docs/dom/ipc/process_model.html) distinguishes web
content processes from the parent that manages profiles and UI. Check the actual LibreWolf build before
crediting those boundaries. Each row is independent. A problem in one component does not establish compromise
of the next one.

| Assumed loss of trust | Data or action to treat as affected | Decision |
|---|---|---|
| A web content process | Data rendered in that process, current page actions and information typed into that page | Stop the session and review relevant accounts. Do not assume every site or wallet was exposed. |
| Browser application including its profile | Browser sessions, accessible profile data, permissions, downloads and displayed instructions | Use an independent trusted device for account recovery and verification. Do not approve transactions from this session. |
| One running qTox profile | Its identity material available to the running client, conversations, contacts, accessible history and transferred files | Pause sensitive conversations and independently verify identity with contacts. Treat messages sent during the interval as untrusted. |
| The entire guest, including its kernel | All live guest applications, unlocked wallets, imported keys, clipboard contents and files handled during that session | Stop using the guest for sensitive work. Review each imported secret separately. Restart from a known-good updated image. |
| Host-side data exchange | Items actually shared with the host, including exports that outlive the VM | Quarantine questionable files. Review transfer records. Guest compromise alone does not establish host compromise. |

A RAM-only reboot cannot recall a message, revoke an account session, reverse a payment or erase an exported
file. Tor routing does not make data entered into an untrusted application safe. For high-risk browsing, use
a separate disposable VM session with no wallet, Tox profile, shared clipboard or imported secrets. Use a
different trusted session for signing and verify destination and amount independently.

## Release acceptance using synthetic data

| Component | Expected result and evidence to retain |
|---|---|
| Browser | Record the process sandbox and site isolation status, active policy, dedicated display and SELinux domain. Confirm normal navigation and the selected Standard or Strict preferences. Do not credit the planned per-site patch until the packaged build contains it. |
| qTox profile A and profile B | Use two disposable identities. Record distinct service instances, runtime UIDs, labeled private directories and separate MCS categories. Each instance should show only its own synthetic contacts and history. |
| Container | Record read-only image identity, temporary writable paths, effective capability set, seccomp configuration, SELinux context, expected socket mounts and the dedicated display. Confirm normal text messaging in an approved test setup. |
| Incoming files | Require explicit acceptance into a per-profile staging area. Keep automatic opening off. Check with a harmless text file, cancel and accept separately, and confirm no host export without an explicit action. |
| Restore and backup | Choose a specific synthetic archive and confirm profile identity after restore. Check that cancel leaves existing data intact. Treat exports as sensitive. Base64 is an encoding. Document confidentiality separately. |
| Clipboard and display | Prefer clipboard sharing off by default for sensitive sessions. Check the toggle, one confirmation per file transfer, notification, restart state and absence of profile data in notifications or logs. |
| Shutdown | Reboot without any import. Check that the two test identities, browser history and staged files are absent. Inventory intentional host exports separately. |

## If a real compromise is suspected

Isolate the VM, disable transfers and stop entering secrets. If incident evidence matters, preserve the available
logs before a RAM-only shutdown following the owner's incident procedure. Avoid copying private profiles into
reports. From a trusted device, review active sessions, sign out, reset affected credentials and enable multifactor
authentication as appropriate. See [FTC account recovery guidance](https://consumer.ftc.gov/articles/how-recover-your-hacked-email-or-social-media-account).
For a potentially exposed Tox identity, verify a replacement identity with contacts over a separate trusted
channel. For potentially exposed wallet material, follow the wallet vendor's recovery procedure on a trusted
device. Do not assume a change of local password protects a previously disclosed secret.
