# hardarch shell defaults
umask 077
export EDITOR=nano VISUAL=nano SUDO_EDITOR=nano
export HISTCONTROL=ignoreboth HISTSIZE=10000 HISTFILESIZE=20000 HISTTIMEFORMAT='%F %T '
shopt -s histappend 2>/dev/null
# idle text consoles log out after 10 minutes (graphical sessions are not affected)
case "$(tty 2>/dev/null)" in
  /dev/tty[0-9]*) TMOUT=600; readonly TMOUT; export TMOUT ;;
esac
