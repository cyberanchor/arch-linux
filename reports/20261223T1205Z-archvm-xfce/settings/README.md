# XFCE Settings Manager

Luna visited the panels below in a fresh release guest. [Actions and timestamps](actions.json) show the precise navigation. The first captures included a black screen. Later pointer and keyboard input produced the normal GUI. This does not establish a boot failure.

| Area | Observations and evidence |
|---|---|
| Navigation | The [Whisker category](08settings.png) is shorter than the [manager opened with the gear button](17gear.png). |
| Appearance | [Theme](09appearance.png), [icons](10icons.png), [font controls](11fonts.png) and [other settings](12appearance_settings.png) opened. HighContrast carried a warning. |
| Desktop | Background [style None](14display.png) disables selecting an image. The [menu settings](16desktopmenu_tab.png) remain available. |
| Notifications | [General](18notifications.png), [appearance](19notifyappearance.png) and the [application list](20notifyapps.png) rendered. The empty list is a snapshot of this fresh session. |
| Display | The [virtual display](22display.png) used 1280 × 800. [Advanced profiles](23displayadvanced.png) were empty. No mode change was attempted. |
| Keyboard | [Behavior](24all.png), [shortcuts](25keyshortcuts.png) and [English US and Russian layouts](26keyboardlayout.png) were available. |
| Mouse | The [virtio tablet](27allsettings.png) was enabled. [Behavior](28mousebehavior.png) and [pointer themes](29mousetheme.png) opened. |
| Window Manager | [Style](30windowmanager.png), [shortcuts](31wmkeyboard.png), [focus](32wmfocus.png) and [advanced controls](33wmadvanced.png) rendered. |
| File manager | [Thunar preferences](35thunar.png) opened. [Advanced](37thunar_advanced.png) warns that GVfs is absent. The reviewer [confirmed this independently](../verify/58gvfs.png). See the [deletion test](../files/README.md). |
| Power | Searching for [power](38search_power.png) found no module. The [package list](../../../packages/archvm-desktop.txt) expressly excludes xfce4-power-manager. |
| Default applications | [Internet](39clear.png) uses LibreWolf Hardened. [Utilities](40utilities.png) has no preferred file manager or terminal. [Other associations](41others.png) are listed. |
| Panel | [Display](42panel.png), [Appearance](43panelappearance.png) and [Items](44panelitems.png) opened. Opacity controls require compositing, which was off. |

## Review

After manual selection, [Utilities shows Thunar and Xfce Terminal](../verify/60defaults.png). The initial utility defaults cause first-use prompts even though both programs are installed. The first-run experience would improve if the image supplied Thunar and Xfce Terminal as the defaults. The missing power module and unavailable trash support follow from the deliberately trimmed package selection.

The reviewer hovered the HighContrast warning. The [tooltip](../verify/29warning.png) explicitly says that the icon theme is incomplete. [Selecting it and opening Whisker](../verify/30contrast.png) still worked, as did [restoring Papirus-Dark](../verify/31restore.png). No specific missing icon in the active default theme was established.

The [logout dialog](45shutdownmenu.png) appeared at the end. These checks cover opening panels and the selected interactions recorded in the logs. They do not establish that every possible control value is accepted.
