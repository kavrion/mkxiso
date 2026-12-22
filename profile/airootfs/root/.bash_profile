# Start the X installer on tty1 unless an automation mode is active.
[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"
if [ -x /root/.automated_script.sh ]; then
    /root/.automated_script.sh
fi
if grep -Fqa 'kavrion.auto=1' /proc/cmdline 2>/dev/null || grep -Fqa 'xauto=1' /proc/cmdline 2>/dev/null; then
    :
elif grep -Fqa 'kavrion.no_tui=1' /proc/cmdline 2>/dev/null; then
    :
elif [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -x /usr/bin/xinstall ] && [ ! -e /run/kavrion-installer.started ]; then
    : > /run/kavrion-installer.started 2>/dev/null || true
    /usr/bin/xinstall
    echo "xinstall finished; dropping to the autologged shell (xpm and xpm-aur ready)."
fi
