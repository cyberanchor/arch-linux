# hardarch desktop defaults live in /etc/xdg/hardarch and take precedence over package defaults
case ":${XDG_CONFIG_DIRS:-}:" in *:/etc/xdg/hardarch:*) ;; *) export XDG_CONFIG_DIRS="/etc/xdg/hardarch:${XDG_CONFIG_DIRS:-/etc/xdg}" ;; esac
