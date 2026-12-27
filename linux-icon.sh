#!/usr/bin/env bash
# Which icon does the desktop find after 0.5 -> 0.8? Asks GTK, as GNOME does, before and after.
set -euo pipefail
ask() { python3 - "$1" <<'P'
import sys,hashlib,gi
gi.require_version('Gtk','3.0')
from gi.repository import Gtk
t=Gtk.IconTheme(); t.set_custom_theme('hicolor')
for s in (48,128,256):
    i=t.lookup_icon('meet-scribe',s,0)
    print(sys.argv[1],s,i and i.get_filename(), i and i.get_filename() and hashlib.md5(open(i.get_filename(),'rb').read()).hexdigest()[:8])
P
}
$1 "$2" >/dev/null; ask old; ls -la --time-style=full-iso /usr/share/icons/hicolor/icon-theme.cache 2>/dev/null || echo "no icon cache"
$1 "$3" >/dev/null; ask new; ls -la --time-style=full-iso /usr/share/icons/hicolor/icon-theme.cache 2>/dev/null || echo "no icon cache"
grep -E "^(Icon|Exec|StartupWMClass)=" /usr/share/applications/meet-scribe.desktop
find /usr/share/icons/hicolor /usr/share/pixmaps -name 'meet-scribe*' | sort
