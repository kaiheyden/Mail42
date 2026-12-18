#!/usr/bin/env bash
# Nächtliche Tests der Mac-App (siehe tests/README.md). Prüft die veröffentlichte Testversion
# (Mail42.dmg, dieselbe Datei wie bei Kai) auf einem Mac mit Apple-Chip bei GitHub:
#   1. jede Ansicht öffnet ohne Absturz (Beispielmails, Startoption --view=…),
#   2. Bedienen über Tastenkürzel und Bedienungshilfen (wenn der Rechner das erlaubt),
#   3. Dauertest: App läuft DAUER Minuten und wird dabei bedient; Speicher wird mitgeschrieben.
#   tests/mac/klicktest.sh Mail42.dmg [DAUER_MINUTEN]
set -uo pipefail
dmg="$1"; minutes="${2:-30}"
out="${M42_OUT:-mactest}"; mkdir -p "$out"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
pass=0; failed=0; lines=()
ok()   { pass=$((pass + 1)); lines+=("- ✅ $1"); echo "OK      $1"; }
bad()  { failed=$((failed + 1)); lines+=("- ❌ $1: $2"); echo "FEHLER  $1: $2"; echo "::error::Mac-Test „$1“: $2"; }

mnt=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$dmg" >/dev/null || { echo "::error::DMG lässt sich nicht öffnen"; exit 1; }
rm -rf /tmp/Mail42.app && cp -R "$mnt/Mail42.app" /tmp/ && hdiutil detach "$mnt" >/dev/null
xattr -dr com.apple.quarantine /tmp/Mail42.app 2>/dev/null || true
bin=/tmp/Mail42.app/Contents/MacOS/Mail42
defaults read /tmp/Mail42.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null | sed 's/^/Version: /'
crashes() { ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -ci mail42 || true; }
crash_text() { f=$(ls -t ~/Library/Logs/DiagnosticReports/*Mail42* 2>/dev/null | head -1); [ -n "$f" ] && head -80 "$f"; }

# ---------------------------------------------------------------- 1. Jede Ansicht öffnet
views="home inbox message selection compose settings settings-pro calendar week day reminder calsearch contacts
attachments outbox search sort signature window pdf aufraeumen aufraeumen-start bigthought widgets leiste ortsmenue
collapsed compact medium header team servers away eventhint invitation newsletter updates intro game"
for v in $views; do
  dir=$(mktemp -d)
  before=$(crashes)
  args=(--data-dir="$dir" --demo --view="$v" --theme=light --shot="$out/ansicht-$v.png" --shot-delay=6)
  [ "$v" != intro ] && args+=(--no-intro)
  "$bin" "${args[@]}" >"$out/ansicht-$v.log" 2>&1 &
  pid=$!
  for _ in $(seq 1 40); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  if kill -0 $pid 2>/dev/null; then kill $pid; wait $pid 2>/dev/null; code=hang; else wait $pid; code=$?; fi
  if [ "$(crashes)" != "$before" ]; then bad "Ansicht $v" "Absturz"; crash_text
  elif [ ! -s "$out/ansicht-$v.png" ]; then bad "Ansicht $v" "kein Bild (Exit $code)"; tail -5 "$out/ansicht-$v.log"
  else ok "Ansicht $v"; fi  # Ansichten mit offenem Blatt beenden sich nach dem Foto nicht selbst: kein Fehler
done

# ---------------------------------------------------------------- 2. Bedienen
dir=$(mktemp -d)
"$bin" --data-dir="$dir" --demo --no-intro >"$out/bedienen.log" 2>&1 &
pid=$!
sleep 12
osa() { osascript -e "$1" 2>&1; }
front() { osa 'tell application "System Events" to set frontmost of (first process whose unix id is '"$pid"') to true' >/dev/null; }
keys() { front; osa 'tell application "System Events" to '"$1" >/dev/null; sleep "${2:-1.5}"; }
texts() { # alle Beschriftungen in allen Fenstern der App (Bedienungshilfen)
  osa 'tell application "System Events" to tell (first process whose unix id is '"$pid"')
    set out to {}
    repeat with w in windows
      try
        set out to out & {"FENSTER " & (name of w as text)}
      end try
      repeat with e in (entire contents of w)
        repeat with p in {"name", "description", "value", "title"}
          try
            if p as text is "name" then set t to name of e
            if p as text is "description" then set t to description of e
            if p as text is "value" then set t to value of e
            if p as text is "title" then set t to title of e
            if t is not missing value and (t as text) is not "" then set out to out & {t as text}
          end try
        end repeat
      end repeat
    end repeat
    set AppleScript'"'"'s text item delimiters to linefeed
    return out as text
  end tell'
}
frontname() { osa 'tell application "System Events" to tell (first process whose unix id is '"$pid"') to get name of front window'; }
close_compose() { # alle Neben-Fenster (Schreiben, Einstellungen) schließen, nie das Hauptfenster (sonst endet die App)
  local i n
  for i in 1 2 3 4; do
    # Über den Schließen-Knopf des Fensters selbst: Tastenkürzel landen nach dem Aktivieren oft im Hauptfenster.
    n=$(osa 'tell application "System Events" to tell (first process whose unix id is '"$pid"')
      repeat with w in windows
        if name of w is not "Mail42" then
          set t to name of w
          click (first button of w whose subrole is "AXCloseButton")
          return t
        end if
      end repeat
      return ""
    end tell')
    [ -z "$n" ] && return 0
    sleep 1.5; discard
  done
}
probe=$(osa 'tell application "System Events" to tell (first process whose unix id is '"$pid"') to get name of windows')
if echo "$probe" | grep -qiE "not allowed|nicht erlaubt|-1719|-25211|assistive"; then
  echo "::warning::Bedienungshilfen auf diesem Rechner gesperrt: nur Start- und Ansichtstests, Dauertest ohne Bedienung."
  ax=0
else
  ax=1
  echo "Fenster: $probe"
  echo "--- Beschriftungen am Anfang:"; texts | head -60
fi
see() { texts | grep -qiE "$1"; }
discard() { # „Verwerfen“ im Dialog „Mail schließen?“ anklicken (in jedem Fenster der App)
  front
  osa 'tell application "System Events" to tell (first process whose unix id is '"$pid"')
    repeat with w in windows
      try
        click (first button of (entire contents of w) whose name is "Verwerfen")
        return "ok"
      end try
    end repeat
  end tell' >/dev/null
  sleep 1.5
}
close_ask() {
  local n; n=$(frontname); echo "   vorderes Fenster: $n"
  [ "$n" = "Mail42" ] && return 0   # kein Schreibfenster offen: nicht das Hauptfenster schließen
  keys 'keystroke "w" using command down' 2
}
del_undo() {
  keys 'keystroke "2" using command down' 2; keys 'key code 125' 1
  keys 'key code 51' 2; keys 'keystroke "z" using command down' 3
}
step() { # step "Name" "Muster" befehl…
  local name="$1" pattern="$2"; shift 2
  "$@"
  if ! kill -0 $pid 2>/dev/null; then bad "$name" "App abgestürzt"; crash_text; return 1; fi
  if [ -n "$pattern" ] && ! see "$pattern"; then
    screencapture -x "$out/fehler-${name// /-}.png" 2>/dev/null
    bad "$name" "„${pattern}“ nicht zu sehen"; texts | head -40; return 1
  fi
  ok "$name"
}
if [ "$ax" = 1 ]; then
  step "Alle Eingänge (⌘2)" "" keys 'keystroke "2" using command down' 3
  step "Mail auswählen (Pfeil runter)" "" keys 'key code 125' 2
  step "Mail auswählen (Pfeil runter)" "" keys 'key code 125' 2
  step "Antworten (⌘R) öffnet Schreibfenster" "FENSTER (AW|Re): " keys 'keystroke "r" using command down' 3
  step "Text tippen" "" keys 'keystroke "Test vom Klicktest"' 1
  step "Schließen fragt nach (⌘W)" "Verwerfen|Mail schließen" close_ask
  step "Verwerfen schließt das Fenster" "" discard
  step "Neue Mail (⌘N)" "FENSTER Neue Mail" keys 'keystroke "n" using command down' 3
  step "Leere Mail schließen ohne Nachfrage" "" close_compose
  step "Suche (⌘K)" "" keys 'keystroke "k" using command down' 1.5
  step "Suchbegriff Rechnung" "" keys 'keystroke "Rechnung"' 3
  step "Suche schließen (Esc)" "" keys 'key code 53' 1.5
  step "Einstellungen (⌘,)" "" keys 'keystroke "," using command down' 3
  step "Einstellungen schließen" "" close_compose
  step "Löschen (⌫) und Rückgängig (⌘Z)" "" del_undo
  step "Startseite (⌘1)" "" keys 'keystroke "1" using command down' 2
fi
kill $pid 2>/dev/null; wait $pid 2>/dev/null

# ---------------------------------------------------------------- Speicher-Diagnose (M42_DIAG=1)
# Je ein Abschnitt pro Tätigkeit, damit sich zeigt, welche den Speicher wachsen lässt.
if [ "${M42_DIAG:-0}" = 1 ] && [ "$ax" = 1 ]; then
  dir=$(mktemp -d)
  "$bin" --data-dir="$dir" --demo --no-intro >"$out/diag.log" 2>&1 &
  pid=$!
  sleep 15
  rss() { echo $(( $(ps -o rss= -p $pid 2>/dev/null || echo 0) / 1024 )); }
  objects() { heap "$pid" 2>/dev/null | grep -E "^ +[0-9]+ +[0-9]+ +[0-9.]+ " | sort -k1 -nr | head -25; }
  phase() { # phase NAME RUNDEN befehl…
    local name="$1" rounds="$2"; shift 2
    local a; a=$(rss)
    for _ in $(seq 1 "$rounds"); do "$@"; kill -0 $pid 2>/dev/null || break; done
    sleep 5
    local b; b=$(rss)
    local w; w=$(osa 'tell application "System Events" to count windows of (first process whose unix id is '"$pid"')')
    echo "DIAG $name: $a → $b MB (+$((b - a)) MB in $rounds Runden), offene Fenster: $w"
    lines+=("- ℹ️ Speicher bei „${name}“: $a → $b MB (+$((b - a)) MB in $rounds Runden)")
  }
  p_idle() { sleep 3; }
  p_compose() { keys 'keystroke "n" using command down' 1.5; close_compose; }
  p_switch() { keys 'keystroke "1" using command down' 1; keys 'keystroke "2" using command down' 1; }
  p_search() { keys 'keystroke "k" using command down' 0.5; keys 'keystroke "Angebot"' 1; keys 'key code 53' 0.5; keys 'key code 53' 0.5; }
  p_reply() { keys 'keystroke "2" using command down' 1; keys 'key code 125' 0.8; keys 'keystroke "r" using command down' 1.5; keys 'keystroke "Hallo"' 0.8; close_compose; keys 'key code 53' 0.5; }
  p_round() { # genau eine Runde des Dauertests
    for k in 'keystroke "2" using command down' 'key code 125' 'key code 125' 'key code 126' \
             'keystroke "r" using command down' 'keystroke "Hallo"' CLOSE 'key code 53' \
             'keystroke "k" using command down' 'keystroke "Angebot"' 'key code 53' 'keystroke "1" using command down' \
             'keystroke "n" using command down' CLOSE; do
      if [ "$k" = CLOSE ]; then close_compose; else keys "$k" 0.8; fi
    done
  }
  p_read() { keys 'key code 125' 0.8; keys 'key code 125' 0.8; keys 'key code 126' 0.8; keys 'key code 126' 0.8; }
  keys 'keystroke "2" using command down' 2
  echo "--- Objekte am Anfang:"; objects
  phase "nichts tun" 60 p_idle
  phase "Neue Mail öffnen und schließen" 60 p_compose
  phase "Startseite ↔ Liste" 60 p_switch
  phase "Suchen" 40 p_search
  keys 'keystroke "2" using command down' 2
  phase "Mails nacheinander lesen" 60 p_read
  phase "Antworten, tippen, schließen" 40 p_reply
  phase "Runde wie im Dauertest" 30 p_round
  echo "--- Objekte am Ende:"; objects
  vmmap --summary "$pid" 2>/dev/null | sed -n '/REGION TYPE/,/TOTAL/p' | sort -k3 -h | tail -25
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
fi

# ---------------------------------------------------------------- 3. Dauertest
dir=$(mktemp -d)
before=$(crashes)
"$bin" --data-dir="$dir" --demo --no-intro >"$out/dauer.log" 2>&1 &
pid=$!
sleep 15
end=$(( $(date +%s) + minutes * 60 ))
echo "Minute,RSS_MB" > "$out/speicher.csv"
start_rss=""; max_rss=0; n=0; died=""
while [ "$(date +%s)" -lt "$end" ]; do
  if ! kill -0 $pid 2>/dev/null; then died="nach $n Runden"; break; fi
  if [ "$ax" = 1 ]; then
    for k in 'keystroke "2" using command down' 'key code 125' 'key code 125' 'key code 126' \
             'keystroke "r" using command down' 'keystroke "Hallo"' CLOSE 'key code 53' \
             'keystroke "k" using command down' 'keystroke "Angebot"' 'key code 53' 'keystroke "1" using command down' \
             'keystroke "n" using command down' CLOSE; do
      if [ "$k" = CLOSE ]; then close_compose; else keys "$k" 0.8; fi
    done
  else
    sleep 30
  fi
  n=$((n + 1))
  rss=$(( $(ps -o rss= -p $pid 2>/dev/null || echo 0) / 1024 ))
  [ -z "$start_rss" ] && start_rss=$rss
  [ "$rss" -gt "$max_rss" ] && max_rss=$rss
  echo "$(( (minutes * 60 - (end - $(date +%s))) / 60 )),$rss" >> "$out/speicher.csv"
done
end_rss=$(( $(ps -o rss= -p $pid 2>/dev/null || echo 0) / 1024 ))
[ "$ax" = 1 ] && echo "Offene Fenster am Ende des Dauertests: $(osa 'tell application "System Events" to get name of every window of (first process whose unix id is '"$pid"')')"
kill $pid 2>/dev/null; wait $pid 2>/dev/null
if [ -n "$died" ] || [ "$(crashes)" != "$before" ]; then
  bad "Dauertest $minutes Minuten" "App beendet/abgestürzt $died"; crash_text; tail -30 "$out/dauer.log"
else
  ok "Dauertest $minutes Minuten ($n Runden, Speicher $start_rss → $end_rss MB, höchstens $max_rss MB)"
  if [ -n "$start_rss" ] && [ "$end_rss" -gt $(( start_rss * 2 + 150 )) ]; then
    bad "Speicher im Dauertest" "wächst stark: $start_rss → $end_rss MB"
  fi
fi

{
  echo "### Mac: $pass von $((pass + failed)) grün"
  echo
  printf '%s\n' "${lines[@]}"
} | tee -a "$summary" > "$out/ergebnis.md"
cat "$out/ergebnis.md"
[ "$failed" -eq 0 ]
