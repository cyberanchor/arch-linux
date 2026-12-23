# Keyboard, panel and desktop in shipped RC1

Luna drove a separate guest through the [recorded QMP actions](actions.json). Codex reviewed the captures before publication. This run used an unmodified release.

- US keys ghbdtn produced [привет with left Alt+Shift](04-alt-shift.png), then [Latin text](05-alt-shift-back.png). [Right Alt+Shift](06-right-modifiers.png) and [Shift+Alt](07-shift-alt.png) also changed the layout.
- [Ctrl+Alt+T](08-ctrl-alt-t.png) needed a first-use terminal choice. [Alt+F2](09-terminal-cancel.png) failed because xfce4-appfinder was missing.
- Alt+Tab, minimize and restore via [task buttons](15-task-context.png), Ctrl+Alt+D, Alt+F10 and Super+E worked. [Alt+F4 on unsaved text](23-alt-f4-unsaved.png) allowed [Cancel](24-cancel-unsaved.png).
- [Desktop right-click](26-background-context.png) exposed the launcher list. Clicking [Internet](28-background-internet.png) then LibreWolf opened [the browser](29-launch-from-menu.png). The first hover attempt did not open the submenu.
- The [Mousepad tooltip](30-window-tooltip.png) cleared after [2 seconds](31-tooltip-after-2s.png) and stayed gone [10 seconds later](32-tooltip-after-10s.png). The [Tor tooltip](33-tor-tooltip.png) was still visible after [2 seconds](34-tor-after-2s.png) and [another 10](35-tor-after-10s.png). The [second move](36-tor-replay-2s.png) left it [visible](37-tor-replay-10s.png). Frames 33 and 34 are byte-identical, as are 35 and 36. There is no evidence of a brief disappearance.
- With unsaved Mousepad text and LibreWolf open, [Shut Down](43-shutdown-hover.png) removed [the panel](44-shutdown-confirm.png). [Windows remained visible](48-wake.png) and QMP remained responsive. The operator finished with QMP system_powerdown. The screenshots do not identify the blocking process.

Luna judged layout switching reliable and the missing shortcuts the main usability gap. The reviewer also considers stale Tor state a priority because an old tooltip can contradict a newer panel label.
