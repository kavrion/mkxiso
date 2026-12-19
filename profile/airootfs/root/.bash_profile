# Kavrion live login profile for bash.
[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"

if grep -Fqa 'kavrion.auto=1' /proc/cmdline 2>/dev/null || grep -Fqa 'xauto=1' /proc/cmdline 2>/dev/null; then
    :
elif grep -Fqa 'kavrion.no_tui=1' /proc/cmdline 2>/dev/null; then
    :
elif [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -x /usr/bin/xinstall ] && [ ! -e /run/kavrion-installer.started ]; then
    : > /run/kavrion-installer.started 2>/dev/null || true
    exec /usr/bin/xinstall
fi
