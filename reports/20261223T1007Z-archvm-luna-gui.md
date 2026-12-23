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

## Browser navigation and incomplete input

After [launching Mousepad again](20261223T1007Z-archvm-luna-gui/20editor.png), choose the [first entry under Internet](20261223T1007Z-archvm-luna-gui/21internet.png), LibreWolf Hardened with WebAssembly enabled. The [browser started](20261223T1007Z-archvm-luna-gui/22browser-start.png).

**Unexpected search.** With Ctrl+L, typing `https://example.org` at roughly 120 ms per key and immediately submitting [did not load the requested page](20261223T1007Z-archvm-luna-gui/23example.png). The retry [showed DuckDuckGo results for “h”](20261223T1007Z-archvm-luna-gui/24url.png). An earlier UEFI session with the standard Hardened launcher also produced a search for “h” when entering a different HTTPS URL. This matters because the browser can submit part of an intended address as a search. Only synthetic test strings were used.

**Recovery.** With F6, Ctrl+A and fresh input, the [address field contained example.org](20261223T1007Z-archvm-luna-gui/27typing.png) while the search suggestion still showed “e”. Submitting in a separate batch [loaded Example Domain](20261223T1007Z-archvm-luna-gui/28site.png). The change in focus and the longer delay before submission were not tested independently. The symptom occurred with QMP input. It has not been isolated to LibreWolf, the guest desktop or the virtual keyboard.

**Rendering.** The same screenshot shows a line of missing glyph boxes between the Arabic and French text. English, French and Russian text is legible. The session did not identify the font responsible.

## More click tests

Luna used browser [Back](20261223T1007Z-archvm-luna-gui/29back.png), [Forward and the bookmark star](20261223T1007Z-archvm-luna-gui/30forward.png). The file manager panel icon at (170, 14) was clicked immediately before a burst of ten clicks on Applications. A [preferred application chooser](20261223T1007Z-archvm-luna-gui/31bookmark-cancel.png) appeared and [Cancel](20261223T1007Z-archvm-luna-gui/32filemgr-cancel.png) dismissed it. The combined sequence does not establish that the burst caused the dialog.

The following batches ran with Mousepad in the foreground. Each rapid left click uses approximately 40 ms for positioning and 40 ms each for button down and release, plus QMP round trips.

| Input to the driver | Target and observed result |
|---|---|
| `random=20261224,25,15,70,300,73 esc` | 25 positions along the [Mousepad menu bar](20261223T1007Z-archvm-luna-gui/33mousepad-active.png). Escape returned control to the editor. |
| `rapid=60,14,15 esc` | 15 clicks on [Applications alone](20261223T1007Z-archvm-luna-gui/34app-rapid.png). The desktop remained responsive. |
| `random=5005,25,20,120,620,520 'text=Input after randomized clicks'` | 25 positions over the document area. The [entire line appeared](20261223T1007Z-archvm-luna-gui/35editor-stress.png) and the [original note tab](20261223T1007Z-archvm-luna-gui/36reopen.png) could be selected. |

These three seeded batches across the session total 80 random clicks (30 desktop, 25 menu bar, 25 document). The repeated fixed-position clicks are counted separately. No persistent hang or desktop crash was observed in these batches.

## Keyboard and file round trip

Click the [layout indicator](20261223T1007Z-archvm-luna-gui/37lang.png) and type the physical keys `ghbdtn` in a new Mousepad document. The panel showed RU and the editor displayed [“привет”](20261223T1007Z-archvm-luna-gui/38ru.png). Click again to [return to US](20261223T1007Z-archvm-luna-gui/39us.png). Select the editor, [close the saved note tab](20261223T1007Z-archvm-luna-gui/42close-again.png) and reopen `/home/user/luna-gui-note.txt` with Ctrl+O. The [saved note opened](20261223T1007Z-archvm-luna-gui/43open-saved.png) in the same live session. This check covers reopening a file before shutdown, with no expectation of persistence across boots.

## Shutdown and limits

From Applications, click the power icon, then [Shut Down](20261223T1007Z-archvm-luna-gui/44logout-menu.png). QEMU exited with status 0 before the driver could take another screenshot. There were 44 screenshot checkpoints and a final shutdown action. This was one interactive session on a disposable VM. It did not cover every installed program, wallet operations, or long-duration load.
