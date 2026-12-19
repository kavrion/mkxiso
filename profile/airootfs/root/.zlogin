# Start the Kavrion installer on tty1 unless an automation mode is active.
if grep -Fqa 'kavrion.auto=1' /proc/cmdline || grep -Fqa 'xauto=1' /proc/cmdline; then
    exit 0
fi
if grep -Fqa 'kavrion.no_tui=1' /proc/cmdline; then
    exit 0
fi
if [ "$(tty)" = "/dev/tty1" ] && [ -x /usr/bin/xinstall ] && [ ! -e /run/kavrion-installer.started ]; then
    : > /run/kavrion-installer.started
    exec /usr/bin/xinstall
fi
