# Changes tested between RC1 and RC2

This [70-step GUI run](actions.json) used a disposable RC1 RELEASE-TEST VM on December 23. It had a serial console and SELinux enforcing. The reviewer applied changes to its RAM filesystem, assigned the new unit the same SELinux label as tor.service, extracted the three locally built packages and restarted LightDM with clean XFCE preferences. The log covers GUI actions only. The two release reports cover [the RC2 build](../../20261223T1447Z-archvm-rc2.md) and [the subsequent login fix and rebuild](../../20261223T1530Z-archvm-rc2-logout.md).

## Tor

- The [panel dialog](03menu.png) supported [switching to Russian and requesting fresh circuits](04change.png). The service confirmed the event and Tor kept PID 2482. A request with Tor stopped did not start it.
- [Restart](07restart.png) led to [bootstrap](08restart.png) and [reconnection](09bootstrap.png) with PID 4376. After [Stop](17stopped.png), [clock confirmation](20clock.png) started Tor again.
- After translating the confirmation buttons, [six rapid clicks](66change.png) produced a cooldown. [Stop](67stop.png) followed by [Enter](68cancel.png) kept Tor active. PID 7755 was unchanged and the new-circuits unit returned success. The desktop user does not need the control cookie. No exit address or browser identity change was tested.

## Desktop

- The panel opened [Thunar with eight XDG folders](23home.png). Ctrl+Alt+T opened [Terminal](24terminal.png) directly and [ifconfig](25ifconfig.png) listed both interfaces. Ctrl+Shift+Esc launched [htop](26htop.png), Alt+F2 [Application Finder](27finder.png), Alt+F1 [Applications](28apps.png).
- Default Applications opened from favorites. [Internet](29defaults.png) had LibreWolf Hardened and no mail client. [Utilities](43utilities.png) had Thunar and Xfce Terminal. [Others](44others.png) listed MIME associations.
- [Desktop right-click](37desktop.png) included creation actions and an Applications submenu. The [account menu](30actions.png) omitted the ineffective lock command. There is no guest screen lock. The [shutdown dialog](70confirm.png) appeared and the VM exited with status 0.

## Tooltips and notifications

1. The [Tor tooltip](10hover.png) remained [after moving away](12away.png). It even showed an old active state [after Stop](17stopped.png). The clipboard [notification](13clip.png) disappeared while [tooltips remained](15clipaway.png). Turning on compositing [did not resolve it](41away.png).
2. After setting GDK_CORE_DEVICE_EVENTS=1 and starting a fresh X11 session, the Tor tooltip [appeared](50coretor.png), [cleared](51coreaway.png) and [stayed gone](52corelate.png). The [clipboard](53coreclip.png) and [file manager](55corefile.png) tooltips also [cleared](54coreaway.png) [on leave](56coreaway.png).
3. The [clipboard notification](57notify.png) [expired](58notifyaway.png) and [sync was switched off](59clipoff.png). There was no host clipboard attached. [Alt+Shift still changed the typed text](61coremouse.png). A final [Tor hover](62hover.png) [cleared](63away.png) and [stayed cleared](64away.png). These are QEMU virtio tablet observations.
