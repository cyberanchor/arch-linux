# XFCE desktop and file operations

Luna operated this guest through the GUI. The [action log](actions.json) includes unsuccessful input attempts. Steps 11, 20, 33, 34 and 47 did not return a screenshot. Unsupported driver arguments such as `dbl=` and `del` are test harness errors. The later screenshots show the actual results.

| Scenario | Result and evidence |
|---|---|
| Open file manager from the [background menu](04background.png), Favorites or the panel | All three paths asked the user to pick a default application. See [menu](05menu.png), [Favorites](07favfile.png) and [panel](09foldericon.png). Selecting Thunar opened [Home](16thunar.png). |
| Compare GTK Open with Thunar | [Mousepad's file chooser](13home.png) lists Desktop in its sidebar but shows only Downloads under Home. [Show Hidden Files](19hidden.png) in Thunar explains why its status bar counted more folders. Desktop was absent from the directory listing. |
| Create and rename a folder | In [empty Downloads](22openDownloads.png), open the [context menu](23create.png), use [Create Folder](24folderdialog.png), create [gui-test](25created.png), and use F2 to rename it to [gui-renamed](26rename.png). Both operations succeeded. |
| Try a duplicate name | Create a [second test folder](40newfolder.png) in Home using Ctrl+Shift+N. Renaming to an existing name raised the [expected error](42renameother.png). Both folders remained after [dismissal](43closeerror.png). |
| Check deletion | Ordinary Delete [asked for permanent deletion](44deleteone.png). Confirming removed [the disposable folder](45confirmdelete.png). A later click selected [.config](46deleteother.png) after the grid reflowed. That prompt was [cancelled](48canceldelete.png) and the directory remained. The earlier [Downloads prompt](35deletefolder.png) was also cancelled. |
| End session | The [shutdown dialog](52logout.png) appeared. The final click closed QMP before a new screenshot could be taken. |

## Independent review and recommendations

The reviewer reproduced the missing defaults and folders in a separate guest. See the [initial home](../verify/05home.png) and [folder preview](../verify/08preview.png). In this session ordinary Delete on [DeleteProbe](../verify/47delete.png) also offered permanent deletion. [Escape preserved the folder](../verify/48cancel.png). Check the selected name after a layout change before confirming deletion.

The [desktop package list](../../../packages/archvm-desktop.txt) intentionally omits GVfs. [Thunar reports the resulting limits](../settings/37thunar_advanced.png) on trash, removable media and remote locations. A cosmetic Trash shortcut would not restore that functionality. Keep the confirmation prominent and describe the lack of a trash folder in user instructions.

The [desktop icon setting](../verify/34desktop-icons.png) defaults to None. File/launcher icons expose [Home and File System](../verify/35fileicons.png) and [Create Folder and Create Document](../verify/36desktopmenu.png). Returning to None [hides the icons](../verify/37backtonone.png) and brings back the [application-only background menu](../verify/38menu.png).

**Discoverability issue.** In the review VM with a Desktop directory, search for Mousepad in Whisker, right-click and choose [Add to Desktop](../verify/39search.png). The [launcher file exists in Thunar](../verify/50contents.png) but the [desktop stays empty](../verify/51hidden.png). Choosing Settings → Desktop → Desktop Icons → File/launcher icons [reveals the launcher and test folder](../verify/52visible.png). If keeping the empty desktop by default, explain how to enable icons next to the launcher instructions. The reviewer also exercised removing and restoring a favorite and adding a panel launcher. These changes were confined to the disposable guest.
