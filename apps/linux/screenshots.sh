#!/bin/bash
# Startet Mail42 mit dem Demo-Postfach in einem unsichtbaren Bildschirm und macht Bildschirmfotos
# jeder Ansicht. Bricht ab, wenn die App nicht startet oder abstürzt.
#   screenshots.sh <pfad/zu/mail42> <zielordner>
set -u
BIN=$(readlink -f "$1"); OUT=$2
mkdir -p "$OUT"
export GDK_BACKEND=x11 GSK_RENDERER=cairo LIBGL_ALWAYS_SOFTWARE=1 NO_AT_BRIDGE=1 GTK_A11Y=none WEBKIT_DISABLE_COMPOSITING_MODE=1
fail=0
shot() { # ansicht design wartezeit
  local view=$1 theme=$2 wait=$3
  rm -rf "$HOME/.local/share/Mail42-Demo"
  xvfb-run -a -s "-screen 0 1440x900x24" bash -c "
    '$BIN' --demo --view $view --theme $theme > '$OUT/$view-$theme.log' 2>&1 &
    pid=\$!
    sleep $wait
    if ! kill -0 \$pid 2>/dev/null; then echo 'ABGESTÜRZT: $view'; exit 1; fi
    import -window root '$OUT/$view-$theme.png'
    kill \$pid; wait \$pid 2>/dev/null; true
  " || { fail=1; tail -20 "$OUT/$view-$theme.log"; }
}
shot intro dark 7
shot home dark 5
shot home light 5
shot mail light 5
shot reader light 6
shot reader dark 6
shot compose light 5
shot calendar light 5
shot bigthought dark 4
shot settings light 5
shot account light 5
shot ablage light 9
ls -la "$OUT"
exit $fail
