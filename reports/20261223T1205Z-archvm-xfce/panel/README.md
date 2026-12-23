# Panel and Whisker menu

The [Luna session](actions.json) used the shipped RC1. The [reviewer](../verify/actions.json) used a separate release guest. Adding a launcher shifted the right-hand panel items in the review guest. Locate controls by their labels before using recorded coordinates.

## Findings

**Lock Screen leaves the session accessible.** The user menu [offers Lock Screen](../verify/69user.png). The reviewer selected it with the mouse. The [desktop remained visible](../verify/70lock.png) and [Thunar opened](../verify/72unlocked.png) without authentication. A second attempt via the highlighted menu item and Enter left [Thunar open](../verify/73lock-again.png) and allowed [navigation to Downloads](../verify/74afterlock.png). The [package selection](../../../packages/archvm-desktop.txt) intentionally omits a locker and the [session configuration](../../../overlay-archvm/rootfs/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-session.xml) supplies an empty lock command. Hide or disable the action while this design is in use. Do not rely on this menu entry to secure the guest.

**First-use prompts.** The [terminal](44-terminal-launch.png) and [file manager](46-file-manager-launch.png) both asked for application selection. See the [independent check](../settings/README.md).

## Other checks

- Open [Favorites](06-applications.png), [Accessories](07-accessories.png), [Internet](08-internet.png), [Wallets](09-wallets.png), [Settings](10-settings.png) and [All Applications](11-all.png). Inspect wallet entries without opening accounts or making transactions.
- Search for [Mousepad](12-search-mousepad.png), [a missing name](13-search-no-match.png) and [LibreWolf](14-search-browser.png). Right-click to open [launcher actions](15-browser-context.png). The [panel browser button](28-hover-browser.png) opened [LibreWolf](29-browser-launch.png).
- Open [Window Buttons properties](20-button-properties.png). The Show tooltips checkbox [cleared](21-tooltip-off.png) and [returned](22-tooltip-off-2.png). The independent [before](../verify/54windowbuttons.png), [off](../verify/55tooltip.png) and [on](../verify/56tooltip.png) sequence confirmed the change.
- In RC1 the [Tor item](35-tor-click.png) opened the clock confirmation dialog. The [Tor tooltip](43-tor-tooltip.png) reported bootstrap status. The date button showed a [calendar](37-clock.png). The display icon opened [General](38-display.png) and [Advanced](39-display-advanced.png).
- The clipboard toggle changed [on](41-clip.png) and [off](42-clip-toggle-off.png). The tooltip reported no host connection. No clipboard data transfer was tested. The keyboard indicator switched [to Russian](47-keyboard-status.png) and [back to US](48-keyboard-us.png).
- The [user menu](49-power-menu.png) offered a [shutdown confirmation](50-shutdown.png). All four QEMU processes exited with status 0 after the guest shutdown clicks. The last screenshot request could no longer reach QMP.
