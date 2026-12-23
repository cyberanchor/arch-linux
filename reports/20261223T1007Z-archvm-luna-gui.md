# ArchVM RC1 desktop interaction, 23 December 2026

GPT-6 Luna operated the desktop through the QEMU virtual tablet and keyboard, choosing the next action from screenshots. The test used the [same signed release ISO](20261223T1000Z-archvm-rc1-live.md) as the BIOS and UEFI checks, a separate BIOS guest with 4096 MiB RAM, user networking and no guest console. Files created inside the guest belong to this session only.

## Reproduction

Start a disposable guest on a KVM host with QEMU and pnmtopng. Keep the QMP socket private.

```sh
d=$(mktemp -d)
tools/archvm-run --display none --ram 4096 --qmp "$d/q" archvm-rc1-20261223-x86_64.iso &
test/archvm-gui.py "$d/q" "$d/clock.png" wait=50
# Inspect the image before sending each batch. The coordinates assume 1280 x 800.
test/archvm-gui.py "$d/q" "$d/confirmed.png" click=620,433 wait=8
```

The [action log](20261223T1007Z-archvm-luna-gui/actions.json) lists UTC request times and actions. Each batch maps to the arguments after the output PNG name in [the QMP driver](../test/archvm-gui.py). The early steps used an initial version of the driver. Step 09 had a test input quoting error. For a clean run, type the note as one argument, `'text=ArchVM GUI live test by Luna'`, save it as `/home/user/luna-gui-note.txt`, and continue from step 12. Wait for the indicated UI state rather than replaying blindly. Only selected screenshots are included.

## Menu and editor

- Click the [clock confirmation](20261223T1007Z-archvm-luna-gui/01boot.png). The panel changed to [Tor on](20261223T1007Z-archvm-luna-gui/03tor.png). The browser network check from the earlier UEFI run is separate.
- Click [Applications](20261223T1007Z-archvm-luna-gui/04menu.png), inspect [Accessories](20261223T1007Z-archvm-luna-gui/05accessories.png) and [Internet](20261223T1007Z-archvm-luna-gui/06internet.png), then select [Mousepad](20261223T1007Z-archvm-luna-gui/08editor.png). The [saved note](20261223T1007Z-archvm-luna-gui/11noteclean.png) had the intended text.
- Request [a missing file](20261223T1007Z-archvm-luna-gui/12missing.png) in the Open dialog. Mousepad opened a blank tab with that name without showing a warning. Try Save As with `/root/no-such-dir/note.txt`. GTK [rejected the invalid parent directory](20261223T1007Z-archvm-luna-gui/14badpath.png). This is an expected validation error.
- Dismiss the message, change the destination to `/home/user/luna-recovered.txt`, type text and [save successfully](20261223T1007Z-archvm-luna-gui/15recover.png). Append more text and try to close the editor. The [unsaved changes prompt](20261223T1007Z-archvm-luna-gui/16unsaved.png) appeared. Cancelling left the [modified text visible](20261223T1007Z-archvm-luna-gui/17cancel.png).
- Send 30 left clicks to the empty desktop next to the editor with `random=20261223,30,700,100,1200,700`, then Escape. The [menu still opened](20261223T1007Z-archvm-luna-gui/19menu.png). This covers desktop focus handling. It does not exercise controls inside the editor.
