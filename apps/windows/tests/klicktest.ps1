# Automatische Klicktests der Grundfunktionen.
#
# Startet Mail42 mit den Beispieldaten und bedient die App so, wie es ein Mensch tun würde:
# Mail öffnen, antworten, löschen und zurückholen, verschieben, Doppelklick, Anhang ansehen.
# Läuft bei jedem Build, damit ein Fehler in diesen Grundfunktionen auffällt, bevor jemand die App bekommt.
#
# Aufruf (Windows PowerShell 5.1):  klicktest.ps1 -Exe publish\Mail42\Mail42.exe -ShotDir screenshots
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [string]$ShotDir = "screenshots"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class M42Input {
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr handle);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr handle, int command);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr handle, int x, int y, int width, int height, bool repaint);
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        Thread.Sleep(600); // der Zeiger ruht kurz auf dem Ziel, wie bei einem Menschen
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
    // Ein unruhiger Klick: Die Maus rutscht bei gedrückter Taste ein Stück weiter.
    public static void SlipClick(int x, int y) {
        SetCursorPos(x, y);
        Thread.Sleep(600);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        for (int i = 1; i <= 4; i++) {
            Thread.Sleep(25);
            SetCursorPos(x + i * 3, y + i);
            mouse_event(0x0001, 0, 0, 0, UIntPtr.Zero);
        }
        Thread.Sleep(40);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    // Bewegt die Maus als echte Eingabe genau auf einen Bildschirmpunkt (0x8000 = absolute Angabe).
    public static void MoveTo(int x, int y) {
        int w = Math.Max(2, GetSystemMetrics(0)), h = Math.Max(2, GetSystemMetrics(1));
        mouse_event(0x8001, (uint)(x * 65535 / (w - 1)), (uint)(y * 65535 / (h - 1)), 0, UIntPtr.Zero);
    }
    // Ziehen mit gedrückter Maustaste, in kleinen Schritten wie von Hand.
    public static void Drag(int x, int y, int dx, int dy) {
        SetCursorPos(x, y);
        Thread.Sleep(600);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        // Echte Bewegungen an genaue Stellen: Den Zeiger nur zu versetzen, kommt bei gedrückter Taste nicht
        // als Bewegung an, und Schritte relativ zur alten Stelle verfälscht die Mausbeschleunigung.
        for (int i = 1; i <= 12; i++) {
            Thread.Sleep(30);
            MoveTo(x + dx * i / 12, y + dy * i / 12);
        }
        Thread.Sleep(60);
        MoveTo(x + dx, y + dy);
        Thread.Sleep(250);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
    public static void DoubleClick(int x, int y) {
        SetCursorPos(x, y);
        Thread.Sleep(200);
        for (int i = 0; i < 2; i++) {
            mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
            mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
            Thread.Sleep(90);
        }
    }
}
"@

$AE = [System.Windows.Automation.AutomationElement]
$Scope = [System.Windows.Automation.TreeScope]
$Type = [System.Windows.Automation.ControlType]

function ById([string]$id) { New-Object System.Windows.Automation.PropertyCondition($AE::AutomationIdProperty, $id) }
function ByName([string]$name) { New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, $name) }
function ByType($type) { New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $type) }
function Both($a, $b) { New-Object System.Windows.Automation.AndCondition($a, $b) }

# Alle Fenster der App, auch aufgeklappte Menüs.
function Get-AppWindows {
    $mine = New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty, $script:AppPid)
    @($AE::RootElement.FindAll($Scope::Children, $mine))
}

function Find-One($condition, $within = $null) {
    $roots = if ($within) { @($within) } else { Get-AppWindows }
    foreach ($root in $roots) {
        try {
            $found = $root.FindFirst($Scope::Descendants, $condition)
            if ($found) { return $found }
        } catch { }
    }
    return $null
}

function Find-All($condition, $within = $null) {
    $roots = if ($within) { @($within) } else { Get-AppWindows }
    $all = @()
    foreach ($root in $roots) {
        try { $all += @($root.FindAll($Scope::Descendants, $condition)) } catch { }
    }
    return , $all
}

# Wartet, bis die Prüfung etwas liefert. Liefert sonst $null.
function Wait-For([scriptblock]$check, [double]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $result = & $check
            if ($result) { return $result }
        } catch { }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $until)
    return $null
}

function Need($value, [string]$message) {
    if (-not $value) { throw $message }
    return $value
}

function Click($element) {
    $element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

# Einen Menüeintrag auslösen, egal ob er ein Knopf, ein Schalter, eine Auswahl oder ein Untermenü ist.
function Activate($element) {
    try { $element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); return } catch { }
    try { $element.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle(); return } catch { }
    try { $element.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select(); return } catch { }
    $element.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
}

function Menu-Entry([string]$like) {
    return (Wait-For { (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_) -like $like } | Select-Object -First 1 } 6)
}

# Einen Eintrag der Seitenleiste öffnen, zum Beispiel "home" (Start) oder "all-inboxes" (Eingang).
function Open-Nav([string]$key) {
    $item = Need (Wait-For { Find-One (ById ("Nav_" + $key)) $script:Main } 10) "Der Eintrag $key fehlt in der Seitenleiste"
    try { $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); return } catch { }
    $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
}

# Wo Knöpfe und Kacheln der Startseite auf dem Bildschirm liegen. Die App schreibt das mit --test-hooks
# selbst auf (links;oben;rechts;unten), weil die Bedienhilfen von Windows die Startseite nicht sehen.
# Die Liste ist leer, solange die Startseite nicht zu sehen ist.
function Home-Positions {
    $map = @{}
    $file = Join-Path $script:DataDir "home-positions.txt"
    try {
        if (Test-Path $file) {
            foreach ($line in @(Get-Content $file -ErrorAction Stop)) {
                $p = $line.Split(";")
                if ($p.Count -eq 5) { $map[$p[0]] = @([int]$p[1], [int]$p[2], [int]$p[3], [int]$p[4]) }
            }
        }
    } catch { }
    return $map
}

function Home-Shown {
    return (Home-Positions).ContainsKey("page")
}

# Schlüssel der Kacheln, die sich anklicken lassen; der Posteingang zuerst.
function Home-Tiles {
    $names = @((Home-Positions).Keys | Where-Object { $_ -like "tile:?*" } | Where-Object { $_ -ne "tile:calendar" } | Sort-Object { if ($_ -eq "tile:all-inboxes") { 0 } else { 1 } }, { $_ })
    return , $names
}

# Mit der echten Maus mitten auf einen Knopf oder eine Kachel der Startseite klicken.
function Click-Home([string]$name) {
    $map = Home-Positions
    if (-not $map.ContainsKey($name)) { throw "Auf der Startseite fehlt '$name'" }
    $r = $map[$name]
    Click-Screen ([int](($r[0] + $r[2]) / 2)) ([int](($r[1] + $r[3]) / 2))
}

function Show-Home {
    Open-Nav "home"
    Need (Wait-For { if (Home-Shown) { $true } } 10) "Die Startseite erscheint nicht" | Out-Null
    Start-Sleep -Milliseconds 1500   # Kacheln blenden nacheinander ein
}

function Click-Screen([int]$x, [int]$y) {
    [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 200
    [M42Input]::Click($x, $y)
}

function Close-Window($window) {
    try { $window.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close() } catch { }
}

function Name-Of($element) {
    try { return $element.Current.Name } catch { return "" }
}

function Get-Rows {
    $list = Find-One (ById "List") $script:Main
    if (-not $list) { return , @() }
    return (Find-All (ByType $Type::ListItem) $list)
}

function Find-Row([string]$name) {
    foreach ($row in (Get-Rows)) { if ((Name-Of $row) -eq $name) { return $row } }
    return $null
}

# Zeilen heißen 'Absender: Betreff'.
function Subject-Of([string]$rowName) {
    $at = $rowName.IndexOf(": ")
    if ($at -lt 0) { return $rowName }
    return $rowName.Substring($at + 2)
}

# Mail in der Liste auswählen und warten, bis sie rechts zu lesen ist.
function Open-Row($row) {
    $name = Name-Of $row
    $row.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $subject = Subject-Of $name
    $shown = Wait-For { $s = Find-One (ById "Subject") $script:Main; if ($s -and (Name-Of $s) -eq $subject) { $s } }
    Need $shown "Die Mail '$subject' wird rechts nicht angezeigt" | Out-Null
    Need (Wait-For { Find-One (ById "ActionReply") $script:Main }) "Die Knöpfe über der Mail fehlen" | Out-Null
    return $subject
}

# Der Knopf 'Rückgängig' in der Meldung unten rechts, sobald er benutzbar ist.
# Der Knopf 'Rückgängig' in der Meldung unten rechts. Die App schreibt mit --test-hooks auf, wo er auf dem
# Bildschirm liegt; geklickt wird mit der echten Maus. Gibt die Mitte des Knopfes zurück, solange er zu sehen ist.
function Toast-Undo {
    $file = Join-Path $script:DataDir "toast-state.txt"
    try {
        if (Test-Path $file) {
            $p = (Get-Content $file -Raw -ErrorAction Stop).Trim().Split(";")
            if ($p.Count -ge 5 -and $p[0] -eq "undo") {
                return , @([int](([int]$p[1] + [int]$p[3]) / 2), [int](([int]$p[2] + [int]$p[4]) / 2))
            }
        }
    } catch { }
    return $null
}

function Click-Undo($point) {
    Start-Sleep -Milliseconds 300
    Click-Screen $point[0] $point[1]
}

# Text im Schreibfeld (ein RichEditBox: Wert oder Textmuster, je nachdem, was die Automatisierung anbietet).
function Body-Value($field) {
    $value = $null
    try { $value = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch { }
    if (-not $value) { try { $value = $field.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern).DocumentRange.GetText(20000) } catch { } }
    return "$value"
}

function Compose-Windows {
    $found = @()
    foreach ($window in (Get-AppWindows)) {
        if (Find-One (ById "SendButton") $window) { $found += $window }
    }
    return , $found
}

function Compose-Gone {
    # Solange die Frage 'Mail schließen?' offen ist, sieht die Bedienhilfe den Senden-Knopf nicht: beides prüfen.
    if ((Compose-Windows).Count -gt 0) { return $false }
    if (Find-One (Both (ByType $Type::Button) (ByName "Verwerfen"))) { return $false }
    foreach ($window in (Get-AppWindows)) { if ((Name-Of $window) -like "AW: * · Mail42" -or (Name-Of $window) -like "WG: * · Mail42" -or (Name-Of $window) -like "Neue Mail*· Mail42") { return $false } }
    return $true
}

function Close-Compose {
    # Bis zu dreimal: schließen, die Frage 'Mail schließen?' mit 'Verwerfen' beantworten (sie kann etwas später kommen).
    for ($try = 0; $try -lt 3 -and -not (Compose-Gone); $try++) {
        $discard = Find-One (Both (ByType $Type::Button) (ByName "Verwerfen"))
        if (-not $discard) {
            foreach ($window in (Compose-Windows)) { Close-Window $window }
            if (Wait-For { if (Compose-Gone) { $true } } 3) { return }
            $discard = Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Verwerfen")) } 3
        }
        if ($discard) { Click $discard }
        Wait-For { if (Compose-Gone) { $true } } 4 | Out-Null
    }
}

function Save-Shot([string]$file) {
    try {
        New-Item -ItemType Directory -Force $ShotDir | Out-Null
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $bitmap.Save((Join-Path (Resolve-Path $ShotDir) $file))
        $graphics.Dispose(); $bitmap.Dispose()
    } catch { Write-Host "Bildschirmfoto: $_" }
}

$script:Failed = @()
$script:Number = 0
function Test([string]$name, [scriptblock]$body) {
    $script:Number++
    try {
        & $body
        Write-Host "OK      $name"
    } catch {
        Write-Host "FEHLER  ${name}: $_"
        Write-Host "::warning::Klicktest fehlgeschlagen: ${name}. $_"
        Write-Host ("        Offene Fenster: " + ((Get-AppWindows | ForEach-Object { "[" + (Name-Of $_) + "]" }) -join " "))
        # Was die Bedienhilfen von Windows gerade sehen, hilft beim Finden der Ursache.
        try {
            $buttons = @($script:Main.FindAll($Scope::Descendants, (ByType ([System.Windows.Automation.ControlType]::Button))))
            Write-Host ("        Knöpfe im Fenster ({0}): {1}" -f $buttons.Count, (($buttons | Select-Object -First 60 | ForEach-Object { "[" + $_.Current.AutomationId + "|" + $_.Current.Name + "]" }) -join " "))
        } catch { Write-Host "        Knöpfe lassen sich nicht auflisten: $_" }
        try {
            $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
            $lines = @()
            $one = $walker.GetFirstChild($script:Main)
            while ($one) {
                $inner = @()
                $two = $walker.GetFirstChild($one)
                while ($two -and $inner.Count -lt 25) { $inner += ($two.Current.ClassName + "#" + $two.Current.AutomationId + "'" + $two.Current.Name + "'"); $two = $walker.GetNextSibling($two) }
                $lines += ($one.Current.ClassName + "#" + $one.Current.AutomationId + "'" + $one.Current.Name + "' { " + ($inner -join ", ") + " }")
                $one = $walker.GetNextSibling($one)
            }
            Write-Host ("        Aufbau: " + ($lines -join " | "))
        } catch { Write-Host "        Aufbau lässt sich nicht lesen: $_" }
        $script:Failed += $name
        Save-Shot "klicktest-fehler-$($script:Number).png"
        # Aufräumen, damit der nächste Test sauber anfängt.
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        try { Close-Compose } catch { }
    }
}

# ---------------------------------------------------------------- Start

$data = Join-Path $env:TEMP ("m42-klicktest-" + [Guid]::NewGuid().ToString("N"))
$script:DataDir = $data
$app = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--no-intro", "--maximized", "--view=inbox", "--theme=light", "--test-hooks" -PassThru
$script:AppPid = $app.Id

try {
    $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
    if (-not $script:Main) { throw "Das Hauptfenster von Mail42 ist nicht erschienen" }
    $ready = Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 30
    if (-not $ready) { throw "Die Liste mit den Beispiel-Mails ist nicht erschienen" }
    Write-Host "Mails in der Liste:"
    foreach ($row in (Get-Rows)) { Write-Host ("  " + (Name-Of $row)) }

    Test "Ansicht ohne Ordnerleiste: Orte-Menü im Kopf mit Favoriten, dann die Ordnerleiste einschalten" {
        function Open-Places {
            Click (Need (Wait-For { Find-One (ById "PlaceButton") $script:Main } 10) "Im Kopf fehlt der Knopf mit dem Ort")
        }
        # Standard ist die Ansicht ohne Leiste: Die Mailliste beginnt am linken Fensterrand.
        $place = Need (Wait-For { Find-One (ById "PlaceButton") $script:Main } 10) "Im Kopf fehlt der Knopf mit dem Ort"
        if ((Name-Of $place) -notlike "Ort: Alle Eing*nge") { throw "Der Knopf im Kopf nennt '$(Name-Of $place)' statt 'Alle Eingänge'" }
        $left = $script:Main.Current.BoundingRectangle.X
        $x = (Need (Find-One (ById "List") $script:Main) "Die Mailliste fehlt").Current.BoundingRectangle.X
        if ($x - $left -gt 40) { throw "Ohne Ordnerleiste beginnt die Mailliste nicht am linken Rand ($([int]($x - $left)) Pixel)" }
        Need (Find-One (ById "NewMailTop") $script:Main) "Ohne Ordnerleiste fehlt im Kopf der Knopf für eine neue Mail" | Out-Null
        Save-Shot "ansicht-ohne-leiste.png"
        Open-Places
        Need (Menu-Entry "Alle Eing*nge*") "Im Orte-Menü fehlt 'Alle Eingänge'" | Out-Null
        Need (Menu-Entry "Gesendet*") "Im Orte-Menü fehlt der Favorit 'Gesendet'" | Out-Null
        Need (Menu-Entry "Entw*rfe*") "Im Orte-Menü fehlt der Favorit 'Entwürfe'" | Out-Null
        Need (Menu-Entry "Mehr") "Im Orte-Menü fehlt 'Mehr'" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "orte-menue.png"
        Activate (Need (Menu-Entry "Kalender") "Im Orte-Menü fehlt der Kalender")
        Need (Wait-For { Find-One (ById "CalendarModeWeek") $script:Main } 10) "'Kalender' im Orte-Menü öffnet den Kalender nicht" | Out-Null
        Need (Wait-For { if ((Name-Of (Find-One (ById "PlaceButton") $script:Main)) -like "*Kalender") { $true } } 6) "Im Kalender nennt der Knopf im Kopf nicht 'Kalender'" | Out-Null
        Open-Places
        Activate (Need (Menu-Entry "Gesendet*") "Im Orte-Menü fehlt 'Gesendet'")
        Need (Wait-For { if ((Name-Of (Find-One (ById "PlaceButton") $script:Main)) -like "*Gesendet") { $true } } 8) "'Gesendet' im Orte-Menü öffnet die gesendeten Mails nicht" | Out-Null
        Open-Places
        Activate (Need (Menu-Entry "Alle Eing*nge*") "Im Orte-Menü fehlt 'Alle Eingänge'")
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Zurück in 'Alle Eingänge' fehlt die Liste" | Out-Null
        # Wer die Ordnerleiste lieber hat, schaltet sie ein. Oben stehen dort nur Eingang und die Favoriten, der Rest unter "Mehr".
        Open-Places
        Activate (Need (Menu-Entry "Ordnerleiste zeigen") "Im Orte-Menü fehlt 'Ordnerleiste zeigen'")
        Need (Wait-For { $l = Find-One (ById "List") $script:Main; if ($l -and $l.Current.BoundingRectangle.X - $left -gt 150) { $true } } 8) "'Ordnerleiste zeigen' bringt die Leiste nicht" | Out-Null
        Need (Wait-For { Find-One (ById "Nav_all-sent") $script:Main } 8) "In der Ordnerleiste fehlt der Favorit 'Gesendet'" | Out-Null
        Need (Find-One (ById "Nav_all-drafts") $script:Main) "In der Ordnerleiste fehlt der Favorit 'Entwürfe'" | Out-Null
        if (Find-One (ById "Nav_flagged") $script:Main) { throw "'Markiert' steht offen in der Leiste statt unter 'Mehr'" }
        $more = Need (Find-One (ById "Group_more:mehr") $script:Main) "In der Ordnerleiste fehlt 'Mehr'"
        $more.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        Need (Wait-For { Find-One (ById "Nav_flagged") $script:Main } 8) "'Mehr' lässt sich nicht aufklappen" | Out-Null
        Start-Sleep -Milliseconds 500
        Save-Shot "ordnerleiste-favoriten.png"
    }

    Test "Mail öffnen" {
        $rows = Get-Rows
        Open-Row $rows[1] | Out-Null
        Open-Row $rows[0] | Out-Null
    }

    # Kai 15.12.2026: keine aufpoppende Meldung, wenn ein Server nicht antwortet, nur nach 15 Minuten eine leise Zeile pro Konto.
    Test "Server länger nicht erreichbar: leise Zeile über der Liste" {
        Set-Content -Path (Join-Path $script:DataDir "test-command.txt") -Value "offline:Klug" -Encoding UTF8
        $line = Need (Wait-For { Find-One (ById "OfflineLine") $script:Main } 6) "Die leise Zeile 'Server nicht erreichbar' erscheint nicht"
        if ((Name-Of $line) -notlike "Klug: Server nicht erreichbar seit *") { throw "Die Zeile lautet '$(Name-Of $line)'" }
        Start-Sleep -Milliseconds 400
        Save-Shot "server-nicht-erreichbar.png"
        Set-Content -Path (Join-Path $script:DataDir "test-command.txt") -Value "offline:" -Encoding UTF8
        Need (Wait-For { if (-not (Find-One (ById "OfflineLine") $script:Main)) { $true } } 6) "Die Zeile verschwindet nicht, wenn das Konto wieder antwortet" | Out-Null
    }

    # Kai 19.12.2026: Pfeiltaste schnell nach unten: die Liste läuft ruhig, am Ende steht die richtige Mail rechts.
    Test "Pfeiltasten: schnell durch die Liste, die letzte Mail wird angezeigt" {
        $rows = Get-Rows
        Open-Row $rows[0] | Out-Null
        $rows[0].SetFocus()
        Start-Sleep -Milliseconds 300
        for ($i = 0; $i -lt 4; $i++) { [System.Windows.Forms.SendKeys]::SendWait("{DOWN}"); Start-Sleep -Milliseconds 60 }
        Start-Sleep -Milliseconds 300
        # Rechts muss genau die Mail stehen, auf der die Auswahl stehen geblieben ist (nicht eine von unterwegs).
        $picked = @(Get-Rows) | Where-Object { $_.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected } | Select-Object -First 1
        Need $picked "Nach den Pfeiltasten ist keine Mail ausgewählt" | Out-Null
        $target = Subject-Of (Name-Of $picked)
        if ($target -eq (Subject-Of (Name-Of (Get-Rows)[0]))) { throw "Die Pfeiltasten bewegen die Auswahl nicht" }
        Need (Wait-For { $s = Find-One (ById "Subject") $script:Main; if ($s -and (Name-Of $s) -eq $target) { $s } } 6) "Nach den Pfeiltasten steht nicht die ausgewählte Mail '$target' rechts" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
    }

    # Kai 14.12.2026: Lesebereich wahlweise unten wie in Outlook: Liste oben, Mail darunter, Griff dazwischen.
    Test "Lesebereich unten und wieder rechts" {
        # Wie dunkel der dunkelste Punkt im Bereich unter dem Mailkopf ist: Text ist dunkel, eine leere Ansicht weiß.
        function Mail-Text-Darkness {
            $bar = (Find-One (ById "ActionReply") $script:Main).Current.BoundingRectangle
            $area = New-Object System.Drawing.Bitmap 700, 120
            $g = [System.Drawing.Graphics]::FromImage($area)
            $g.CopyFromScreen([int]$bar.X, [int]($bar.Y + 200), 0, 0, $area.Size)
            $darkest = 765
            for ($x = 0; $x -lt 700; $x += 2) { for ($y = 0; $y -lt 120; $y += 2) { $p = $area.GetPixel($x, $y); $v = [int]$p.R + [int]$p.G + [int]$p.B; if ($v -lt $darkest) { $darkest = $v } } }
            $g.Dispose(); $area.Dispose()
            return $darkest
        }
        $rows = Get-Rows
        Open-Row $rows[1] | Out-Null
        $reply = Need (Wait-For { Find-One (ById "ActionReply") $script:Main } 8) "Knopf 'Antworten' fehlt"
        $before = Wait-For { $d = Mail-Text-Darkness; if ($d -le 450) { $d } } 8
        Save-Shot "lesebereich-rechts-vorher.png"
        if (-not $before) { Write-Host "        Hinweis: Schon rechts ist der Mailtext nicht zu sehen (dunkelster Punkt $(Mail-Text-Darkness))" }
        $rightX = $reply.Current.BoundingRectangle.X
        Click (Need (Find-One (ById "PaneToggle") $script:Main) "Über der Liste fehlt der Knopf 'Lesebereich unten'")
        try {
            Need (Wait-For {
                $r = Find-One (ById "ActionReply") $script:Main
                $first = (Get-Rows)[0]
                if ($r -and $first -and $r.Current.BoundingRectangle.Y -gt $first.Current.BoundingRectangle.Bottom) { $true }
            } 6) "Nach 'Lesebereich unten' steht die Mail nicht unter der Liste" | Out-Null
            if ((Find-One (ById "ActionReply") $script:Main).Current.BoundingRectangle.X -ge $rightX) { throw "Unten beginnt die Mail nicht weiter links als rechts daneben" }
            # Kai 14.12.2026: unten wie Outlook in Spalten, jede Mail in einer Zeile.
            $rowHeight = (Get-Rows)[0].Current.BoundingRectangle.Height
            if ($rowHeight -gt 56) { throw "Mit Lesebereich unten ist eine Zeile $rowHeight hoch, die Spaltenansicht fehlt" }
            # Kai 15.12.2026: Spaltenköpfe wie Outlook. Klick auf 'Von' sortiert nach Absender, 'Empfangsdatum' wieder nach Datum.
            $von = Need (Wait-For { Find-One (ById "ColumnHead_von") $script:Main } 6) "Über den Spalten fehlt der Kopf 'Von'"
            Need (Find-One (ById "ColumnHead_datum") $script:Main) "Über den Spalten fehlt 'Empfangsdatum'" | Out-Null
            Need (Find-One (ById "ColumnHead_betreff") $script:Main) "Über den Spalten fehlt 'Betreff'" | Out-Null
            # Die Köpfe sind Texte ohne Knopf-Muster: echt mit der Maus klicken.
            function Click-Head($e) { $b = $e.Current.BoundingRectangle; Click-Screen ([int]($b.X + $b.Width / 2)) ([int]($b.Y + $b.Height / 2)) }
            Click-Head $von
            Need (Wait-For { $r = @(Get-Rows); if ($r.Count -ge 3 -and [string]::Compare((Name-Of $r[0]), (Name-Of $r[1]), $true) -le 0 -and [string]::Compare((Name-Of $r[1]), (Name-Of $r[2]), $true) -le 0) { $true } } 8) "Klick auf 'Von' sortiert nicht nach Absender" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "spalten-nach-absender.png"
            Click-Head (Need (Find-One (ById "ColumnHead_datum") $script:Main) "'Empfangsdatum' fehlt nach dem Sortieren")
            Start-Sleep -Milliseconds 500
            # Kai 15.12.2026: Teilerstrich zwischen den Köpfen; Ziehen am Strich vor „Betreff“ macht „Von“ breiter.
            function Drag-Divider([double]$dx) {
                $b = (Find-One (ById "ColumnHead_betreff") $script:Main).Current.BoundingRectangle
                $x = [int]($b.X - 8); $y = [int]($b.Y + $b.Height / 2)
                [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
                Start-Sleep -Milliseconds 200
                [M42Input]::Drag($x, $y, [int]$dx, 0)
                Start-Sleep -Milliseconds 400
            }
            $before = (Find-One (ById "ColumnHead_betreff") $script:Main).Current.BoundingRectangle.X
            Drag-Divider 80
            $after = (Find-One (ById "ColumnHead_betreff") $script:Main).Current.BoundingRectangle.X
            if ($after - $before -lt 40) { throw "Ziehen am Teilerstrich ändert die Spaltenbreite nicht ($before -> $after)" }
            Save-Shot "spalten-breiter.png"
            Drag-Divider -80
            # Rechtsklick auf die Köpfe: Spalten wählen.
            $head = (Find-One (ById "ColumnHead_betreff") $script:Main).Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($head.X + 20), [int]($head.Y + $head.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 200
            [M42Input]::mouse_event(0x8, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [M42Input]::mouse_event(0x10, 0, 0, 0, [UIntPtr]::Zero)
            Need (Wait-For { Menu-Entry "Spalten zurücksetzen" } 5) "Rechtsklick auf die Spaltenköpfe bietet keine Spaltenwahl an" | Out-Null
            Need (Menu-Entry "Kategorien") "In der Spaltenwahl fehlt 'Kategorien'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "spalten-wahl.png"
            [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
            Start-Sleep -Milliseconds 300
            # Kai 15.12.2026: Knopf ganz links in der grauen Kopfleiste öffnet dieselbe Spaltenwahl.
            Click (Need (Find-One (ById "ColumnsButton") $script:Main) "Links in der Kopfleiste fehlt der Knopf 'Spalten wählen'")
            Need (Wait-For { Menu-Entry "Spalten zurücksetzen" } 5) "Der Knopf 'Spalten wählen' öffnet keine Spaltenwahl" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "spalten-knopf.png"
            [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
            Start-Sleep -Milliseconds 300
            # Der Griff ist ein Grid und für die Bedienhilfe unsichtbar; er ist auf dem Bild zu prüfen.
            Start-Sleep -Milliseconds 1500
            Save-Shot "lesebereich-unten.png"
            # Der Text der Mail muss unten auch zu sehen sein (die Webansicht zeichnet sonst manchmal nichts).
            $darkest = Need (Wait-For { $d = Mail-Text-Darkness; if ($d -le 450) { $d } } 6) "Unten ist der Text der Mail nicht zu sehen (dunkelster Punkt $(Mail-Text-Darkness))"
            # Kai 20.12.2026: Mausrad über dem Mailkopf scrollt die Mail darunter (der Kopf selbst steht fest).
            $sender = Need (Find-One (ById "ReaderSender") $script:Main) "Im Lesebereich fehlt der Absender"
            $sb = $sender.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($sb.X + 10), [int]($sb.Y + $sb.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 250
            for ($i = 0; $i -lt 3; $i++) { [M42Input]::mouse_event(0x0800, 0, 0, [uint32]([uint32]::MaxValue - 119), [UIntPtr]::Zero); Start-Sleep -Milliseconds 120 }
            $note = Need (Wait-For { $h = (Find-One (ById "ReaderSender") $script:Main).Current.HelpText; if ($h -like "gescrollt*") { $h } } 5) "Das Mausrad über dem Mailkopf kommt nicht bei der Mail an"
            if ($note -match "gescrollt (\d+) von (\d+)") {
                if ([int]$Matches[2] -gt 0 -and [int]$Matches[1] -eq 0) { throw "Mausrad über dem Mailkopf: die Mail bewegt sich nicht ($note)" }
                if ([int]$Matches[2] -eq 0) { Write-Host "        Hinweis: Die Mail passt ganz in den Lesebereich, nichts zu scrollen ($note)" }
            }
            Save-Shot "mausrad-ueber-kopf.png"
        }
        finally {
            $toggle = Find-One (ById "PaneToggle") $script:Main
            if ((Name-Of $toggle) -eq "Lesebereich rechts") { Click $toggle }
        }
        Need (Wait-For { $r = Find-One (ById "ActionReply") $script:Main; if ($r -and [Math]::Abs($r.Current.BoundingRectangle.X - $rightX) -lt 4) { $true } } 6) "Der Lesebereich kommt nicht wieder nach rechts" | Out-Null
        Need (Wait-For { if ((Get-Rows)[0].Current.BoundingRectangle.Height -gt 56) { $true } } 6) "Rechts stehen die Mails noch in Spalten statt gestapelt" | Out-Null
    }

    Test "Einstellungen: Bereiche klappen einzeln auf, 'Alle aufklappen' zeigt alles" {
        Open-Nav "settings"
        Need (Wait-For { Find-One (ById "DensityChoice") $script:Main } 10) "Der Bereich 'Darstellung' ist beim Öffnen nicht aufgeklappt" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "einstellungen-bereiche.png"
        Click (Need (Find-One (ById "Section_Konten") $script:Main) "In den Einstellungen fehlt der Bereich 'Konten'")
        Need (Wait-For { if (-not (Find-One (ById "DensityChoice") $script:Main)) { $true } } 6) "Beim Aufklappen von 'Konten' bleibt 'Darstellung' offen" | Out-Null
        # Für die übrigen Tests (und wer es so mag): alles auf einmal zeigen.
        $all = Need (Find-One (ById "SettingsExpandAll") $script:Main) "In den Einstellungen fehlt 'Alle Bereiche aufklappen'"
        Click $all
        Need (Wait-For { Find-One (ById "DensityChoice") $script:Main } 6) "'Alle Bereiche aufklappen' zeigt 'Darstellung' nicht wieder" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Zurück im Eingang fehlt die Liste" | Out-Null
    }

    foreach ($action in @(@("ActionReply", "Antworten"), @("ActionReplyAll", "Allen antworten"), @("ActionForward", "Weiterleiten"))) {
        Test $action[1] {
            $subject = Open-Row (Get-Rows)[0]
            Click (Need (Find-One (ById $action[0]) $script:Main) "Knopf '$($action[1])' fehlt")
            $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 }) "Das Schreibfenster ist nicht aufgegangen"
            $field = Need (Find-One (Both (ById "Subject") (ByType $Type::Edit)) $window) "Im Schreibfenster fehlt der Betreff"
            $value = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
            # 'AW: AW:' soll nicht entstehen, deshalb nur den Kern des Betreffs vergleichen.
            $core = $subject -replace "^(?i)((re|aw|wg|fwd?):\s*)+", ""
            if ($value -notlike "*$core*") { throw "Betreff im Schreibfenster ist '$value', erwartet war etwas mit '$core'" }
            if ($value -eq $subject -and $subject -notmatch "^(?i)(re|aw|wg|fwd?):") { throw "Der Betreff hat keinen Vorsatz wie AW: oder WG: bekommen" }
            Close-Compose
            if (-not (Wait-For { if (Compose-Gone) { $true } } 5)) { throw "Das Schreibfenster lässt sich nicht schließen" }
        }
    }

    Test "Schreiben mit Formatierung: Leiste und Link einfügen" {
        Open-Row (Get-Rows)[0] | Out-Null
        Click (Need (Find-One (ById "ActionReply") $script:Main) "Knopf 'Antworten' fehlt")
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 }) "Das Schreibfenster ist nicht aufgegangen"
        try {
            # Kai 27.12.2026: Schrift und Größe stehen fest in der Leiste, kein 'Aa' zum Aufklappen.
            foreach ($id in @("FormatBold", "FormatItalic", "FormatUnderline", "FormatColor", "FormatLink", "FormatFont", "FormatSize", "FormatList", "FormatClear")) {
                Need (Find-One (ById $id) $window) "In der Formatierungsleiste fehlt '$id'" | Out-Null
            }
            if (Find-One (ById "FormatMore") $window) { throw "Das 'Aa' zum Aufklappen steht noch in der Leiste" }
            function Size-Shown { try { return Name-Of ((Find-One (ById "FormatSize") $window).GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()[0]) } catch { return "" } }
            if ((Size-Shown) -ne "11") { throw "Die Größe zeigt '$(Size-Shown)' statt '11'" }
            # Eingefügter Text mit fremder großer Schrift und Farbe wird zur Schrift der Mail; Fett bleibt.
            $rtf = '{\rtf1\ansi{\fonttbl{\f0 Times New Roman;}}{\colortbl;\red200\green0\blue0;}\f0\fs56\cf1\li1440\ri2880 Eingef\''fcgt \b fett\b0  und gro\''df\par}'
            [System.Windows.Forms.Clipboard]::SetData([System.Windows.Forms.DataFormats]::Rtf, $rtf)
            $body = Need (Find-One (ById "Body") $window) "Das Textfeld fehlt"
            $body.SetFocus()
            Start-Sleep -Milliseconds 300
            [System.Windows.Forms.SendKeys]::SendWait("^{HOME}^v")
            Need (Wait-For { if ((Body-Value (Find-One (ById "Body") $window)) -like "*Eingefügt fett und groß*") { $true } } 6) "Der eingefügte Text kam nicht an" | Out-Null
            Need (Wait-For { if ((Size-Shown) -eq "11") { $true } } 4) "Nach dem Einfügen zeigt die Größe '$(Size-Shown)' statt '11': fremde Schriftgröße blieb stehen" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "schreiben-eingefuegt.png"
            Click (Find-One (ById "FormatBold") $window)
            Click (Find-One (ById "FormatLink") $window)
            $text = Need (Wait-For { Find-One (ById "LinkText") } 8) "'Link einfügen' fragt nicht nach Text und Adresse"
            $text.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("Unsere Preisliste")
            (Need (Find-One (ById "LinkUrl")) "Im Dialog fehlt die Adresse").GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("example.com/preise")
            Start-Sleep -Milliseconds 300
            Save-Shot "schreiben-link.png"
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Einfügen"))) "Im Dialog fehlt 'Einfügen'")
            Need (Wait-For { $f = Find-One (ById "Body") $window; if ($f -and (Body-Value $f) -like "*Unsere Preisliste*") { $true } } 8) "Der Link steht nicht im Text" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "schreiben-formatierung.png"
            # Kai 13.12.2026: Schließen einer angefangenen Mail fragt 'Mail schließen?'; 'Weiter schreiben' lässt sie offen.
            # Nach dem Link-Dialog ist der alte Verweis auf das Fenster veraltet: frisch suchen.
            foreach ($w in (Compose-Windows)) { Close-Window $w }
            $goOn = Need (Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Weiter schreiben")) } 6) "Beim Schließen einer angefangenen Mail kommt keine Frage"
            Need (Find-One (ByName "Mail schließen?")) "Die Frage heißt nicht 'Mail schließen?'" | Out-Null
            Need (Find-One (Both (ByType $Type::Button) (ByName "Verwerfen"))) "In der Frage fehlt 'Verwerfen'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "schreiben-schliessen-frage.png"
            Click $goOn
            Start-Sleep -Milliseconds 600
            if ((Compose-Windows).Count -eq 0) { throw "'Weiter schreiben' hat das Schreibfenster trotzdem geschlossen" }
        }
        finally {
            $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen"))
            if ($cancel -and (Find-One (ById "LinkUrl"))) { Click $cancel }
            Close-Compose
        }
    }

    Test "Rechtschreibung prüfen beim Schreiben" {
        Open-Row (Get-Rows)[0] | Out-Null
        Click (Need (Find-One (ById "ActionReply") $script:Main) "Knopf 'Antworten' fehlt")
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 }) "Das Schreibfenster ist nicht aufgegangen"
        try {
            $button = Need (Find-One (ById "CheckButton") $window) "In der Formatleiste fehlt 'Rechtschreibung prüfen'"
            $body = Need (Find-One (ById "Body") $window) "Das Textfeld fehlt"
            $body.SetFocus()
            Start-Sleep -Milliseconds 300
            [System.Windows.Forms.SendKeys]::SendWait("^{HOME}das ist garnicht schlimm.{ENTER}")
            Need (Wait-For { if ((Body-Value (Find-One (ById "Body") $window)) -like "*garnicht*") { $true } } 6) "Der Text kam nicht im Textfeld an" | Out-Null
            Click $button
            Need (Wait-For { Find-One (ById "CheckTake0") } 15) "Die Prüfung findet 'garnicht' nicht" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "rechtschreibung.png"
            $all = Find-One (Both (ByType $Type::Button) (ByName "Alle übernehmen"))
            if ($all) { Click $all } else { Click (Find-One (ById "CheckTake0")); Start-Sleep -Milliseconds 300; Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig"))) "Im Dialog fehlt 'Fertig'") }
            Need (Wait-For { $f = Find-One (ById "Body"); if ($f -and (Body-Value $f) -like "*gar nicht*") { $true } } 8) "Die Korrektur 'gar nicht' steht nicht im Text" | Out-Null
        }
        finally {
            $done = Find-One (Both (ByType $Type::Button) (ByName "Fertig"))
            if ($done -and (Find-One (ById "CheckNote"))) { Click $done }
            Close-Compose
        }
    }

    Test "Textbaustein einfügen" {
        Open-Row (Get-Rows)[0] | Out-Null
        Click (Need (Find-One (ById "ActionReply") $script:Main) "Knopf 'Antworten' fehlt")
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 }) "Das Schreibfenster ist nicht aufgegangen"
        Need (Find-One (ById "DictateButton") $window) "Im Schreibfenster fehlt der Knopf 'Diktieren'" | Out-Null
        # Kai 13.12.2026: ruhiger Kopf, Textbaustein und Später senden liegen unter '···'.
        Need (Find-One (ById "AttachButton") $window) "Im Kopf fehlt die Büroklammer" | Out-Null
        Click (Need (Find-One (ById "ComposeMore") $window) "Im Kopf fehlt '···'")
        Need (Wait-For { Find-One (ById "SaveDraftItem") } 6) "Unter '···' fehlt 'Entwurf speichern'" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "schreiben-mehr-menue.png"
        Click (Need (Find-One (ById "SnippetButton")) "Unter '···' fehlt 'Textbaustein'")
        $entry = Need (Menu-Entry "Danke*") "Das Menü mit den Textbausteinen ist nicht aufgegangen"
        Need (Menu-Entry "Textbausteine bearbeiten*") "Im Menü fehlt 'Textbausteine bearbeiten'" | Out-Null
        Save-Shot "textbaustein-menue.png"
        Click $entry
        # Nach dem Menü kann der alte Verweis auf das Fenster veraltet sein: Fenster und Textfeld jedes Mal neu suchen.
        $text = Wait-For {
            $value = $null
            foreach ($one in (Compose-Windows)) {
                $field = Find-One (ById "Body") $one
                if (-not $field) { continue }
                try { $value = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch { }
                if (-not $value) { try { $value = $field.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern).DocumentRange.GetText(4000) } catch { } }
            }
            if ($value -like "*vielen Dank für Ihre Nachricht*") { $value }
        } 20
        Need $text "Der Textbaustein steht nicht im Text" | Out-Null
        if ($text -like "*{vorname}*") { throw "Der Platzhalter {vorname} wurde nicht ersetzt" }
        if ($text -notlike "Hallo*") { throw "Der Textbaustein steht nicht am Anfang: '$($text.Substring(0, [Math]::Min(40, $text.Length)))'" }
        Start-Sleep -Milliseconds 700
        Save-Shot "textbaustein.png"
        Close-Compose
        if (-not (Wait-For { if (Compose-Gone) { $true } } 5)) { throw "Das Schreibfenster lässt sich nicht schließen" }
    }

    Test "Senden rückgängig und später senden" {
        function Reply-Window {
            Open-Row (Get-Rows)[0] | Out-Null
            Click (Need (Find-One (ById "ActionReply") $script:Main) "Knopf 'Antworten' fehlt")
            return (Need (Wait-For { (Compose-Windows) | Select-Object -First 1 }) "Das Schreibfenster ist nicht aufgegangen")
        }
        # Senden: Das Fenster schließt sich, die Meldung bietet 'Rückgängig' an, und die Mail kommt zurück.
        $window = Reply-Window
        Click (Need (Find-One (ById "SendButton") $window) "Im Schreibfenster fehlt 'Senden'")
        # Erst nach der Meldung sehen: Sie bleibt nur ein paar Sekunden, die Fenster zu zählen dauert auf langsamen Rechnern.
        $undo = Need (Wait-For { Toast-Undo } 10) "Nach 'Senden' fehlt der Knopf 'Rückgängig'"
        Need (Wait-For { if ((Compose-Windows).Count -eq 0) { $true } } 8) "Nach 'Senden' ist das Schreibfenster noch offen" | Out-Null
        Save-Shot "senden-rueckgaengig.png"
        Click-Undo $undo
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 } 20) "'Rückgängig' hat die Mail nicht zurück ins Schreibfenster geholt"
        $field = Need (Find-One (Both (ById "Subject") (ByType $Type::Edit)) $window) "Im Schreibfenster fehlt der Betreff"
        $subject = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($subject.Trim() -eq "") { throw "Die zurückgeholte Mail hat keinen Betreff mehr" }

        # Später senden: Die Mail steht links unter 'Geplant' und geht mit 'Jetzt senden' raus.
        Click (Need (Find-One (ById "ComposeMore") $window) "Im Kopf fehlt '···'")
        Click (Need (Wait-For { Find-One (ById "LaterButton") } 6) "Unter '···' fehlt 'Später senden'")
        $option = Need (Menu-Entry "In einer Stunde*") "Das Menü 'Später senden' ist nicht aufgegangen"
        Save-Shot "spaeter-senden-menue.png"
        Click $option
        Need (Wait-For { if ((Compose-Windows).Count -eq 0) { $true } } 8) "Nach 'Später senden' ist das Schreibfenster noch offen" | Out-Null
        Need (Wait-For { Find-One (ById "Nav_planned") $script:Main } 8) "In der Seitenleiste fehlt 'Geplant'" | Out-Null
        Open-Nav "planned"
        $now = Need (Wait-For { Find-One (ById "OutboxNow0") $script:Main } 8) "Auf der Seite 'Geplant' fehlt die Mail"
        Save-Shot "geplant.png"
        Click $now
        Need (Wait-For { if (-not (Find-One (ById "Nav_planned") $script:Main)) { $true } } 12) "Nach 'Jetzt senden' steht die Mail noch unter 'Geplant'" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -gt 0) { $true } } 8) "Nach dem Senden ist die Mailliste leer" | Out-Null
    }

    Test "Löschen und zurückholen" {
        $row = (Get-Rows)[0]
        $name = Name-Of $row
        Open-Row $row | Out-Null
        Click (Need (Find-One (ById "ActionDelete") $script:Main) "Knopf 'Löschen' fehlt")
        Need (Wait-For { if (-not (Find-Row $name)) { $true } }) "Die gelöschte Mail steht noch in der Liste" | Out-Null
        Click-Undo (Need (Wait-For { Toast-Undo } 5) "Knopf 'Rückgängig' fehlt")
        Need (Wait-For { Find-Row $name }) "'Rückgängig' hat die Mail nicht zurückgeholt" | Out-Null
    }

    Test "In einen Ordner verschieben" {
        # Einladung und Newsletter bleiben im Eingang, spätere Tests brauchen sie dort.
        $row = Need ((Get-Rows) | Select-Object -Skip 2 | Where-Object { (Name-Of $_) -notlike "*Einladung*" -and (Name-Of $_) -notlike "*Neue Norm*" -and (Name-Of $_) -notlike "*Wartungstermin*" -and (Name-Of $_) -notlike "*Rechnung 2026*" -and (Name-Of $_) -notlike "Lager*" } | Select-Object -First 1) "Keine Mail zum Verschieben gefunden"
        $name = Name-Of $row
        Open-Row $row | Out-Null
        Click (Need (Find-One (ById "ActionMove") $script:Main) "Knopf 'Verschieben' fehlt")
        $target = Wait-For {
            (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_).Trim() -ne "" -and (Name-Of $_) -notlike "*Posteingang*" } | Select-Object -First 1
        }
        Need $target "Das Menü mit den Ordnern ist nicht aufgegangen" | Out-Null
        Write-Host ("        Ziel: " + (Name-Of $target).Trim())
        Click $target
        Need (Wait-For { if (-not (Find-Row $name)) { $true } }) "Die verschobene Mail steht noch in der Liste" | Out-Null
    }

    Test "Doppelklick öffnet die Mail im eigenen Fenster" {
        $row = (Get-Rows)[1]
        $subject = Subject-Of (Name-Of $row)
        [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 500
        $box = $row.Current.BoundingRectangle
        [M42Input]::DoubleClick([int]($box.X + $box.Width / 2), [int]($box.Y + $box.Height / 2))
        $window = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "$subject · Mail42" } | Select-Object -First 1 }
        Need $window "Das eigene Fenster für '$subject' ist nicht aufgegangen" | Out-Null
        Need (Wait-For { $s = Find-One (ById "Subject") $window; if ($s -and (Name-Of $s) -eq $subject) { $s } }) "Im eigenen Fenster steht die Mail nicht" | Out-Null
        # Das Fenster muss vorne bleiben und darf nicht hinter dem Hauptfenster verschwinden.
        Start-Sleep -Seconds 2
        $front = [M42Input]::GetForegroundWindow()
        $handle = [IntPtr]$window.Current.NativeWindowHandle
        Close-Window $window
        if ($front -ne $handle) { throw "Das Fenster ist aufgegangen, liegt aber nicht im Vordergrund" }
        Need (Wait-For { if (-not (Get-AppWindows | Where-Object { (Name-Of $_) -eq "$subject · Mail42" })) { $true } } 5) "Das eigene Fenster lässt sich nicht schließen" | Out-Null
    }

    Test "Anhang ansehen" {
        $row = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "*Rechnung 2026-11873*" } | Select-Object -First 1) "Die Beispiel-Mail mit der Rechnung steht nicht in der Liste"
        Open-Row $row | Out-Null
        $attachment = Need (Wait-For { Find-One (ById "Attachment0") $script:Main }) "Der Anhang wird unter der Mail nicht angezeigt"
        if ((Name-Of $attachment) -notlike "*.pdf") { throw "Der Anhang heißt '$(Name-Of $attachment)', erwartet war die PDF-Rechnung" }
        # Über der Mail steht die erste Seite des PDFs als kleine Vorschau.
        $preview = Wait-For { Find-One (ById "AttachmentPreview0") $script:Main } 8
        Write-Host ("        PDF-Vorschau: " + $(if ($preview) { "da" } else { "fehlt" }))
        Start-Sleep -Milliseconds 300
        Save-Shot "anhang-vorschau.png"
        Click $attachment
        $viewer = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -like "*.pdf · Mail42" } | Select-Object -First 1 } 20
        Need $viewer "Der PDF-Betrachter ist nicht aufgegangen" | Out-Null
        Close-Window $viewer
    }

    Test "Antwortkette: aufgeräumte Ansicht, 'Original' schaltet um und zurück" {
        $row = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "*Re: Wartungstermin*" } | Select-Object -First 1) "Die Beispiel-Mail mit dem Verlauf steht nicht in der Liste"
        Open-Row $row | Out-Null
        $button = Need (Wait-For { Find-One (ById "OriginalButton") $script:Main } 10) "Bei der Antwortkette fehlt der Knopf 'Original'"
        if ((Name-Of $button) -ne "Original anzeigen") { throw "Der Knopf heißt '$(Name-Of $button)', erwartet war 'Original anzeigen'" }
        Start-Sleep -Milliseconds 1200
        Save-Shot "verlauf-aufgeraeumt.png"
        Click $button
        Need (Wait-For { $b = Find-One (ById "OriginalButton") $script:Main; if ($b -and (Name-Of $b) -eq "Aufgeräumt anzeigen") { $true } } 8) "Nach dem Klick steht der Knopf nicht auf 'Aufgeräumt anzeigen'" | Out-Null
        Start-Sleep -Milliseconds 1200
        Save-Shot "verlauf-original.png"
        Click (Need (Find-One (ById "OriginalButton") $script:Main) "Der Knopf 'Aufgeräumt' fehlt")
        Need (Wait-For { $b = Find-One (ById "OriginalButton") $script:Main; if ($b -and (Name-Of $b) -eq "Original anzeigen") { $true } } 8) "Zurück zur aufgeräumten Ansicht klappt nicht" | Out-Null
        # Eine Mail ohne Verlauf braucht den Knopf nicht.
        $plain = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "*Rechnung 2026-11873*" } | Select-Object -First 1) "Die Beispiel-Mail mit der Rechnung steht nicht in der Liste"
        Open-Row $plain | Out-Null
        Need (Wait-For { if (-not (Find-One (ById "OriginalButton") $script:Main)) { $true } } 8) "Bei einer Mail ohne Verlauf steht der Knopf 'Original' trotzdem da" | Out-Null
    }

    Test "Mails markieren: Kreis an der Mail, schwebende Leiste, Alle, X" {
        $selection = [System.Windows.Automation.SelectionItemPattern]::Pattern
        function Marked { return @((Get-Rows) | Where-Object { $_.GetCurrentPattern($selection).Current.IsSelected }).Count }
        Open-Row (Get-Rows)[0] | Out-Null
        if ((Marked) -ne 1) { throw "Nach dem Öffnen einer Mail sind $(Marked) Mails markiert statt einer" }

        # Der Kreis vorn an einer anderen Mail nimmt sie dazu, ohne die erste zu verlieren (echter Mausklick).
        $circle = Need (Find-One (Both (ByType $Type::Button) (ByName "Mail markieren")) (Get-Rows)[2]) "An der Mail fehlt der Kreis zum Markieren"
        $box = $circle.Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { if ((Marked) -eq 2) { $true } } 6) "Nach dem Klick auf den Kreis sind $(Marked) Mails markiert statt zwei" | Out-Null
        Need (Wait-For { Find-One (ByName "2 Mails ausgewählt") $script:Main } 6) "Rechts steht nicht, dass 2 Mails ausgewählt sind" | Out-Null
        Need (Wait-For { Find-One (ById "ActionDelete") $script:Main } 4) "Für die markierten Mails fehlt der Knopf Löschen" | Out-Null
        # Kai 13.12.2026: oben nur X, 'N markiert', 'Alle'; unten die schwebende Leiste.
        Need (Wait-For { $m = Find-One (ById "MarkCount") $script:Main; if ($m -and (Name-Of $m) -eq "2 markiert") { $m } } 6) "Oben steht nicht '2 markiert'" | Out-Null
        foreach ($id in @("BulkArchive", "BulkMove", "BulkRead", "BulkDelete", "BulkMore", "MarkAll", "ClearSelection")) {
            Need (Find-One (ById $id) $script:Main) "Im Markier-Modus fehlt '$id'" | Out-Null
        }
        Start-Sleep -Milliseconds 400
        Save-Shot "markieren-zwei.png"
        Click (Find-One (ById "BulkMore") $script:Main)
        Need (Wait-For { Find-One (ById "BulkPin") } 6) "Unter 'Mehr' fehlt 'Anheften'" | Out-Null
        Need (Find-One (ById "BulkUnread")) "Unter 'Mehr' fehlt 'Ungelesen'" | Out-Null
        Save-Shot "markieren-mehr.png"
        # Kai 21.12.2026: mehrere markierte Mails auf einmal weiterleiten, jede hängt als .eml an einer neuen Mail.
        Click (Need (Find-One (ById "BulkForward")) "Unter 'Mehr' fehlt 'Weiterleiten'")
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 } 10) "'Weiterleiten' für zwei Mails öffnet kein Schreibfenster"
        $field = Need (Find-One (Both (ById "Subject") (ByType $Type::Edit)) $window) "Im Schreibfenster fehlt der Betreff"
        $value = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($value -notlike "WG: * (+1)") { throw "Betreff beim Weiterleiten von zwei Mails ist '$value', erwartet 'WG: … (+1)'" }
        Start-Sleep -Milliseconds 600
        Save-Shot "markieren-weiterleiten.png"
        function Eml-Names { return @(Find-All (ByType $Type::Text) $window | ForEach-Object { Name-Of $_ } | Where-Object { $_ -like "*.eml*" }) }
        $emls = Wait-For { $n = Eml-Names; if ($n.Count -ge 2) { , $n } } 6
        if (-not $emls) { throw "Beim Weiterleiten von zwei Mails hängen nicht zwei .eml-Dateien an (gefunden: $((Eml-Names) -join ' | '))" }
        Close-Compose
        Need (Wait-For { if (Compose-Gone) { $true } } 6) "Das Schreibfenster mit den weitergeleiteten Mails lässt sich nicht schließen" | Out-Null
        [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 300
        if ((Marked) -ne 2) { throw "Nach dem Weiterleiten sind $(Marked) Mails markiert statt zwei" }
        # Noch ein Klick auf denselben Kreis nimmt die Mail wieder heraus. Oben ist es jetzt ruhiger, die Liste rückt hoch: Kreis neu suchen.
        $circle = Need (Find-One (Both (ByType $Type::Button) (ByName "Mail markieren")) (Get-Rows)[2]) "An der Mail fehlt der Kreis zum Markieren"
        $box = $circle.Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { if ((Marked) -eq 1) { $true } } 6) "Der zweite Klick auf den Kreis hat die Markierung nicht entfernt" | Out-Null

        # 'Alle' markiert die ganze Liste.
        $count = (Get-Rows).Count
        Click (Need (Find-One (ById "MarkAll") $script:Main) "Oben fehlt 'Alle'")
        Need (Wait-For { if ((Marked) -ge $count -and (Marked) -ge 5) { $true } } 6) "Nach 'Alle' sind nur $(Marked) von $count Mails markiert" | Out-Null
        Need (Wait-For { $m = Find-One (ById "MarkCount") $script:Main; if ($m -and (Name-Of $m) -like "* markiert") { $m } } 6) "Oben steht nicht, wie viele Mails markiert sind" | Out-Null
        Save-Shot "markieren-alle.png"
        Click (Need (Wait-For { Find-One (ById "ClearSelection") $script:Main } 4) "Das X zum Aufheben fehlt")
        Need (Wait-For { if ((Marked) -eq 0) { $true } } 6) "Das X hat die Markierung nicht entfernt" | Out-Null
        Need (Wait-For { if (-not (Find-One (ById "BulkBar") $script:Main)) { $true } } 6) "Nach dem Aufheben schwebt die Leiste noch" | Out-Null

        # Ohne Markierung steht 'Alle auswählen' über der Liste.
        $all = Need (Find-One (ById "SelectAll") $script:Main) "Über der Liste fehlt der Knopf zum Auswählen aller Mails"
        if ((Name-Of $all) -ne "Alle auswählen") { throw "Der Knopf über der Liste heißt '$(Name-Of $all)' statt 'Alle auswählen'" }
        Click $all
        Need (Wait-For { Find-One (ById "BulkDelete") $script:Main } 6) "'Alle auswählen' zeigt die Leiste nicht" | Out-Null
        Click (Find-One (ById "ClearSelection") $script:Main)
        Need (Wait-For { if ((Marked) -eq 0) { $true } } 6) "Das X hat die Markierung nicht entfernt" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
    }

    Test "Mails mit der Maus anklicken, auch nach dem Markieren und mit unruhiger Hand" {
        $selection = [System.Windows.Automation.SelectionItemPattern]::Pattern
        function Marked { return @((Get-Rows) | Where-Object { $_.GetCurrentPattern($selection).Current.IsSelected }).Count }
        function Middle($row) { $b = $row.Current.BoundingRectangle; return @([int]($b.X + $b.Width * 0.6), [int]($b.Y + $b.Height / 2)) }
        function Shown([string]$rowName, [string]$what) {
            $subject = Subject-Of $rowName
            Need (Wait-For { $s = Find-One (ById "Subject") $script:Main; if ($s -and (Name-Of $s) -eq $subject) { $s } } 6) "$what`: Die Mail '$subject' wird rechts nicht angezeigt" | Out-Null
            if ((Marked) -ne 1) { throw "$what`: Es sind $(Marked) Mails markiert statt einer" }
        }
        Open-Row (Get-Rows)[0] | Out-Null

        # Ein gewöhnlicher Mausklick auf eine andere Mail.
        $row = (Get-Rows)[3]; $name = Name-Of $row; $at = Middle $row
        Click-Screen $at[0] $at[1]
        Shown $name "Einfacher Klick"

        # Zwei Mails markiert, dann ein Klick auf eine dritte.
        $circle = Need (Find-One (Both (ByType $Type::Button) (ByName "Mail markieren")) (Get-Rows)[1]) "An der Mail fehlt der Kreis zum Markieren"
        $box = $circle.Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { if ((Marked) -eq 2) { $true } } 6) "Nach dem Klick auf den Kreis sind $(Marked) Mails markiert statt zwei" | Out-Null
        $row = (Get-Rows)[4]; $name = Name-Of $row; $at = Middle $row
        Click-Screen $at[0] $at[1]
        Shown $name "Klick auf eine dritte Mail nach dem Markieren"

        # Zwei Mails markiert, dann ein Klick auf eine der beiden.
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { if ((Marked) -eq 2) { $true } } 6) "Nach dem Klick auf den Kreis sind $(Marked) Mails markiert statt zwei" | Out-Null
        $row = (Get-Rows)[1]; $name = Name-Of $row; $at = Middle $row
        Click-Screen $at[0] $at[1]
        Shown $name "Klick auf eine der markierten Mails"

        # Die Maus rutscht beim Klicken ein Stück: Die Mail geht trotzdem auf.
        $row = (Get-Rows)[2]; $name = Name-Of $row; $at = Middle $row
        [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 200
        [M42Input]::SlipClick($at[0], $at[1])
        Shown $name "Klick mit unruhiger Hand"
        Open-Row (Get-Rows)[0] | Out-Null
    }

    Test "Konto in der Seitenleiste: Konto bearbeiten und umbenennen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        $account = Need ((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Account_*" } | Select-Object -First 1) "In der Seitenleiste steht kein Konto"
        $accountId = $account.Current.AutomationId
        $oldName = Name-Of $account
        $box = $account.Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        $entry = Wait-For { (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_) -like "Konto bearbeiten*" } | Select-Object -First 1 } 6
        if (-not $entry) {
            # Der Mausklick kam einmal nicht an (kommt auf dem Testrechner selten vor): wie ein Mensch noch einmal klicken.
            Write-Host "        Hinweis: Das Menü am Konto ging erst beim zweiten Klick auf."
            Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
            $entry = Wait-For { (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_) -like "Konto bearbeiten*" } | Select-Object -First 1 } 6
        }
        Click (Need $entry "Der Klick auf das Konto bietet 'Konto bearbeiten' nicht an")
        $label = Need (Wait-For { Find-One (ById "AccountLabel") } 8) "Im Dialog 'Konto bearbeiten' fehlt das Feld 'Name in Mail42'"
        Need (Find-One (Both (ByType $Type::Button) (ByName "Icon entfernen"))) "Im Dialog fehlt 'Icon entfernen'" | Out-Null
        Save-Shot "konto-bearbeiten.png"
        # Kai 14.12.2026: zwei gleich heißende Konten auseinanderhalten, also umbenennen.
        Set-Value $label "Klug Kai"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern"))) "Im Dialog fehlt 'Speichern'")
        Need (Wait-For { if (-not (Find-One (ById "AccountLabel"))) { $true } } 8) "Nach 'Speichern' bleibt der Dialog offen" | Out-Null
        Need (Wait-For { $a = Find-One (ById $accountId) $script:Main; if ($a -and (Name-Of $a) -eq "Klug Kai") { $a } } 8) "Der neue Name steht nicht in der Seitenleiste" | Out-Null
        Save-Shot "konto-umbenannt.png"
        # Wieder zurück, damit die anderen Tests den alten Namen finden.
        $account = Need (Find-One (ById $accountId) $script:Main) "Das Konto ist aus der Seitenleiste verschwunden"
        $box = $account.Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        $entry = Wait-For { (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_) -like "Konto bearbeiten*" } | Select-Object -First 1 } 6
        if (-not $entry) {
            Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
            $entry = Wait-For { (Find-All (ByType $Type::MenuItem)) | Where-Object { (Name-Of $_) -like "Konto bearbeiten*" } | Select-Object -First 1 } 6
        }
        Click (Need $entry "Beim zweiten Mal bietet das Konto 'Konto bearbeiten' nicht an")
        Set-Value (Need (Wait-For { Find-One (ById "AccountLabel") } 8) "Der Dialog geht beim zweiten Mal nicht auf") $oldName
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern"))) "Im Dialog fehlt 'Speichern'")
        Need (Wait-For { $a = Find-One (ById $accountId) $script:Main; if ($a -and (Name-Of $a) -eq $oldName) { $a } } 8) "Der alte Name kommt nicht zurück" | Out-Null
    }

    Test "Seitenleiste einklappen, Ordner aufklappen" {
        # Auf der Startseite gibt es keine Seitenleiste, also auch keinen Knopf dafür.
        Show-Home
        $hidden = Wait-For { $b = Find-One (ById "SidebarToggle") $script:Main; if (-not $b -or -not $b.Current.IsEnabled) { $true } } 5
        Need $hidden "Auf der Startseite ist der Knopf zum Einklappen der Seitenleiste noch da" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht" | Out-Null
        Need (Wait-For { $b = Find-One (ById "SidebarToggle") $script:Main; if ($b -and $b.Current.IsEnabled) { $b } } 5) "In der Mailansicht fehlt der Knopf zum Einklappen der Seitenleiste" | Out-Null
        $toggle = Need (Find-One (ById "SidebarToggle") $script:Main) "In der Titelleiste fehlt der Knopf zum Einklappen der Seitenleiste"
        $wide = (Need (Find-One (ById "List") $script:Main) "Die Mailliste fehlt").Current.BoundingRectangle.X
        Click $toggle
        Need (Wait-For { $l = Find-One (ById "List") $script:Main; if ($l -and $l.Current.BoundingRectangle.X -lt $wide - 80) { $true } } 8) "Nach dem Einklappen ist die Seitenleiste nicht schmaler geworden" | Out-Null
        if ($app.HasExited) { throw "Mail42 ist beim Einklappen der Seitenleiste abgestürzt (Exitcode $($app.ExitCode))" }
        # Ohne Leiste beginnt die Mailliste am Fensterrand, und im Kopf steht der Knopf mit dem Ort.
        Start-Sleep -Seconds 1
        $l = (Find-One (ById "List") $script:Main).Current.BoundingRectangle
        if ($l.X - $script:Main.Current.BoundingRectangle.X -gt 40) { throw "Ohne Ordnerleiste beginnt die Mailliste nicht am Rand ($([int]$l.X))" }
        Need (Find-One (ById "PlaceButton") $script:Main) "Ohne Ordnerleiste fehlt der Orte-Knopf im Kopf" | Out-Null
        Open-Row (Get-Rows)[1] | Out-Null
        Start-Sleep -Milliseconds 600
        Save-Shot "seitenleiste-eingeklappt.png"
        Click $toggle
        Need (Wait-For { $l = Find-One (ById "List") $script:Main; if ($l -and $l.Current.BoundingRectangle.X -gt $wide - 5) { $true } } 8) "Die Seitenleiste lässt sich nicht wieder ausklappen" | Out-Null
        # Die übrigen Ordner eines Kontos liegen zugeklappt unter einem Eintrag und lassen sich aufklappen.
        $group = Need ((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Group_more:*" } | Select-Object -First 1) "In der Seitenleiste fehlt der Eintrag für die weiteren Ordner"
        $before = @((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Nav_folder:*" }).Count
        $group.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        Need (Wait-For { if (@((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Nav_folder:*" }).Count -gt $before) { $true } } 8) "Die weiteren Ordner lassen sich nicht aufklappen" | Out-Null
        Start-Sleep -Milliseconds 600
        Save-Shot "seitenleiste-ordner.png"
        # Mit aufgeklappten Ordnern einklappen: Die eingerückten Unterordner wären in der schmalen Leiste nur
        # halb zu sehen. Sie müssen verschwinden, und alles, was bleibt, muss ganz in die Leiste passen.
        Click $toggle
        Need (Wait-For { if (@((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Nav_folder:*" }).Count -le $before) { $true } } 8) "Eingeklappt stehen die Unterordner noch in der Seitenleiste (halb abgeschnitten)" | Out-Null
        Start-Sleep -Seconds 1
        Save-Shot "seitenleiste-eingeklappt-ordner.png"
        Click $toggle
        Need (Wait-For { if (@((Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Nav_folder:*" }).Count -gt $before) { $true } } 8) "Nach dem Ausklappen sind die vorher offenen Ordner nicht wieder da" | Out-Null
        $group = Need (Wait-For { (Find-All (ByType $Type::ListItem) $script:Main) | Where-Object { $_.Current.AutomationId -like "Group_more:*" } | Select-Object -First 1 } 8) "Nach dem Ausklappen fehlt der Eintrag für die weiteren Ordner"
        $group.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse()
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Ordnerliste ist immer schwarz und bleibt lesbar" {
        # Farbe eines Punkts der Seitenleiste, unten links, wo kein Eintrag steht.
        function Sidebar-Dark {
            $entry = (Find-One (ById "Nav_all-inboxes") $script:Main).Current.BoundingRectangle
            $bitmap = New-Object System.Drawing.Bitmap 1, 1
            $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
            $graphics.CopyFromScreen([int]($entry.X + $entry.Width / 2), [int]($entry.Y + 600), 0, 0, (New-Object System.Drawing.Size 1, 1))
            $pixel = $bitmap.GetPixel(0, 0)
            $graphics.Dispose(); $bitmap.Dispose()
            return (([int]$pixel.R + [int]$pixel.G + [int]$pixel.B) -lt 60)
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if (Sidebar-Dark) { $true } } 6) "Die Ordnerliste ist nicht schwarz" | Out-Null
        if (Find-One (ById "SidebarBlackToggle") $script:Main) { throw "Der alte Schalter für die schwarze Seitenleiste ist noch da" }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
        Start-Sleep -Milliseconds 600
        Save-Shot "seitenleiste-schwarz.png"
        # Auch der markierte Eintrag muss dunkel hinterlegt sein, sonst ist seine helle Schrift nicht lesbar.
        $entry = (Find-One (ById "Nav_all-inboxes") $script:Main).Current.BoundingRectangle
        $bitmap = New-Object System.Drawing.Bitmap 1, 1
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen([int]($entry.Right - 40), [int]($entry.Y + $entry.Height / 2), 0, 0, (New-Object System.Drawing.Size 1, 1))
        $pixel = $bitmap.GetPixel(0, 0)
        $graphics.Dispose(); $bitmap.Dispose()
        if (([int]$pixel.R + [int]$pixel.G + [int]$pixel.B) -gt 300) { throw "In der schwarzen Seitenleiste ist der markierte Eintrag hell hinterlegt und damit nicht lesbar" }
        # Und seine Schrift muss hell sein: Im Streifen mit dem Wort Eingang steht mindestens ein heller Punkt.
        $strip = New-Object System.Drawing.Bitmap 90, 14
        $graphics = [System.Drawing.Graphics]::FromImage($strip)
        $graphics.CopyFromScreen([int]($entry.X + 40), [int]($entry.Y + $entry.Height / 2 - 7), 0, 0, (New-Object System.Drawing.Size 90, 14))
        $brightest = 0
        for ($x = 0; $x -lt 90; $x++) { for ($y = 0; $y -lt 14; $y++) { $p = $strip.GetPixel($x, $y); $v = [int]$p.R + [int]$p.G + [int]$p.B; if ($v -gt $brightest) { $brightest = $v } } }
        $graphics.Dispose(); $strip.Dispose()
        if ($brightest -lt 520) { throw "In der schwarzen Seitenleiste ist die Schrift des markierten Eintrags zu dunkel (hellster Punkt $brightest von 765)" }
        # Beim Überfahren mit der Maus bleibt die Schrift lesbar (sie verschwand früher schwarz auf schwarz).
        foreach ($id in @("Nav_flagged", "Nav_attachments")) {
            $hover = (Need (Find-One (ById $id) $script:Main) "In der Seitenleiste fehlt $id").Current.BoundingRectangle
            [M42Input]::SetCursorPos([int]($hover.X + $hover.Width - 30), [int]($hover.Y + $hover.Height / 2)) | Out-Null
            [M42Input]::mouse_event(0x0001, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 700
            $strip = New-Object System.Drawing.Bitmap 90, 14
            $graphics = [System.Drawing.Graphics]::FromImage($strip)
            $graphics.CopyFromScreen([int]($hover.X + 40), [int]($hover.Y + $hover.Height / 2 - 7), 0, 0, (New-Object System.Drawing.Size 90, 14))
            $brightest = 0
            for ($x = 0; $x -lt 90; $x++) { for ($y = 0; $y -lt 14; $y++) { $p = $strip.GetPixel($x, $y); $v = [int]$p.R + [int]$p.G + [int]$p.B; if ($v -gt $brightest) { $brightest = $v } } }
            $corner = $strip.GetPixel(89, 0)
            $graphics.Dispose(); $strip.Dispose()
            if ($id -eq "Nav_flagged") { Save-Shot "seitenleiste-schwarz-maus.png" }
            if ($brightest -lt 520) { throw "Schwarze Seitenleiste: Beim Überfahren von $id ist die Schrift nicht mehr lesbar (hellster Punkt $brightest von 765)" }
            if (([int]$corner.R + [int]$corner.G + [int]$corner.B) -gt 300) { throw "Schwarze Seitenleiste: Beim Überfahren wird $id hell hinterlegt" }
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Einstellungen: Normal zeigt wenig, Pro zeigt alles" {
        Open-Nav "settings"
        $pro = Need (Wait-For { Find-One (ById "SettingsProToggle") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Pro-Einstellungen'"
        if (Find-One (ById "UndoSendChoice") $script:Main) { throw "Normal zeigt schon die Bedenkzeit, die nur zu Pro gehört" }
        Need (Find-One (ById "DensityChoice") $script:Main) "Normal zeigt die Auswahl 'Abstand in der Mailliste' nicht" | Out-Null
        Need (Find-One (ById "SnippetsManage") $script:Main) "Normal zeigt die Textbausteine nicht" | Out-Null
        Save-Shot "einstellungen-normal.png"
        $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Need (Wait-For { Find-One (ById "UndoSendChoice") $script:Main } 6) "Pro zeigt die Bedenkzeit nicht" | Out-Null
        # Kai 13.12.2026: klar benannt unter Pro. Zeigt Windows selbst keine Animationen (so auf dem Testrechner), steht er fest auf Ein.
        $anim = Need (Find-One (ById "AnimationsOffToggle") $script:Main) "Pro zeigt den Schalter 'Animationen aus (für ältere Geräte)' nicht"
        $animOn = $anim.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On
        if ($animOn -and $anim.Current.IsEnabled) { throw "'Animationen aus' ist von Anfang an eingeschaltet, obwohl Windows Animationen zeigt" }
        Write-Host ("        Animationen aus: " + $(if ($animOn) { "Ein (Windows zeigt keine Animationen)" } else { "Aus" }))
        # Kai 13.12.2026: keine Kennung von Hand mehr, auch nicht unter Pro.
        if (Find-One (ByName "Anmeldung über Microsoft und Google") $script:Main) { throw "Pro zeigt noch die Anmeldung über Microsoft und Google zum Eintragen" }
        Save-Shot "einstellungen-pro.png"
        $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Need (Wait-For { if (-not (Find-One (ById "UndoSendChoice") $script:Main)) { $true } } 6) "Nach dem Ausschalten von Pro bleibt die Bedenkzeit sichtbar" | Out-Null
    }

    Test "Abwesenheitsnotiz: einschalten, Text bleibt, ausschalten" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Open-Away {
            Click (Need (Wait-For { Find-One (ById "AccountAway") $script:Main } 10) "Am Konto fehlt der Knopf 'Abwesenheit'")
            return (Need (Wait-For { Find-One (ById "OooActive") $script:Main } 10) "Der Dialog für die Abwesenheitsnotiz geht nicht auf")
        }
        Open-Nav "settings"
        $switch = Open-Away
        # Einschalten ohne Text wird abgelehnt.
        $switch.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Dialog fehlt 'Speichern'")
        Need (Wait-For { $s = Find-One (ById "OooStatus") $script:Main; if ($s -and (Name-Of $s) -like "*Text*") { $s } } 6) "Eine Notiz ohne Text wurde nicht abgelehnt" | Out-Null
        Set-Value (Need (Find-One (ById "OooSubject") $script:Main) "Das Feld 'Betreff' fehlt") "Bin im Urlaub"
        Set-Value (Need (Find-One (ById "OooText") $script:Main) "Das Feld 'Text' fehlt") "Ich bin ab 7. Januar wieder da."
        Start-Sleep -Milliseconds 300
        Save-Shot "abwesenheit.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Dialog fehlt 'Speichern'")
        Need (Wait-For { if (-not (Find-One (ById "OooActive") $script:Main)) { $true } } 8) "Der Dialog schließt sich nach dem Speichern nicht" | Out-Null

        # Wieder öffnen: eingeschaltet, Text ist noch da. Dann ausschalten.
        $switch = Open-Away
        if ($switch.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { throw "Die Notiz ist nach dem Speichern nicht eingeschaltet" }
        $text = (Need (Find-One (ById "OooText") $script:Main) "Das Feld 'Text' fehlt").GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($text -notlike "*7. Januar*") { throw "Der Text der Notiz ist weg: '$text'" }
        $switch.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Dialog fehlt 'Speichern'")
        Need (Wait-For { if (-not (Find-One (ById "OooActive") $script:Main)) { $true } } 8) "Der Dialog schließt sich nach dem Ausschalten nicht" | Out-Null
        $switch = Open-Away
        if ($switch.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::Off) { throw "Die Notiz lässt sich nicht ausschalten" }
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Dialog fehlt 'Abbrechen'")
        Need (Wait-For { if (-not (Find-One (ById "OooActive") $script:Main)) { $true } } 8) "Der Dialog schließt sich nicht" | Out-Null
    }

    # Kai 16.12.2026: Trennstriche zwischen den Mails fein, mittel oder kräftig.
    Test "Trennstriche zwischen den Mails: Fein, Mittel, Kräftig" {
        function Set-Lines([string]$name) {
            Open-Nav "settings"
            $choice = Need (Wait-For { Find-One (ById "RowLinesChoice") $script:Main } 10) "In den Einstellungen fehlt 'Trennstriche zwischen den Mails'"
            $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
            $item = Need (Wait-For { (Find-All (ByType $Type::ListItem)) | Where-Object { (Name-Of $_) -eq $name } | Select-Object -First 1 } 6) "In der Auswahl fehlt '$name'"
            $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 200
            try { $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse() } catch { }
            Start-Sleep -Milliseconds 400
            Open-Nav "all-inboxes"
            Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nach '$name' nicht wieder" | Out-Null
            Start-Sleep -Milliseconds 500
        }
        Set-Lines "Kräftig"
        Save-Shot "trennstriche-kraeftig.png"
        Set-Lines "Mittel"
        Save-Shot "trennstriche-mittel.png"
        Set-Lines "Fein"
    }

    Test "Abstand in der Mailliste: Luftig, Mittel, Kompakt" {
        function Five-Rows { $rows = Get-Rows; return ($rows[4].Current.BoundingRectangle.Bottom - $rows[0].Current.BoundingRectangle.Top) }
        # In den Einstellungen einen Abstand wählen und zurück in den Eingang gehen.
        function Set-Density([string]$name) {
            Open-Nav "settings"
            $choice = Need (Wait-For { Find-One (ById "DensityChoice") $script:Main } 10) "In den Einstellungen fehlt die Auswahl 'Abstand in der Mailliste'"
            $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
            $item = Need (Wait-For { (Find-All (ByType $Type::ListItem)) | Where-Object { (Name-Of $_) -eq $name } | Select-Object -First 1 } 6) "In der Auswahl fehlt '$name'"
            $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 200
            try { $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse() } catch { }
            Start-Sleep -Milliseconds 400
            Open-Nav "all-inboxes"
            Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nach dem Umschalten auf '$name' nicht wieder" | Out-Null
            Start-Sleep -Milliseconds 500
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht" | Out-Null
        $normal = Five-Rows
        Set-Density "Mittel"
        $medium = Five-Rows
        Save-Shot "liste-mittel.png"
        Set-Density "Kompakt"
        $compact = Five-Rows
        Save-Shot "liste-kompakt.png"
        Write-Host "        Fünf Mails brauchen $([int]$normal), $([int]$medium) und $([int]$compact) Bildpunkte Höhe (luftig, mittel, kompakt)"
        if ($compact -gt $normal * 0.62) { throw "Kompakt spart zu wenig Platz: fünf Mails brauchen $([int]$compact) statt $([int]$normal) Bildpunkte" }
        if ($medium -gt $normal * 0.92) { throw "Mittel spart gegenüber Luftig zu wenig Platz: $([int]$medium) statt $([int]$normal) Bildpunkte" }
        if ($medium -lt $compact * 1.15) { throw "Mittel ist kaum luftiger als Kompakt: $([int]$medium) statt $([int]$compact) Bildpunkte" }
        # Der kleine Pfeil klappt eine Mail auf (mehr Vorschau) und wieder zu.
        $row = (Get-Rows)[1]
        $closed = $row.Current.BoundingRectangle.Height
        $arrow = Need (Find-One (Both (ByType $Type::Button) (ByName "Vorschau aufklappen")) $row) "In der kompakten Liste fehlt der Pfeil zum Aufklappen"
        Click $arrow
        Need (Wait-For { if ((Get-Rows)[1].Current.BoundingRectangle.Height -gt $closed + 12) { $true } } 5) "Der Pfeil klappt die Mail nicht auf" | Out-Null
        Save-Shot "liste-kompakt-aufgeklappt.png"
        Click $arrow
        Need (Wait-For { if ((Get-Rows)[1].Current.BoundingRectangle.Height -lt $closed + 4) { $true } } 5) "Der Pfeil klappt die Mail nicht wieder zu" | Out-Null
        Set-Density "Luftig"
        $again = Five-Rows
        if ($again -lt $normal * 0.95) { throw "Nach dem Zurückstellen auf Luftig bleibt die Liste eng ($([int]$again) statt $([int]$normal))" }
    }

    Test "Ansicht der Liste: Vorschau und Unterhaltungen" {
        $view = Need (Find-One (ById "ViewMenu") $script:Main) "Über der Liste fehlt der Knopf für Sortieren und Ansicht"
        $tall = (Get-Rows)[1].Current.BoundingRectangle.Height
        Click $view
        Activate (Need (Menu-Entry "Vorschau*") "Im Menü fehlt 'Vorschau'")
        Activate (Need (Menu-Entry "Nur Betreff") "Im Menü fehlt 'Nur Betreff'")
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}{ESC}") } catch { }
        Need (Wait-For { $h = (Get-Rows)[1].Current.BoundingRectangle.Height; if ($h -gt 0 -and $h -lt $tall - 10) { $true } } 8) "Mit 'Nur Betreff' sind die Zeilen nicht niedriger geworden" | Out-Null
        Start-Sleep -Milliseconds 500
        Save-Shot "liste-nur-betreff.png"
        Click $view
        Activate (Need (Menu-Entry "Vorschau*") "Im Menü fehlt 'Vorschau'")
        Activate (Need (Menu-Entry "2 Zeilen") "Im Menü fehlt '2 Zeilen'")
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}{ESC}") } catch { }
        Need (Wait-For { $h = (Get-Rows)[1].Current.BoundingRectangle.Height; if ($h -gt $tall - 5) { $true } } 8) "Die Vorschau lässt sich nicht wieder auf zwei Zeilen stellen" | Out-Null

        $count = (Get-Rows).Count
        Click $view
        Activate (Need (Menu-Entry "Unterhaltungen*") "Im Menü fehlt 'Unterhaltungen zusammenfassen'")
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        Start-Sleep -Seconds 1
        if ($app.HasExited) { throw "Mail42 ist beim Zusammenfassen der Unterhaltungen abgestürzt (Exitcode $($app.ExitCode))" }
        if ((Get-Rows).Count -ne $count) { throw "Beim Zusammenfassen der Unterhaltungen sind Mails verschwunden ($((Get-Rows).Count) statt $count)" }
        Open-Row (Get-Rows)[0] | Out-Null
        Save-Shot "liste-unterhaltungen.png"
        Click $view
        Activate (Need (Menu-Entry "Unterhaltungen*") "Im Menü fehlt 'Unterhaltungen zusammenfassen'")
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        Start-Sleep -Milliseconds 600
    }

    # Die Startseite wird mit echten Mausklicks bedient. Wo ihre Knöpfe und Kacheln liegen, schreibt die App
    # selbst auf (siehe Home-Positions), damit die Klicks auch nach einer Änderung der Anordnung treffen.
    Test "Von der Startseite in die Mailansicht und zurück" {
        Show-Home
        Save-Shot "start-schnellzugriffe.png"
        Click-Home "mails"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf den Knopf zu den Mails bleibt die Startseite stehen" | Out-Null
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf den Knopf zu den Mails abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf den Knopf zu den Mails erscheint die Mailliste nicht" | Out-Null
        # Zurück zur Startseite und von dort in die Einstellungen.
        Show-Home
        Click-Home "settings"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf Einstellungen bleibt die Startseite stehen" | Out-Null
        if ($app.HasExited) { throw "Mail42 ist beim Öffnen der Einstellungen von der Startseite abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { Find-One (ByName "Darstellung") $script:Main }) "Die Einstellungen erscheinen nicht" | Out-Null
    }

    Test "Kachel auf der Startseite öffnet ihre Mails" {
        Show-Home
        $tiles = Home-Tiles
        if ($tiles.Count -lt 2) { throw "Auf der Startseite stehen nur $($tiles.Count) anklickbare Kacheln" }
        Write-Host ("        Kacheln: " + ($tiles -join ", "))
        Click-Home $tiles[0]
        Start-Sleep -Seconds 2
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf die Kachel abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel $($tiles[0]) bleibt die Startseite stehen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf die Kachel erscheint die Mailliste nicht" | Out-Null
        # Dasselbe mit einer zweiten Kachel, damit der Wechsel hin und zurück sicher sitzt.
        Show-Home
        Click-Home $tiles[1]
        Start-Sleep -Seconds 2
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf die Kachel $($tiles[1]) abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel $($tiles[1]) bleibt die Startseite stehen" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Kalender-Kachel auf der Startseite öffnet den Kalender" {
        Show-Home
        if (-not (Home-Positions).ContainsKey("tile:calendar")) { throw "Auf der Startseite fehlt die Kalender-Kachel" }
        Save-Shot "start-kalender-kachel.png"
        Click-Home "tile:calendar"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kalender-Kachel bleibt die Startseite stehen" | Out-Null
        Need (Wait-For { Find-One (ById "CalendarAdd") $script:Main } 10) "Die Kalender-Kachel öffnet den Kalender nicht" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Deep Thought schlägt vor: Karte auf der Startseite, ausblenden, Schalter in den Einstellungen" {
        $togglePattern = [System.Windows.Automation.TogglePattern]::Pattern
        function Suggested { return , @((Home-Positions).Keys | Where-Object { $_ -like "suggest:dismiss:?*" } | Sort-Object) }
        Show-Home
        $before = Suggested
        Write-Host ("        Vorschläge auf der Startseite: " + $before.Count)
        if ($before.Count -gt 0) {
            Save-Shot "start-vorschlaege.png"
            # Das × blendet genau diesen Vorschlag aus; er kommt nicht wieder.
            $gone = $before[-1]
            Click-Home $gone
            Need (Wait-For { if (-not ((Suggested) -contains $gone)) { $true } } 8) "Das × blendet den Vorschlag nicht aus" | Out-Null
        }
        # Der Schalter steht bei den Pro-Einstellungen unter KI. Aus: Die Karte ist weg.
        Open-Nav "settings"
        $pro = Need (Wait-For { Find-One (ById "SettingsProToggle") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Pro-Einstellungen'"
        $wasPro = $pro.GetCurrentPattern($togglePattern).Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On
        if (-not $wasPro) { $pro.GetCurrentPattern($togglePattern).Toggle() }
        try {
            $switch = Need (Wait-For { Find-One (ById "SuggestionsToggle") $script:Main } 8) "In den Einstellungen fehlt der Schalter 'Vorschläge von Deep Thought'"
            if ($switch.GetCurrentPattern($togglePattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { throw "Die Vorschläge sind am Anfang nicht eingeschaltet" }
            $switch.GetCurrentPattern($togglePattern).Toggle()
            Start-Sleep -Milliseconds 300
            Show-Home
            if ((Suggested).Count -gt 0) { throw "Trotz ausgeschalteter Vorschläge zeigt die Startseite welche" }
        }
        finally {
            Open-Nav "settings"
            $switch = Wait-For { Find-One (ById "SuggestionsToggle") $script:Main } 8
            if ($switch -and $switch.GetCurrentPattern($togglePattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { $switch.GetCurrentPattern($togglePattern).Toggle() }
            Start-Sleep -Milliseconds 300
            if (-not $wasPro) {
                $pro = Find-One (ById "SettingsProToggle") $script:Main
                if ($pro -and $pro.GetCurrentPattern($togglePattern).Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) { $pro.GetCurrentPattern($togglePattern).Toggle() }
            }
        }
        if ($before.Count -gt 1) {
            Show-Home
            Need (Wait-For { if ((Suggested).Count -ge 1) { $true } } 8) "Nach dem Wiedereinschalten kommen die Vorschläge nicht zurück" | Out-Null
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Startseite anpassen: Kachel entfernen und zurücksetzen" {
        function Remove-Buttons { @(Find-All (Both (ByType $Type::Button) (ByName "Entfernen")) $script:Main) }
        Show-Home
        $tiles = @((Home-Positions).Keys | Where-Object { $_ -like "tile:?*" }).Count
        try {
            Click (Need (Find-One (ById "HomeEdit") $script:Main) "Auf der Startseite fehlt 'Anpassen'")
            Need (Wait-For { if ((Remove-Buttons).Count -ge 3) { $true } } 8) "Im Anpassen-Modus tragen die Kacheln keine Knöpfe" | Out-Null
            $before = (Remove-Buttons).Count
            Need (Find-One (Both (ByType $Type::Button) (ByName "Nach hinten")) $script:Main) "Im Anpassen-Modus fehlt 'Nach hinten' zum Verschieben" | Out-Null
            Start-Sleep -Milliseconds 500
            Save-Shot "start-anpassen.png"
            Click (Remove-Buttons)[-1]
            Need (Wait-For { if ((Remove-Buttons).Count -eq $before - 1) { $true } } 8) "'Entfernen' nimmt die Kachel nicht von der Startseite" | Out-Null
            Need (Wait-For { Find-One (ById "HomeAdd") $script:Main } 6) "Nach dem Entfernen fehlt 'Kachel hinzufügen'" | Out-Null
            Click (Need (Find-One (ById "HomeReset") $script:Main) "Im Anpassen-Modus fehlt 'Zurücksetzen'")
            Need (Wait-For { if ((Remove-Buttons).Count -eq $before) { $true } } 8) "'Zurücksetzen' bringt die entfernte Kachel nicht zurück" | Out-Null
        }
        finally {
            $reset = Find-One (ById "HomeReset") $script:Main
            if ($reset) { Click (Find-One (ById "HomeEdit") $script:Main) }
        }
        Need (Wait-For { if (@((Home-Positions).Keys | Where-Object { $_ -like "tile:?*" }).Count -eq $tiles) { $true } } 8) "Nach 'Fertig' stehen nicht wieder alle Kacheln da" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    # Aus dem Vollbild in ein kleines Fenster: Alles muss weiter auf einen Blick zu sehen sein.
    Test "Kleines Fenster: Startseite und Mailansicht passen hinein" {
        $handle = [IntPtr]$script:Main.Current.NativeWindowHandle
        try {
            [M42Input]::ShowWindow($handle, 9) | Out-Null      # aus dem Vollbild holen
            Start-Sleep -Milliseconds 500
            [M42Input]::MoveWindow($handle, 60, 40, 1120, 700, $true) | Out-Null
            Start-Sleep -Seconds 1
            Show-Home
            Start-Sleep -Seconds 1
            Save-Shot "klein-startseite.png"
            $map = Home-Positions
            $page = $map["page"]
            Write-Host ("        Seite: " + ($page -join ","))
            $checked = 0
            foreach ($name in $map.Keys) {
                if ($name -eq "page") { continue }
                $r = $map[$name]
                if ($r[0] -lt $page[0] - 1 -or $r[1] -lt $page[1] - 1 -or $r[2] -gt $page[2] + 1 -or $r[3] -gt $page[3] + 1) {
                    throw "Im kleinen Fenster ragt '$name' aus der Startseite heraus ($($r -join ',') in $($page -join ','))"
                }
                $checked++
            }
            if ($checked -lt 4) { throw "Im kleinen Fenster sind nur $checked Teile der Startseite zu sehen" }
            Click-Home (Home-Tiles)[0]
            Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Im kleinen Fenster führt die Kachel nicht in die Mailansicht" | Out-Null
            Need (Wait-For { if ((Get-Rows).Count -ge 3) { $true } } 15) "Im kleinen Fenster erscheint die Mailliste nicht" | Out-Null
            Open-Row (Get-Rows)[0] | Out-Null
            Start-Sleep -Milliseconds 800
            Save-Shot "klein-mailansicht.png"
            # Jeder Knopf über der Mail muss ganz im Fenster liegen, auch der letzte (Drucken).
            $window = $script:Main.Current.BoundingRectangle
            foreach ($id in @("ActionReply", "ActionDelete", "ActionMove")) {
                $button = Need (Find-One (ById $id) $script:Main) "Im kleinen Fenster fehlt der Knopf $id"
                $b = $button.Current.BoundingRectangle
                if ($b.Right -gt $window.Right -or $b.Width -lt 10) { throw "Im kleinen Fenster ragt der Knopf $id aus dem Fenster" }
            }
            $print = Need (Find-One (Both (ByType $Type::Button) (ByName "Drucken")) $script:Main) "Im kleinen Fenster fehlt der Knopf Drucken"
            $b = $print.Current.BoundingRectangle
            if ($b.Right -gt $window.Right -or $b.Width -lt 10) { throw "Im kleinen Fenster ragt der Knopf Drucken aus dem Fenster ($($b.Right) > $($window.Right))" }
        }
        finally {
            [M42Input]::ShowWindow($handle, 3) | Out-Null      # zurück ins Vollbild
            Start-Sleep -Seconds 1
        }
    }

    Test "Anhang-Übersicht: finden, ansehen, zur Mail springen" {
        Open-Nav "attachments"
        $open = Need (Wait-For { Find-One (ById "AttachmentOpen0") $script:Main } 15) "In der Anhang-Übersicht steht kein Anhang"
        Start-Sleep -Milliseconds 600
        Save-Shot "anhaenge.png"
        # Suche: Unsinn findet nichts, der Absender findet die Rechnung.
        $search = Need (Find-One (ById "AttachmentSearch") $script:Main) "In der Anhang-Übersicht fehlt das Suchfeld"
        $search.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("gibtesnicht")
        Need (Wait-For { if (-not (Find-One (ById "AttachmentOpen0") $script:Main)) { $true } } 8) "Die Suche in den Anhängen filtert nicht" | Out-Null
        $search.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("Rechnung")
        $open = Need (Wait-For { Find-One (ById "AttachmentOpen0") $script:Main } 8) "Die Suche nach 'Rechnung' findet den Anhang nicht"
        Click $open
        $viewer = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -like "*.pdf * Mail42" } | Select-Object -First 1 } 20
        Need $viewer "Aus der Anhang-Übersicht geht der PDF-Betrachter nicht auf" | Out-Null
        Close-Window $viewer
        Click (Need (Find-One (ById "AttachmentMail0") $script:Main) "In der Anhang-Übersicht fehlt der Knopf 'Zur Mail'")
        Need (Wait-For { Find-One (ById "Attachment0") $script:Main } 15) "'Zur Mail' öffnet die Mail mit dem Anhang nicht" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Newsletter abmelden" {
        Open-Nav "all-inboxes"
        # Newsletter liegen im Fokus-Posteingang unter 'Sonstige'.
        Click (Need (Wait-For { Find-One (ById "ChipOther") $script:Main } 10) "Im Eingang fehlt der Bereich 'Sonstige'")
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Neue Norm*" } | Select-Object -First 1 } 15) "Der Beispiel-Newsletter steht nicht in der Liste"
        Open-Row $row | Out-Null
        $button = Need (Wait-For { Find-One (ById "Unsubscribe") $script:Main } 10) "Am Newsletter fehlt 'Abmelden'"
        Click $button
        # Danach steht dort, dass abgemeldet wurde, und der Knopf ist weg.
        Need (Wait-For { if (-not (Find-One (ById "Unsubscribe") $script:Main)) { $true } } 10) "Nach dem Abmelden steht der Knopf immer noch da" | Out-Null
        Need (Wait-For { Find-One (ByName "Von diesem Newsletter hast du dich abgemeldet.") $script:Main } 6) "Nach dem Abmelden fehlt die Bestätigung an der Mail" | Out-Null
        Start-Sleep -Milliseconds 500
        Save-Shot "abmelden.png"
        # Eine normale Mail (zurück im Fokus) bietet kein Abmelden an.
        Click (Need (Find-One (ById "ChipAll") $script:Main) "Der Bereich 'Fokus' fehlt")
        Need (Wait-For { if ((Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" }) { $true } } 8) "Zurück im Fokus fehlt die normale Post" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
        Start-Sleep -Seconds 1
        if (Find-One (ById "Unsubscribe") $script:Main) { throw "Auch eine normale Mail bietet 'Abmelden' an" }
    }

    Test "Auftrag aus Mail: Kunde wird erkannt, kopieren für ES Office" {
        Open-Nav "all-inboxes"
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1 } 10) "Die Mail von Anna Schmidt steht nicht im Eingang"
        Open-Row $row | Out-Null
        Click (Need (Wait-For { Find-One (ById "ActionOrder") $script:Main } 8) "Über der Mail fehlt der Knopf 'Auftrag'")
        $customer = Need (Wait-For { Find-One (ById "OrderCustomer") $script:Main } 10) "Der Dialog 'Auftrag aus Mail' geht nicht auf"
        $name = $customer.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($name -ne "Anna Schmidt") { throw "Als Kunde steht '$name' statt Anna Schmidt da" }
        $text = (Need (Find-One (ById "OrderText") $script:Main) "Das Feld 'Anliegen' fehlt").GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($text -notlike "*Videoüberwachung*") { throw "Das Anliegen aus der Mail fehlt" }
        Start-Sleep -Milliseconds 300
        Save-Shot "auftrag-aus-mail.png"
        # Ohne eingerichteten Leitstand: klare Meldung, der Dialog bleibt offen.
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "An Leitstand senden")) $script:Main) "Im Dialog fehlt 'An Leitstand senden'")
        Need (Wait-For { $s = Find-One (ById "OrderStatus") $script:Main; if ($s -and (Name-Of $s) -like "*noch nicht eingerichtet*") { $s } } 6) "Ohne eingerichteten Leitstand kommt keine klare Meldung" | Out-Null
        Need (Wait-For { Find-One (ById "OrderUrl") $script:Main } 6) "Die Felder zum Einrichten klappen nicht auf" | Out-Null
        # Kopieren für ES Office: Der Auftrag liegt als Text in der Zwischenablage.
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Für ES Office kopieren")) $script:Main) "Im Dialog fehlt 'Für ES Office kopieren'")
        Need (Wait-For { if (-not (Find-One (ById "OrderCustomer") $script:Main)) { $true } } 8) "Der Dialog schließt sich nach dem Kopieren nicht" | Out-Null
        $clip = ""
        try { $clip = [System.Windows.Forms.Clipboard]::GetText() } catch { }
        if ($clip -notlike "Kunde: Anna Schmidt*") { throw "In der Zwischenablage steht nicht der Auftrag: '$($clip.Substring(0, [Math]::Min(60, $clip.Length)))'" }
    }

    Test "Regel aus Mail: vorausgefüllt, prüfen, speichern, in den Einstellungen löschen" {
        Open-Nav "all-inboxes"
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1 } 10) "Die Mail von Anna Schmidt steht nicht im Eingang"
        Open-Row $row | Out-Null
        Click (Need (Wait-For { Find-One (ById "ActionRule") $script:Main } 8) "Über der Mail fehlt der Knopf 'Regel'")
        $from = Need (Wait-For { Find-One (ById "RuleFrom") $script:Main } 10) "Der Dialog 'Neue Regel' geht nicht auf"
        $value = $from.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($value.Length -eq 0) { throw "Der Absender aus der Mail ist nicht vorausgefüllt" }
        Click (Need (Find-One (ById "RuleCheck") $script:Main) "Im Dialog fehlt 'Wie viele Mails im Eingang passen?'")
        Need (Wait-For { $h = Find-One (ById "RuleHint") $script:Main; if ($h -and (Name-Of $h) -like "*pass*") { $h } } 8) "'Wie viele Mails passen?' meldet nichts" | Out-Null
        $choice = Need (Find-One (ById "RuleAction") $script:Main) "Im Dialog fehlt die Auswahl, was geschehen soll"
        $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        $item = Need (Wait-For { (Find-All (ByType $Type::ListItem)) | Where-Object { (Name-Of $_) -eq "Markieren (Fahne)" } | Select-Object -First 1 } 6) "In der Auswahl fehlt 'Markieren (Fahne)'"
        $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
        Start-Sleep -Milliseconds 200
        try { $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse() } catch { }
        Start-Sleep -Milliseconds 300
        Save-Shot "regel.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Dialog fehlt 'Speichern'")
        # Nach dem Speichern zeigt Mail42 die Liste der Regeln.
        Need (Wait-For { Find-One (ById "Rule0") $script:Main } 10) "Nach dem Speichern steht die Regel nicht in der Liste: $(Name-Of (Find-One (ById 'RuleHint') $script:Main))" | Out-Null
        Need (Find-One (ById "RuleOn0") $script:Main) "An der Regel fehlt der Schalter an/aus" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "regeln.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig")) $script:Main) "In der Regelliste fehlt 'Fertig'")
        Need (Wait-For { if (-not (Find-One (ById "RulesList") $script:Main)) { $true } } 8) "Die Regelliste schließt nicht" | Out-Null
        # In den Einstellungen unter „Regeln“ wieder löschen.
        Open-Nav "settings"
        Click (Need (Wait-For { Find-One (ById "RulesOpen") $script:Main } 10) "In den Einstellungen fehlt 'Regeln bearbeiten'")
        Click (Need (Wait-For { Find-One (ById "RuleDelete0") $script:Main } 10) "In den Einstellungen fehlt die gespeicherte Regel")
        Need (Wait-For { if (-not (Find-One (ById "Rule0") $script:Main)) { $true } } 8) "Die Regel lässt sich nicht löschen" | Out-Null
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig")) $script:Main) "In der Regelliste fehlt 'Fertig'")
        Need (Wait-For { if (-not (Find-One (ById "RulesList") $script:Main)) { $true } } 8) "Die Regelliste schließt nicht" | Out-Null
    }

    Test "Suche mit Filtern: Anhang, Zeitraum, Absender, Konto" {
        function Hits { @(Get-Rows).Count }
        Open-Nav "all-inboxes"
        $box = Need (Wait-For { Find-One (ById "SearchBox") $script:Main } 10) "Das Suchfeld fehlt"
        $box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("e")
        $attachment = Need (Wait-For { Find-One (ById "FilterAttachment") $script:Main } 10) "In der Trefferliste fehlen die Filter"
        Need (Wait-For { if ((Hits) -ge 4) { $true } } 8) "Die Suche nach 'e' findet zu wenig" | Out-Null
        # Die Liste füllt sich nach und nach: erst zählen, wenn die Zahl stehen bleibt.
        $all = 0
        for ($i = 0; $i -lt 12; $i++) { Start-Sleep -Milliseconds 400; $n = Hits; if ($n -eq $all) { break }; $all = $n }

        # Mit Anhang: weniger Treffer, wieder aus: alle.
        Click $attachment
        Need (Wait-For { $n = Hits; if ($n -gt 0 -and $n -lt $all) { $true } } 8) "'Mit Anhang' grenzt die Treffer nicht ein" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "suche-filter.png"
        Click $attachment
        Need (Wait-For { if ((Hits) -ge $all) { $true } } 8) "Ohne 'Mit Anhang' kommen nicht wieder alle Treffer" | Out-Null

        # Zeitraum: heute.
        Click (Need (Wait-For { Find-One (ById "FilterPeriod") $script:Main } 6) "Der Filter 'Zeitraum' fehlt")
        Activate (Need (Menu-Entry "Heute") "Im Menü 'Zeitraum' fehlt 'Heute'")
        Need (Wait-For { $n = Hits; if ($n -gt 0 -and $n -lt $all) { $true } } 8) "'Heute' grenzt die Treffer nicht ein" | Out-Null
        Click (Need (Wait-For { Find-One (ById "FilterPeriod") $script:Main } 6) "Der Filter 'Zeitraum' fehlt")
        Activate (Need (Menu-Entry "Jederzeit") "Im Menü 'Zeitraum' fehlt 'Jederzeit'")
        Need (Wait-For { if ((Hits) -eq $all) { $true } } 8) "'Jederzeit' bringt nicht wieder alle Treffer" | Out-Null

        # Absender: einer aus den Treffern.
        Click (Need (Wait-For { Find-One (ById "FilterSender") $script:Main } 6) "Der Filter 'Absender' fehlt")
        Click (Need (Menu-Entry "Anna Schmidt") "Im Menü 'Absender' fehlt Anna Schmidt")
        Need (Wait-For { $r = @(Get-Rows); if ($r.Count -gt 0 -and $r.Count -lt $all -and -not ($r | Where-Object { (Name-Of $_) -notlike "Anna Schmidt*" })) { $true } } 8) "Der Filter 'Absender' zeigt nicht nur Mails von Anna Schmidt" | Out-Null
        Click (Need (Wait-For { Find-One (ById "FilterSender") $script:Main } 6) "Der Filter 'Absender' fehlt")
        Click (Need (Menu-Entry "Alle Absender") "Im Menü 'Absender' fehlt 'Alle Absender'")
        Need (Wait-For { if ((Hits) -eq $all) { $true } } 8) "'Alle Absender' bringt nicht wieder alle Treffer" | Out-Null

        # Konto: Das Menü nennt das Demo-Konto.
        Click (Need (Wait-For { Find-One (ById "FilterAccount") $script:Main } 6) "Der Filter 'Konto' fehlt")
        Need (Menu-Entry "Alle Konten") "Im Menü 'Konto' fehlt 'Alle Konten'" | Out-Null
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }

        # Suche leeren: zurück im Eingang, die Filter sind weg.
        $box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("")
        Need (Wait-For { if (-not (Find-One (ById "FilterAttachment") $script:Main)) { $true } } 8) "Nach dem Leeren der Suche stehen die Filter noch da" | Out-Null
    }

    Test "Fokus-Posteingang: Newsletter liegen unter 'Sonstige', abschaltbar" {
        function Newsletter { (Get-Rows) | Where-Object { (Name-Of $_) -like "Sicherheitstechnik aktuell*" } | Select-Object -First 1 }
        Open-Nav "all-inboxes"
        $other = Need (Wait-For { Find-One (ById "ChipOther") $script:Main } 10) "Im Eingang fehlt der Bereich 'Sonstige'"
        # Ein früherer Test kann 'Sonstige' offen gelassen haben: mit 'Fokus' beginnen.
        Click (Need (Find-One (ById "ChipAll") $script:Main) "Der Bereich 'Fokus' fehlt")
        Start-Sleep -Milliseconds 500
        Need (Wait-For { if ((Get-Rows).Count -gt 0) { $true } } 8) "Der Eingang ist leer" | Out-Null
        if (Newsletter) { throw "Der Newsletter steht zwischen der normalen Post" }
        Start-Sleep -Milliseconds 300
        Save-Shot "fokus.png"
        Click $other
        Need (Wait-For { Newsletter } 8) "Unter 'Sonstige' fehlt der Newsletter" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "fokus-sonstige.png"
        Click (Need (Find-One (ById "ChipAll") $script:Main) "Der Bereich 'Fokus' fehlt")
        Need (Wait-For { if (-not (Newsletter)) { $true } } 8) "Zurück im Fokus steht der Newsletter noch da" | Out-Null

        # Abschalten: alles wieder in einer Liste, 'Sonstige' verschwindet. Dann wieder einschalten.
        # Das Menü geht direkt nach dem Schließen manchmal nicht sofort wieder auf: ein zweiter Versuch.
        function Toggle-Focus($button) {
            $entry = $null
            for ($try = 0; $try -lt 3 -and -not $entry; $try++) {
                Start-Sleep -Milliseconds 400
                Click $button
                $entry = Menu-Entry "Fokus-Posteingang*"
            }
            Activate (Need $entry "Im Menü fehlt 'Fokus-Posteingang'")
        }
        $view = Need (Find-One (ById "ViewMenu") $script:Main) "Über der Liste fehlt der Knopf für Sortieren und Ansicht"
        Toggle-Focus $view
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        Need (Wait-For { if (-not (Find-One (ById "ChipOther") $script:Main)) { $true } } 8) "Ohne Fokus-Posteingang steht 'Sonstige' noch da" | Out-Null
        Toggle-Focus $view
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        Need (Wait-For { Find-One (ById "ChipOther") $script:Main } 8) "Der Fokus-Posteingang lässt sich nicht wieder einschalten" | Out-Null
    }

    Test "Schnellaktionen an der Zeile: zurückstellen, zurückholen, archivieren" {
        # Die Knöpfe erscheinen nur unter dem Mauszeiger, also wirklich mit der Maus hinfahren.
        function Hover($element) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            $x = [int]($r.Left + $r.Width / 2); $y = [int]($r.Top + $r.Height / 2)
            [M42Input]::SetCursorPos($x - 6, $y) | Out-Null
            Start-Sleep -Milliseconds 120
            [M42Input]::mouse_event(1, 3, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 120
            [M42Input]::mouse_event(1, 3, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 350
        }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
        Start-Sleep -Milliseconds 500
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -notlike "*Einladung*" } | Select-Object -Skip 1 -First 1 } 10) "Im Eingang stehen keine Mails"
        $name = Name-Of $row
        # Die Maus kann von einem früheren Test noch über der Liste stehen: erst in den Kopf des Fensters schieben.
        $window = $script:Main.Current.BoundingRectangle
        [M42Input]::SetCursorPos([int]($window.X + 420), [int]($window.Y + 20)) | Out-Null
        [M42Input]::mouse_event(0x0001, 1, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 600
        if (Find-One (ById "QuickDelete") $script:Main) { throw "Die Schnellaktionen sind sichtbar, ohne dass die Maus auf einer Mail steht" }
        Hover $row
        $snooze = Need (Wait-For { Find-One (ById "QuickSnooze") $script:Main } 5) "Beim Überfahren erscheint 'Zurückstellen' nicht"
        Need (Find-One (ById "QuickArchive") $script:Main) "Beim Überfahren erscheint 'Archivieren' nicht" | Out-Null
        Need (Find-One (ById "QuickDelete") $script:Main) "Beim Überfahren erscheint 'Löschen' nicht" | Out-Null
        Save-Shot "schnellaktionen.png"

        # Zurückstellen bis morgen: Die Mail verschwindet und steht unter 'Zurückgestellt'.
        Click $snooze
        Click (Need (Menu-Entry "Morgen*") "Das Menü mit den Zeiten zum Zurückstellen geht nicht auf")
        Need (Wait-For { if (-not (Find-Row $name)) { $true } } 8) "Die zurückgestellte Mail steht noch im Eingang" | Out-Null
        Need (Wait-For { Find-One (ById "Nav_smart:snoozed") $script:Main } 8) "In der Seitenleiste fehlt 'Zurückgestellt'" | Out-Null
        Open-Nav "smart:snoozed"
        $parked = Need (Wait-For { Find-Row $name } 8) "Die Mail steht nicht unter 'Zurückgestellt'"
        Start-Sleep -Milliseconds 300
        Save-Shot "zurueckgestellt.png"

        # Dort holt derselbe Knopf sie sofort zurück.
        Hover $parked
        Click (Need (Wait-For { Find-One (ById "QuickSnooze") $script:Main } 5) "Unter 'Zurückgestellt' fehlt der Knopf zum Zurückholen")
        # 'Zurückgestellt' ist jetzt leer: Der Eintrag links verschwindet, und Mail42 geht von selbst in den Eingang.
        Need (Wait-For { if (-not (Find-One (ById "Nav_smart:snoozed") $script:Main)) { $true } } 8) "Der Eintrag 'Zurückgestellt' bleibt stehen, obwohl nichts mehr darin liegt" | Out-Null
        $row = Need (Wait-For { Find-Row $name } 10) "Die zurückgeholte Mail fehlt im Eingang"
        $title = Find-One (ById "MailboxTitle") $script:Main
        if ($title -and (Name-Of $title) -ne "Eingang") { throw "Nach dem Zurückholen steht die Liste nicht im Eingang, sondern in '$(Name-Of $title)'" }

        # Archivieren direkt an der Zeile, dann rückgängig.
        Hover $row
        Click (Need (Wait-For { Find-One (ById "QuickArchive") $script:Main } 5) "Beim Überfahren erscheint 'Archivieren' nicht")
        Need (Wait-For { if (-not (Find-Row $name)) { $true } } 8) "Die archivierte Mail steht noch im Eingang" | Out-Null
        Click-Undo (Need (Wait-For { Toast-Undo } 5) "Knopf 'Rückgängig' fehlt")
        Need (Wait-For { Find-Row $name } 8) "'Rückgängig' hat die archivierte Mail nicht zurückgeholt" | Out-Null
    }

    Test "Kalender: Monat ansehen, Termin anlegen und löschen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Agenda-Entry([string]$like) {
            foreach ($b in $script:Main.FindAll($Scope::Descendants, (ByType $Type::Button))) {
                if ($b.Current.AutomationId -like "AgendaEvent*" -and $b.Current.Name -like $like) { return $b }
            }
            return $null
        }
        Open-Nav "calendar"
        $title = Need (Wait-For { $t = Find-One (ById "CalendarTitle") $script:Main; if ($t -and (Name-Of $t) -ne "") { $t } } 10) "Der Kalender zeigt keinen Monat"
        $month = Name-Of $title
        # Der Beispieltermin von heute (12:30 bis 13:30) steht nur dort, solange er nicht vorbei ist.
        if ((Get-Date).TimeOfDay -lt [TimeSpan]::FromHours(13.4)) {
            Need (Wait-For { Agenda-Entry "Mittag mit Thomas*" } 8) "Unter 'Als Nächstes' fehlt der Beispieltermin von heute" | Out-Null
        } else {
            Need (Wait-For { Agenda-Entry "*" } 8) "Unter 'Als Nächstes' steht kein Beispieltermin" | Out-Null
        }
        $days = @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalDay_*" })
        if ($days.Count -ne 42) { throw "Der Monat hat $($days.Count) statt 42 Tage" }
        $chips = @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalEvent_*" })
        if ($chips.Count -lt 3) { throw "Im Monat stehen nur $($chips.Count) Termine, erwartet sind die Beispieltermine" }
        Start-Sleep -Milliseconds 400
        Save-Shot "kalender.png"

        # Neuer Termin über den Knopf oben rechts.
        Click (Need (Find-One (ById "CalendarAdd") $script:Main) "Im Kalender fehlt 'Neuer Termin'")
        $field = Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Dialog für den neuen Termin geht nicht auf"
        # Ohne Titel darf nichts gespeichert werden.
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Termin-Dialog fehlt 'Speichern'")
        Need (Wait-For { $s = Find-One (ById "EventStatus") $script:Main; if ($s -and (Name-Of $s) -like "*Titel*") { $s } } 5) "Ein Termin ohne Titel wurde nicht abgelehnt" | Out-Null
        Set-Value $field "Klicktest Termin"
        Set-Value (Need (Find-One (ById "EventLocation") $script:Main) "Im Termin-Dialog fehlt der Ort") "Werkstatt"
        Start-Sleep -Milliseconds 300
        Save-Shot "termin-neu.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Termin-Dialog fehlt 'Speichern'")
        $entry = Need (Wait-For { Agenda-Entry "Klicktest Termin*" } 8) "Der neue Termin steht nicht unter 'Als Nächstes'"

        # Öffnen und wieder löschen.
        Click $entry
        Need (Wait-For { $f = Find-One (ById "EventTitle") $script:Main; if ($f -and $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "Klicktest Termin") { $f } } 8) "Der Termin lässt sich nicht öffnen" | Out-Null
        Click (Need (Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Löschen")) $script:Main } 8) "Im Termin-Dialog fehlt 'Löschen'")
        Need (Wait-For { if (-not (Agenda-Entry "Klicktest Termin*")) { $true } } 8) "Der gelöschte Termin steht noch im Kalender" | Out-Null

        # Ein Klick auf einen Tag öffnet einen neuen Termin für diesen Tag; Abbrechen legt nichts an.
        # Der Monat wurde neu gezeichnet, also die Tage frisch suchen.
        $days = @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalDay_*" })
        Click $days[20]
        Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Klick auf einen Tag öffnet keinen Termin" | Out-Null
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Termin-Dialog fehlt 'Abbrechen'")
        Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null

        # Blättern und zurück zu heute.
        Click (Need (Find-One (ById "CalendarNext") $script:Main) "Im Kalender fehlt 'Nächster Monat'")
        Need (Wait-For { $t = Find-One (ById "CalendarTitle") $script:Main; if ($t -and (Name-Of $t) -ne $month) { $t } } 6) "Der Kalender blättert nicht zum nächsten Monat" | Out-Null
        Click (Need (Find-One (ById "CalendarToday") $script:Main) "Im Kalender fehlt 'Heute'")
        Need (Wait-For { $t = Find-One (ById "CalendarTitle") $script:Main; if ($t -and (Name-Of $t) -eq $month) { $t } } 6) "'Heute' führt nicht zum aktuellen Monat zurück" | Out-Null

        # Einen Kalender ausblenden: Seine Termine verschwinden, die Team-Runde gehört zu 'Team'.
        Click (Need (Find-One (ById "CalendarToggle_Team") $script:Main) "In der Kalenderliste fehlt 'Team'")
        Need (Wait-For { $n = @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalEvent_*" }).Count; if ($n -lt $chips.Count) { $true } } 6) "Nach dem Ausblenden von 'Team' stehen noch alle Termine im Monat" | Out-Null
        Click (Need (Find-One (ById "CalendarToggle_Team") $script:Main) "Der Kalender 'Team' ist aus der Liste verschwunden")
        Need (Wait-For { $n = @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalEvent_*" }).Count; if ($n -ge $chips.Count) { $true } } 6) "Nach dem Einblenden von 'Team' fehlen Termine" | Out-Null
    }

    Test "Kalender: Woche und Tag mit Stundenraster" {
        function Week-Events { return , @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "WeekEvent_*" }) }
        function Week-Days { return , @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "WeekDay_*" }) }
        function Cal-Title { $t = Find-One (ById "CalendarTitle") $script:Main; if ($t) { Name-Of $t } else { "" } }
        Open-Nav "calendar"
        Need (Wait-For { if ((Cal-Title) -ne "") { $true } } 10) "Der Kalender zeigt keinen Monat" | Out-Null
        $month = Cal-Title
        try {
            # Woche: sieben Tage, der Beispieltermin von heute steht im Raster.
            Click (Need (Find-One (ById "CalendarModeWeek") $script:Main) "Im Kalender fehlt 'Woche'")
            Need (Wait-For { if ((Week-Days).Count -eq 7) { $true } } 8) "Die Wochenansicht zeigt keine sieben Tage" | Out-Null
            $week = Cal-Title
            if ($week -eq $month -or $week -notlike "*–*") { throw "Die Wochenansicht hat keinen Wochentitel: '$week'" }
            $lunch = Need (Wait-For { (Week-Events) | Where-Object { $_.Current.Name -like "Mittag mit Thomas*" } | Select-Object -First 1 } 8) "In der Woche fehlt der Beispieltermin von heute"
            Start-Sleep -Milliseconds 600
            Save-Shot "kalender-woche.png"
            # Ein Klick auf den Termin öffnet ihn.
            Click $lunch
            Need (Wait-For { $f = Find-One (ById "EventTitle") $script:Main; if ($f -and $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "Mittag mit Thomas") { $f } } 8) "Der Termin lässt sich aus der Woche nicht öffnen" | Out-Null
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Termin-Dialog fehlt 'Abbrechen'")
            Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null
            # Blättern und zurück zu heute.
            Click (Need (Find-One (ById "CalendarNext") $script:Main) "Im Kalender fehlt 'Nächste Woche'")
            Need (Wait-For { $t = Cal-Title; if ($t -ne "" -and $t -ne $week) { $true } } 6) "Die Woche blättert nicht weiter" | Out-Null
            Click (Need (Find-One (ById "CalendarToday") $script:Main) "Im Kalender fehlt 'Heute'")
            Need (Wait-For { if ((Cal-Title) -eq $week) { $true } } 6) "'Heute' führt nicht zur aktuellen Woche zurück" | Out-Null

            # Tag: ein einzelner Tag, wieder mit dem Termin von heute.
            Click (Need (Find-One (ById "CalendarModeDay") $script:Main) "Im Kalender fehlt 'Tag'")
            Need (Wait-For { if ((Week-Days).Count -eq 1) { $true } } 8) "Die Tagesansicht zeigt nicht genau einen Tag" | Out-Null
            Need (Wait-For { (Week-Events) | Where-Object { $_.Current.Name -like "Mittag mit Thomas*" } | Select-Object -First 1 } 8) "Am Tag fehlt der Beispieltermin von heute" | Out-Null
            $day = Cal-Title
            Start-Sleep -Milliseconds 600
            Save-Shot "kalender-tag.png"
            Click (Need (Find-One (ById "CalendarNext") $script:Main) "Im Kalender fehlt 'Nächster Tag'")
            Need (Wait-For { $t = Cal-Title; if ($t -ne "" -and $t -ne $day) { $true } } 6) "Der Tag blättert nicht weiter" | Out-Null

            # Aus der Woche führt die Zahl über einem Tag in genau diesen Tag.
            Click (Need (Find-One (ById "CalendarModeWeek") $script:Main) "Im Kalender fehlt 'Woche'")
            Need (Wait-For { if ((Week-Days).Count -eq 7) { $true } } 8) "Zurück in die Woche geht es nicht" | Out-Null
            $first = (Week-Days)[0]
            $label = $first.Current.Name
            Click $first
            Need (Wait-For { if ((Week-Days).Count -eq 1 -and (Cal-Title) -eq $label) { $true } } 8) "Der Klick auf die Zahl eines Tages zeigt nicht diesen Tag ('$label')" | Out-Null
        }
        finally {
            # Ein noch offener Termin würde alle späteren Tests blockieren.
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
            # Die späteren Tests erwarten den Monat.
            $back = Find-One (ById "CalendarModeMonth") $script:Main
            if ($back) { Click $back }
        }
        Need (Wait-For { if (@($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalDay_*" }).Count -eq 42) { $true } } 8) "Zurück in den Monat geht es nicht" | Out-Null
        Click (Need (Find-One (ById "CalendarToday") $script:Main) "Im Kalender fehlt 'Heute'")
        Need (Wait-For { if ((Cal-Title) -eq $month) { $true } } 6) "Nach Woche und Tag steht der Kalender nicht wieder im aktuellen Monat" | Out-Null
    }

    Test "Kalender: Erinnerung an einen Termin, später und OK" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Agenda-Entry([string]$like) {
            foreach ($b in $script:Main.FindAll($Scope::Descendants, (ByType $Type::Button))) {
                if ($b.Current.AutomationId -like "AgendaEvent*" -and $b.Current.Name -like $like) { return $b }
            }
            return $null
        }
        function Card([string]$title) {
            # Die Karte selbst sehen die Bedienhilfen nicht, wohl aber ihren Knopf 'OK: <Titel>'.
            foreach ($i in 0..3) {
                $c = Find-One (ById "ReminderOk$i") $script:Main
                if ($c -and (Name-Of $c) -like "*$title*") { return "$i" }
            }
            return $null
        }
        # Ein Termin zur nächsten vollen Stunde, Erinnerung zwei Stunden vorher: Sie ist sofort fällig.
        function New-Reminded([string]$title) {
            Click (Need (Find-One (ById "CalendarAdd") $script:Main) "Im Kalender fehlt 'Neuer Termin'")
            $field = Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Dialog für den neuen Termin geht nicht auf"
            Set-Value $field $title
            $choice = Need (Find-One (ById "EventReminder") $script:Main) "Im Termin-Dialog fehlt die Auswahl 'Erinnerung'"
            $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
            $item = Need (Wait-For { (Find-All (ByType $Type::ListItem)) | Where-Object { (Name-Of $_) -eq "2 Stunden vorher" } | Select-Object -First 1 } 6) "In der Auswahl 'Erinnerung' fehlt '2 Stunden vorher'"
            $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 200
            try { $choice.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse() } catch { }
            Start-Sleep -Milliseconds 300
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Termin-Dialog fehlt 'Speichern'")
            Need (Wait-For { Agenda-Entry "$title*" } 8) "Der neue Termin '$title' steht nicht unter 'Als Nächstes'" | Out-Null
        }
        function Remove-Event([string]$title) {
            $entry = Agenda-Entry "$title*"
            if (-not $entry) { return }
            Click $entry
            Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Termin '$title' lässt sich nicht öffnen" | Out-Null
            Click (Need (Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Löschen")) $script:Main } 8) "Im Termin-Dialog fehlt 'Löschen'")
            Need (Wait-For { if (-not (Agenda-Entry "$title*")) { $true } } 8) "Der gelöschte Termin '$title' steht noch im Kalender" | Out-Null
        }
        Open-Nav "calendar"
        Need (Wait-For { Find-One (ById "CalendarAdd") $script:Main } 10) "Der Kalender erscheint nicht" | Out-Null
        try {
            New-Reminded "Erinnerung Eins"
            $n = Need (Wait-For { Card "Erinnerung Eins" } 10) "Für den Termin, der gleich anfängt, kommt keine Erinnerung"
            Start-Sleep -Milliseconds 500
            Save-Shot "kalender-erinnerung.png"
            # Später: Die Karte verschwindet (und käme in fünf Minuten wieder).
            Click (Need (Find-One (ById "ReminderLater$n") $script:Main) "Auf der Erinnerung fehlt 'In 5 Minuten'")
            Need (Wait-For { if ($null -eq (Card "Erinnerung Eins")) { $true } } 8) "Nach 'In 5 Minuten' bleibt die Erinnerung stehen" | Out-Null
            # OK: erledigt.
            New-Reminded "Erinnerung Zwei"
            $n = Need (Wait-For { Card "Erinnerung Zwei" } 10) "Für den zweiten Termin kommt keine Erinnerung"
            if ($null -ne (Card "Erinnerung Eins")) { throw "Die auf später geschobene Erinnerung ist sofort wieder da" }
            Click (Need (Find-One (ById "ReminderOk$n") $script:Main) "Auf der Erinnerung fehlt 'OK'")
            Need (Wait-For { if ($null -eq (Card "Erinnerung Zwei")) { $true } } 8) "Nach 'OK' bleibt die Erinnerung stehen" | Out-Null
        }
        finally {
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
            Remove-Event "Erinnerung Eins"
            Remove-Event "Erinnerung Zwei"
        }
    }

    Test "Kalender: Teilnehmer einladen, Stand sehen, absagen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Agenda-Entry([string]$like) {
            foreach ($b in $script:Main.FindAll($Scope::Descendants, (ByType $Type::Button))) {
                if ($b.Current.AutomationId -like "AgendaEvent*" -and $b.Current.Name -like $like) { return $b }
            }
            return $null
        }
        function Primary([string]$name) { Find-One (Both (ByType $Type::Button) (ByName $name)) $script:Main }
        Open-Nav "calendar"
        Click (Need (Wait-For { Find-One (ById "CalendarAdd") $script:Main } 10) "Im Kalender fehlt 'Neuer Termin'")
        $field = Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Dialog für den neuen Termin geht nicht auf"
        try {
            Set-Value $field "Abnahme Klicktest"
            # Das Feld für Teilnehmer: Was beim Speichern noch drinsteht, wird eingeladen.
            $add = Need (Find-One (ById "EventAttendeeAdd") $script:Main) "Im Termin-Dialog fehlt das Feld für Teilnehmer"
            $edit = $add.FindFirst($Scope::Descendants, (ByType $Type::Edit))
            if (-not $edit) { $edit = $add }
            Set-Value $edit "Anna Schmidt <anna.schmidt@bau-schmidt.example>, t.weber@example.org"
            Start-Sleep -Milliseconds 300
            Click (Need (Primary "Speichern") "Im Termin-Dialog fehlt 'Speichern'")
            $entry = Need (Wait-For { Agenda-Entry "Abnahme Klicktest*" } 10) "Der Termin mit Teilnehmern steht nicht unter 'Als Nächstes'"

            # Wieder öffnen: Beide stehen drin, noch ohne Antwort, und der Knopf sagt, dass Post rausgeht.
            Click $entry
            Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "Der Termin lässt sich nicht öffnen" | Out-Null
            $state = Need (Wait-For { Find-One (ById "EventAttendeeState1") $script:Main } 6) "Im Termin stehen nicht beide Teilnehmer"
            if ((Name-Of $state) -ne "Noch keine Antwort") { throw "Der Stand des Teilnehmers heißt '$(Name-Of $state)' statt 'Noch keine Antwort'" }
            Need (Primary "Speichern und senden") "Mit Teilnehmern heißt der Knopf nicht 'Speichern und senden'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "termin-teilnehmer.png"
            # Einen entfernen, dann den anderen: Ohne Teilnehmer heißt der Knopf wieder 'Speichern'.
            Click (Need (Find-One (ById "EventAttendeeRemove1") $script:Main) "Am Teilnehmer fehlt 'Entfernen'")
            Need (Wait-For { if (-not (Find-One (ById "EventAttendeeState1") $script:Main)) { $true } } 6) "Der entfernte Teilnehmer steht noch in der Liste" | Out-Null
            Click (Need (Find-One (ById "EventAttendeeRemove0") $script:Main) "Am Teilnehmer fehlt 'Entfernen'")
            Need (Wait-For { Primary "Speichern" } 6) "Ohne Teilnehmer heißt der Knopf nicht wieder 'Speichern'" | Out-Null
            # Nicht speichern: Die Einladung bleibt, wie sie war.
            Click (Need (Primary "Abbrechen") "Im Termin-Dialog fehlt 'Abbrechen'")
            Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null

            # Löschen sagt den Teilnehmern ab.
            Click (Need (Agenda-Entry "Abnahme Klicktest*") "Der Termin ist verschwunden")
            Need (Wait-For { Find-One (ById "EventAttendeeState1") $script:Main } 8) "Nach dem Abbrechen fehlen die Teilnehmer" | Out-Null
            Click (Need (Wait-For { Primary "Löschen" } 8) "Im Termin-Dialog fehlt 'Löschen'")
            Need (Wait-For { if (-not (Agenda-Entry "Abnahme Klicktest*")) { $true } } 8) "Der gelöschte Termin steht noch im Kalender" | Out-Null
        }
        finally {
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Primary "Abbrechen"
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
        }
        # Die Einladung und die Absage liegen unter 'Gesendet' (das Demo-Postfach verschickt nicht wirklich).
        if ($app.HasExited) { throw "Mail42 ist beim Einladen abgestürzt (Exitcode $($app.ExitCode))" }
    }

    Test "Kalender: nur einen Termin einer Serie ändern und löschen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Agenda-Entries([string]$like) {
            $list = @()
            foreach ($b in $script:Main.FindAll($Scope::Descendants, (ByType $Type::Button))) {
                if ($b.Current.AutomationId -like "AgendaEvent*" -and $b.Current.Name -like $like) { $list += $b }
            }
            return , $list
        }
        function First-Entry([string]$like) { Need (Wait-For { (Agenda-Entries $like) | Select-Object -First 1 } 8) "Unter 'Als Nächstes' fehlt ein Eintrag wie '$like'" }
        function Named([string]$name) { Find-One (Both (ByType $Type::Button) (ByName $name)) $script:Main }
        function Title-Value { $f = Find-One (ById "EventTitle") $script:Main; if ($f) { $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } else { $null } }
        Open-Nav "calendar"
        Need (Wait-For { if ((Agenda-Entries "Team-Runde,*").Count -ge 2) { $true } } 10) "Unter 'Als Nächstes' steht die wöchentliche Team-Runde nicht mehrfach" | Out-Null
        Start-Sleep -Milliseconds 800
        $before = (Agenda-Entries "Team-Runde,*").Count
        try {
            # Die Serie fragt: nur dieser Termin oder alle?
            Click (First-Entry "Team-Runde,*")
            $only = Need (Wait-For { Named "Nur diesen Termin" } 8) "Bei einem Termin einer Serie kommt die Frage 'Nur diesen Termin' nicht"
            Need (Named "Ganze Serie") "In der Frage fehlt 'Ganze Serie'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "termin-serie-frage.png"
            Click $only
            Need (Wait-For { if ((Title-Value) -eq "Team-Runde") { $true } } 8) "Der einzelne Termin der Serie öffnet sich nicht" | Out-Null
            if (Find-One (ById "EventRepeat") $script:Main) { throw "Ein einzelner Termin einer Serie zeigt die Auswahl 'Wiederholung'" }
            Set-Value (Find-One (ById "EventTitle") $script:Main) "Team-Runde verlegt"
            Click (Need (Named "Speichern") "Im Termin-Dialog fehlt 'Speichern'")
            Need (Wait-For { if ((Agenda-Entries "Team-Runde verlegt,*").Count -eq 1) { $true } } 8) "Der geänderte Einzeltermin steht nicht unter 'Als Nächstes'" | Out-Null
            if ((Agenda-Entries "Team-Runde,*").Count -ne ($before - 1)) { throw "Nach dem Ändern eines Termins stehen $((Agenda-Entries 'Team-Runde,*').Count) statt $($before - 1) unveränderte Team-Runden da" }

            # Die ganze Serie lässt sich weiter öffnen, mit Wiederholung.
            Click (First-Entry "Team-Runde,*")
            Click (Need (Wait-For { Named "Ganze Serie" } 8) "Die Frage nach der Serie kommt nicht")
            Need (Wait-For { Find-One (ById "EventRepeat") $script:Main } 8) "Die ganze Serie zeigt die Auswahl 'Wiederholung' nicht" | Out-Null
            Need (Named "Serie löschen") "Bei der ganzen Serie fehlt 'Serie löschen'" | Out-Null
            Click (Need (Named "Abbrechen") "Im Termin-Dialog fehlt 'Abbrechen'")
            Need (Wait-For { if ($null -eq (Title-Value)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null

            # Den geänderten Einzeltermin löschen: Nur er verschwindet, die Serie bleibt.
            Click (First-Entry "Team-Runde verlegt,*")
            Click (Need (Wait-For { Named "Nur diesen Termin" } 8) "Beim Einzeltermin kommt die Frage nicht")
            Need (Wait-For { if ((Title-Value) -eq "Team-Runde verlegt") { $true } } 8) "Der Einzeltermin öffnet sich nicht" | Out-Null
            Click (Need (Named "Löschen") "Am Einzeltermin fehlt 'Löschen'")
            Need (Wait-For { if ((Agenda-Entries "Team-Runde verlegt,*").Count -eq 0) { $true } } 8) "Der gelöschte Einzeltermin steht noch da" | Out-Null
            if ((Agenda-Entries "Team-Runde,*").Count -ne ($before - 1)) { throw "Nach dem Löschen des Einzeltermins stimmt die Zahl der Team-Runden nicht" }

            # Einen weiteren Termin der Serie direkt streichen.
            Click (First-Entry "Team-Runde,*")
            Click (Need (Wait-For { Named "Nur diesen Termin" } 8) "Die Frage nach der Serie kommt nicht")
            Need (Wait-For { if ((Title-Value) -eq "Team-Runde") { $true } } 8) "Der einzelne Termin der Serie öffnet sich nicht" | Out-Null
            Click (Need (Named "Löschen") "Am einzelnen Termin der Serie fehlt 'Löschen'")
            Need (Wait-For { if ((Agenda-Entries "Team-Runde,*").Count -eq ($before - 2)) { $true } } 8) "Der gestrichene Termin der Serie steht noch da" | Out-Null

            # Kai 11.12.2026: 'Serie löschen' fragt, welche Tage. Abbrechen lässt alles stehen.
            Click (First-Entry "Team-Runde,*")
            Click (Need (Wait-For { Named "Ganze Serie" } 8) "Die Frage nach der Serie kommt nicht")
            Click (Need (Wait-For { Named "Serie löschen" } 8) "Bei der ganzen Serie fehlt 'Serie löschen'")
            Need (Wait-For { Find-One (ById "SeriesDay1") $script:Main } 8) "'Serie löschen' fragt nicht, welche Tage gelöscht werden sollen" | Out-Null
            Need (Find-One (ById "SeriesDayAll") $script:Main) "In der Frage fehlt 'Alle Tage'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "serie-welche-tage.png"
            Click (Need (Named "Abbrechen") "In der Frage nach den Tagen fehlt 'Abbrechen'")
            Need (Wait-For { if (-not (Find-One (ById "SeriesDay1") $script:Main)) { $true } } 6) "Die Frage nach den Tagen schließt sich nicht" | Out-Null
            if ((Agenda-Entries "Team-Runde,*").Count -ne ($before - 2)) { throw "Nach 'Abbrechen' fehlen Termine der Serie" }
        }
        finally {
            foreach ($name in @("Abbrechen")) {
                $open = Named $name
                if ($open) { Click $open; Start-Sleep -Milliseconds 600 }
            }
        }
    }

    Test "Kalender: Termine suchen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Hits { return , @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "SearchEvent*" }) }
        function Agenda-Count { return @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "AgendaEvent*" }).Count }
        Open-Nav "calendar"
        $box = Need (Wait-For { Find-One (ById "CalendarSearch") $script:Main } 10) "Im Kalender fehlt das Suchfeld"
        Need (Wait-For { if ((Agenda-Count) -ge 1) { $true } } 8) "Unter 'Als Nächstes' steht nichts" | Out-Null
        try {
            # Der Ort zählt mit: Die Wartung findet im Rathaus statt.
            Set-Value $box "rathaus"
            Need (Wait-For { (Hits) | Where-Object { $_.Current.Name -like "Wartung Brandmeldeanlage*" } | Select-Object -First 1 } 8) "Die Suche nach dem Ort findet die Wartung nicht" | Out-Null
            if ((Agenda-Count) -ne 0) { throw "Während der Suche steht 'Als Nächstes' noch da" }
            Start-Sleep -Milliseconds 300
            Save-Shot "kalender-suche.png"
            # Ein Treffer öffnet den Termin.
            Click ((Hits) | Where-Object { $_.Current.Name -like "Wartung Brandmeldeanlage*" } | Select-Object -First 1)
            Need (Wait-For { $f = Find-One (ById "EventTitle") $script:Main; if ($f -and $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "Wartung Brandmeldeanlage") { $f } } 8) "Der Treffer öffnet den Termin nicht" | Out-Null
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Termin-Dialog fehlt 'Abbrechen'")
            Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null
            # Nichts gefunden: klare Auskunft.
            Set-Value $box "gibtesnichtxyz"
            Need (Wait-For { $t = Find-One (ById "CalendarSearchCount") $script:Main; if ($t -and (Name-Of $t) -eq "Keine Treffer") { $t } } 8) "Ohne Treffer steht nicht 'Keine Treffer' da" | Out-Null
        }
        finally {
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
            # Feld leeren: 'Als Nächstes' ist wieder da.
            Set-Value $box ""
        }
        Need (Wait-For { if ((Agenda-Count) -ge 1 -and (Hits).Count -eq 0) { $true } } 8) "Nach dem Leeren des Suchfelds kommt 'Als Nächstes' nicht zurück" | Out-Null
    }

    Test "Kalender: Termin mit der Maus verschieben" {
        function Lunch { @($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "WeekEvent_*" -and $_.Current.Name -like "Mittag mit Thomas*" }) | Select-Object -First 1 }
        function Drag-By($element, [int]$dy) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            Start-Sleep -Milliseconds 200
            Write-Host "       Ziehen ab $([int]($r.Left + $r.Width / 2)),$([int]($r.Top + $r.Height / 2)) um $dy (Rechteck $([int]$r.Left),$([int]$r.Top) $([int]$r.Width)x$([int]$r.Height))"
            [M42Input]::Drag([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2), 0, $dy)
        }
        Open-Nav "calendar"
        try {
            Click (Need (Wait-For { Find-One (ById "CalendarModeWeek") $script:Main } 10) "Im Kalender fehlt 'Woche'")
            $lunch = Need (Wait-For { Lunch } 8) "In der Woche fehlt der Beispieltermin von heute"
            $before = $lunch.Current.Name
            if ($before -notlike "*12:30*") { throw "Der Beispieltermin steht nicht um 12:30: '$before'" }
            Start-Sleep -Milliseconds 700
            # Eine Stunde nach unten ziehen (46 Pixel je Stunde).
            Drag-By $lunch 46
            $later = Wait-For { $l = Lunch; if ($l -and $l.Current.Name -like "*13:30*14:30*") { $l } } 8
            if (-not $later) {
                Save-Shot "kalender-verschieben-fehler.png"
                $trace = ""
                try { $trace = (Get-Content (Join-Path $data "mail42.log") | Where-Object { $_ -like "*Termin*" } | Select-Object -Last 8) -join " | " } catch { }
                throw "Der Termin ist nach dem Ziehen nicht eine Stunde später (vorher '$before', jetzt '$((Lunch).Current.Name)'). Protokoll: $trace"
            }
            # Das Ziehen darf den Termin nicht auch noch öffnen.
            Start-Sleep -Milliseconds 700
            if (Find-One (ById "EventTitle") $script:Main) { throw "Nach dem Ziehen hat sich der Termin geöffnet" }
            Save-Shot "kalender-verschoben.png"
            # Und zurück, damit die späteren Tests ihn wieder um 12:30 finden.
            Drag-By (Lunch) -46
            Need (Wait-For { $l = Lunch; if ($l -and $l.Current.Name -eq $before) { $l } } 8) "Der Termin lässt sich nicht zurückziehen (jetzt '$((Lunch).Current.Name)')" | Out-Null
        }
        finally {
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
            $back = Find-One (ById "CalendarModeMonth") $script:Main
            if ($back) { Click $back }
        }
        Need (Wait-For { if (@($script:Main.FindAll($Scope::Descendants, (ByType $Type::Button)) | Where-Object { $_.Current.AutomationId -like "CalDay_*" }).Count -eq 42) { $true } } 8) "Zurück in den Monat geht es nicht" | Out-Null
    }

    Test "Kalender und Kontakte: Server verbinden zeigt klare Meldungen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Open-Nav "calendar"
        Click (Need (Wait-For { Find-One (ById "CalendarServers") $script:Main } 10) "Im Kalender fehlt 'Server verbinden'")
        $connect = Need (Wait-For { Find-One (ById "ServerConnect") $script:Main } 8) "Der Dialog für Server öffnet sich nicht"
        # Kai 13.12.2026: Google-Kalender auch ohne Google-Mailkonto. Ohne Adresse kommt ein Hinweis.
        Click (Need (Find-One (ById "GoogleCalendarAdd") $script:Main) "Im Dialog fehlt 'Google-Kalender hinzufügen'")
        Need (Wait-For { $t = Find-One (ById "GoogleCalendarStatus") $script:Main; if ($t -and (Name-Of $t) -like "*Google-Adresse*") { $t } } 6) "Ohne Google-Adresse kommt kein Hinweis" | Out-Null
        Save-Shot "google-kalender-ohne-konto.png"
        # Ohne Adresse: sofort ein Hinweis.
        Click $connect
        Need (Wait-For { $t = Find-One (ById "ServerStatus") $script:Main; if ($t -and (Name-Of $t) -like "*Adresse*") { $t } } 6) "Ohne Adresse kommt kein Hinweis" | Out-Null
        # Ein Server, den es nicht gibt: verständliche Meldung, nichts wird angelegt.
        Set-Value (Need (Find-One (ById "ServerAddress") $script:Main) "Das Feld für die Adresse fehlt") "http://127.0.0.1:9/"
        Set-Value (Need (Find-One (ById "ServerUser") $script:Main) "Das Feld für den Benutzernamen fehlt") "klicktest"
        Click $connect
        Need (Wait-For { $t = Find-One (ById "ServerStatus") $script:Main; if ($t -and (Name-Of $t) -like "*nicht erreichbar*") { $t } } 60) "Ein nicht erreichbarer Server gibt keine klare Meldung" | Out-Null
        Save-Shot "server-verbinden.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig")) $script:Main) "Im Server-Dialog fehlt 'Fertig'")
        Need (Wait-For { if (-not (Find-One (ById "ServerConnect") $script:Main)) { $true } } 6) "Der Server-Dialog schließt sich nicht" | Out-Null
        # Derselbe Dialog aus den Kontakten.
        Open-Nav "contacts"
        Click (Need (Wait-For { Find-One (ById "ContactServers") $script:Main } 10) "In den Kontakten fehlt 'Server'")
        Need (Wait-For { Find-One (ById "ServerConnect") $script:Main } 8) "Der Dialog für Server öffnet sich aus den Kontakten nicht" | Out-Null
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig")) $script:Main) "Im Server-Dialog fehlt 'Fertig'")
        Need (Wait-For { if (-not (Find-One (ById "ServerConnect") $script:Main)) { $true } } 6) "Der Server-Dialog schließt sich nicht" | Out-Null
    }

    Test "Mail mit Terminfrage: direkt in den Kalender eintragen" {
        function Hint-Text { $t = Find-One (ById "EventHintWhen") $script:Main; if ($t) { Name-Of $t } else { "" } }
        Open-Nav "all-inboxes"
        try {
            # Eine Mail ohne Termin zeigt keine Frage.
            $plain = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Angebot Video*berwachung Lagerhalle*" } | Select-Object -First 1 } 15) "Die Beispielmail zum Angebot steht nicht in der Liste"
            Open-Row $plain | Out-Null
            Start-Sleep -Milliseconds 800
            if (Find-One (ById "EventHintEnter") $script:Main) { throw "Eine Mail ohne Termin fragt nach dem Kalender" }
            # Die Mail zum Wartungstermin fragt: Dienstag um 7.
            $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Wartungstermin Alarmanlage*" } | Select-Object -First 1 } 15) "Die Beispielmail zum Wartungstermin steht nicht in der Liste"
            Open-Row $row | Out-Null
            $enter = Need (Wait-For { Find-One (ById "EventHintEnter") $script:Main } 10) "An der Mail mit dem Terminvorschlag fehlt 'Eintragen'"
            $asked = Hint-Text
            if ($asked -notlike "Terminanfrage: Dienstag, *07:00*08:00") { throw "Die Terminfrage zeigt '$asked'" }
            Need (Find-One (ById "EventHintAdjust") $script:Main) "An der Terminfrage fehlt 'Anpassen'" | Out-Null
            Need (Find-One (ById "EventHintDismiss") $script:Main) "An der Terminfrage fehlt 'Nein'" | Out-Null
            $question = Name-Of (Need (Find-One (ById "EventHintQuestion") $script:Main) "Die Leiste fragt nicht, ob der Termin in den Kalender soll")
            if ($question -notlike "Termin gefunden*Kalender eintragen?") { throw "Die Terminfrage lautet '$question'" }
            if ((Name-Of $enter) -ne "Ja, eintragen") { throw "Der Knopf zum Eintragen heißt '$(Name-Of $enter)'" }
            Start-Sleep -Milliseconds 400
            Save-Shot "terminfrage.png"
            # Zur Terminfrage gehört die Kontaktfrage: Der Absender steht noch nicht im Adressbuch.
            $who = Name-Of (Need (Find-One (ById "ContactHintSummary") $script:Main) "Zur Terminfrage fehlt die Frage, ob der Absender als Kontakt gespeichert werden soll")
            if ($who -notlike "Markus Becker*Logistik Becker*") { throw "Die Kontaktfrage nennt '$who'" }
            Click (Need (Find-One (ById "ContactHintSave") $script:Main) "An der Kontaktfrage fehlt 'Ja, speichern'")
            Need (Wait-For { if ((Name-Of (Find-One (ById "ContactHintQuestion") $script:Main)) -like "Als Kontakt gespeichert") { $true } } 8) "'Ja, speichern' speichert den Kontakt nicht" | Out-Null
            Click (Need (Find-One (ById "ContactHintDismiss") $script:Main) "An der gespeicherten Kontaktfrage fehlt 'Ausblenden'")
            Need (Wait-For { if (-not (Find-One (ById "ContactHintQuestion") $script:Main)) { $true } } 6) "Die Kontaktfrage lässt sich nicht ausblenden" | Out-Null
            # In den Pro-Einstellungen lässt sich die Frage abschalten: Dann bleibt die Mail ohne Leiste.
            function Set-Hints([bool]$on) {
                Open-Nav "settings"
                $pro = Need (Wait-For { Find-One (ById "SettingsProToggle") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Pro-Einstellungen'"
                $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
                $toggle = Need (Wait-For { Find-One (ById "EventHintToggle") $script:Main } 8) "In den Pro-Einstellungen fehlt der Schalter für die Terminfrage"
                $pattern = $toggle.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
                if (($pattern.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) -ne $on) { $pattern.Toggle() }
                Start-Sleep -Milliseconds 500
                $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
                Open-Nav "all-inboxes"
                $again = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Wartungstermin Alarmanlage*" } | Select-Object -First 1 } 15) "Die Beispielmail zum Wartungstermin steht nicht in der Liste"
                # Erst eine andere Mail, damit die Mail zum Termin wirklich neu geladen wird.
                Open-Row (Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "*Angebot Video*berwachung Lagerhalle*" } | Select-Object -First 1) "Die Beispielmail zum Angebot steht nicht in der Liste") | Out-Null
                Start-Sleep -Milliseconds 500
                Open-Row $again | Out-Null
            }
            try {
                Set-Hints $false
                Start-Sleep -Milliseconds 1200
                if (Find-One (ById "EventHintEnter") $script:Main) { throw "Die Terminfrage erscheint, obwohl sie in den Einstellungen abgeschaltet ist" }
            }
            finally {
                Set-Hints $true
            }
            Need (Wait-For { Find-One (ById "EventHintEnter") $script:Main } 10) "Nach dem Wiedereinschalten fehlt die Terminfrage" | Out-Null
            # Anpassen öffnet den Termin mit Titel aus dem Betreff; abbrechen ändert nichts.
            Click (Find-One (ById "EventHintAdjust") $script:Main)
            Need (Wait-For { $f = Find-One (ById "EventTitle") $script:Main; if ($f -and $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "Wartungstermin Alarmanlage") { $f } } 8) "'Anpassen' öffnet den Termin nicht mit dem Betreff als Titel" | Out-Null
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Termin-Dialog fehlt 'Abbrechen'")
            Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null
            # Eintragen: Die Leiste meldet es und bietet 'Öffnen' an.
            Click (Need (Wait-For { $b = Find-One (ById "EventHintEnter") $script:Main; if ($b -and $b.Current.IsEnabled) { $b } } 6) "'Eintragen' ist nach dem Abbrechen nicht wieder benutzbar")
            # Mit mehr als einem Kalender fragt Mail42, wohin (Kai 12.12.2026).
            if (Wait-For { Find-One (ById "CalendarChoice") $script:Main } 3) {
                Save-Shot "terminfrage-welcher-kalender.png"
                Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Eintragen")) $script:Main) "In der Kalenderwahl fehlt 'Eintragen'")
            }
            $open = Need (Wait-For { Find-One (ById "EventHintOpen") $script:Main } 8) "Nach 'Eintragen' fehlt 'Öffnen'"
            $done = Hint-Text
            if ($done -notlike "Im Kalender eingetragen: Dienstag, *07:00*08:00") { throw "Nach dem Eintragen zeigt die Leiste '$done'" }
            Start-Sleep -Milliseconds 400
            Save-Shot "terminfrage-eingetragen.png"
            # Öffnen zeigt den Termin; dort gelöscht, verschwindet auch die Leiste.
            Click $open
            Need (Wait-For { $f = Find-One (ById "EventTitle") $script:Main; if ($f -and $f.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "Wartungstermin Alarmanlage") { $f } } 8) "'Öffnen' zeigt den eingetragenen Termin nicht" | Out-Null
            Click (Need (Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Löschen")) $script:Main } 8) "Im Termin-Dialog fehlt 'Löschen'")
            Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main) -and -not (Find-One (ById "EventHintOpen") $script:Main)) { $true } } 8) "Nach dem Löschen des Termins bleibt die Leiste stehen" | Out-Null
        }
        finally {
            if (Find-One (ById "EventTitle") $script:Main) {
                $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
                if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
            }
        }
    }

    Test "Morgen-Termine: Funke ohne Nebel, Klick zeigt sie, danach ist der Hinweis weg" {
        # Nach dem Test mit der Terminfrage steht oft etwas für morgen im Kalender. Ein Ordnerwechsel prüft neu.
        Open-Nav "calendar"
        Start-Sleep -Milliseconds 600
        Open-Nav "all-inboxes"
        $hint = Wait-For { Find-One (ById "TomorrowHint") $script:Main } 8
        if (-not $hint) {
            Write-Host "        Hinweis: Im Beispielkalender steht morgen kein Termin, der Hinweis bleibt zu Recht weg."
            return
        }
        if ((Name-Of $hint) -notlike "Morgen * Termin*") { throw "Der Hinweis heißt '$(Name-Of $hint)' statt 'Morgen N Termine'" }
        Start-Sleep -Milliseconds 400
        Save-Shot "morgen-termine.png"
        Click $hint
        Need (Wait-For { Find-One (ById "TomorrowEvent0") } 6) "Ein Klick zeigt die Termine von morgen nicht" | Out-Null
        Save-Shot "morgen-termine-offen.png"
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { }
        Need (Wait-For { if (-not (Find-One (ById "TomorrowHint") $script:Main)) { $true } } 6) "Nach dem Ansehen bleibt der Hinweis stehen" | Out-Null
        # Ein anderer Ordner und zurück: gesehen ist gesehen.
        Open-Nav "all-inboxes"
        Start-Sleep -Milliseconds 800
        if (Find-One (ById "TomorrowHint") $script:Main) { throw "Der gesehene Hinweis kommt beim nächsten Öffnen wieder" }
    }

    Test "Einladung zusagen und Termin aus einer Mail machen" {
        Open-Nav "all-inboxes"
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Einladung: Baubesprechung*" } | Select-Object -First 1 } 15) "Die Beispiel-Einladung steht nicht in der Liste"
        Open-Row $row | Out-Null
        $accept = Need (Wait-For { Find-One (ById "InviteAccept") $script:Main } 10) "An der Einladung fehlt 'Zusagen'"
        $shown = Need (Find-One (ById "InviteTitle") $script:Main) "Die Einladungskarte zeigt keinen Titel"
        if ((Name-Of $shown) -ne "Baubesprechung Neubau Kita") { throw "Die Einladungskarte zeigt '$(Name-Of $shown)'" }
        Need (Find-One (ById "InviteDecline") $script:Main) "An der Einladung fehlt 'Absagen'" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "einladung.png"
        Click $accept
        Need (Wait-For { $s = Find-One (ById "InviteStatus") $script:Main; if ($s -and (Name-Of $s) -eq "Du hast zugesagt.") { $s } } 10) "Nach 'Zusagen' steht die Antwort nicht an der Mail" | Out-Null
        Click (Need (Wait-For { Find-One (ById "InviteOpenCalendar") $script:Main } 6) "Nach 'Zusagen' fehlt 'Im Kalender zeigen'")
        Need (Wait-For { Find-One (ById "CalendarTitle") $script:Main } 10) "'Im Kalender zeigen' öffnet den Kalender nicht" | Out-Null
        $found = Wait-For {
            foreach ($b in $script:Main.FindAll($Scope::Descendants, (ByType $Type::Button))) {
                if ($b.Current.AutomationId -like "AgendaEvent*" -and $b.Current.Name -like "Baubesprechung Neubau Kita*") { return $b }
            }
        } 8
        Need $found "Der zugesagte Termin steht nicht im Kalender" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "kalender-einladung.png"

        # Aus einer normalen Mail wird mit 'Termin' ein Vorschlag, der Betreff ist der Titel.
        Open-Nav "all-inboxes"
        $mail = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Wartungstermin Alarmanlage*" } | Select-Object -First 1 } 15) "Die Beispielmail 'Wartungstermin Alarmanlage' steht nicht in der Liste"
        Open-Row $mail | Out-Null
        Click (Need (Find-One (ById "ActionEvent") $script:Main) "Über der Mail fehlt der Knopf 'Termin'")
        $field = Need (Wait-For { Find-One (ById "EventTitle") $script:Main } 8) "'Termin' öffnet keinen Termin-Dialog"
        $value = $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($value -ne "Wartungstermin Alarmanlage") { throw "Der Terminvorschlag heißt '$value' statt 'Wartungstermin Alarmanlage'" }
        Start-Sleep -Milliseconds 300
        Save-Shot "termin-aus-mail.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Termin-Dialog fehlt 'Abbrechen'")
        Need (Wait-For { if (-not (Find-One (ById "EventTitle") $script:Main)) { $true } } 6) "Der Termin-Dialog schließt sich nicht" | Out-Null
    }

    Test "Kontakte: suchen, anlegen, anschreiben, löschen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Card-Name { $n = Find-One (ById "ContactName") $script:Main; if ($n) { return (Name-Of $n) } return "" }
        Open-Nav "contacts"
        Need (Wait-For { if ((Card-Name) -eq "Simone Bauer") { $true } } 10) "Das Adressbuch zeigt nicht den ersten Kontakt (Simone Bauer), sondern '$(Card-Name)'" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "kontakte.png"
        $search = Need (Find-One (ById "ContactSearch") $script:Main) "Im Adressbuch fehlt die Suche"
        Set-Value $search "weber"
        Need (Wait-For { if ((Card-Name) -eq "Thomas Weber") { $true } } 8) "Die Suche nach 'weber' findet Thomas Weber nicht" | Out-Null

        Click (Need (Find-One (ById "ContactAdd") $script:Main) "Im Adressbuch fehlt 'Neuer Kontakt'")
        $first = Need (Wait-For { Find-One (ById "ContactFirst") $script:Main } 8) "Der Dialog für den neuen Kontakt geht nicht auf"
        Set-Value $first "Klick"
        Set-Value (Need (Find-One (ById "ContactLast") $script:Main) "Im Kontakt-Dialog fehlt der Nachname") "Tester"
        Set-Value (Need (Find-One (ById "ContactEmails") $script:Main) "Im Kontakt-Dialog fehlt die E-Mail") "keine adresse"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Kontakt-Dialog fehlt 'Speichern'")
        Need (Wait-For { $s = Find-One (ById "ContactStatus") $script:Main; if ($s -and (Name-Of $s) -like "*keine E-Mail-Adresse*") { $s } } 5) "Eine falsche E-Mail-Adresse wurde nicht abgelehnt" | Out-Null
        Set-Value (Find-One (ById "ContactEmails") $script:Main) "klick@test.example"
        Click (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main)
        Need (Wait-For { if ((Card-Name) -eq "Klick Tester") { $true } } 8) "Der neue Kontakt wird nach dem Speichern nicht gezeigt" | Out-Null

        # Mail schreiben: Das Schreibfenster öffnet sich mit dem Kontakt als Empfänger.
        Click (Need (Find-One (ById "ContactWrite") $script:Main) "Am Kontakt fehlt 'Mail schreiben'")
        $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 } 10) "'Mail schreiben' öffnet kein Schreibfenster"
        Need (Find-One (ById "To") $window) "Im Schreibfenster fehlt das Feld 'An'" | Out-Null
        # Empfänger stehen als Namens-Chips da (Kai 13.12.2026), die Adresse im Namen für die Bedienhilfen.
        $chip = Need (Wait-For { Find-One (ById "ToChip0") $window } 8) "Im Feld 'An' steht der Kontakt nicht als Chip"
        $value = Name-Of $chip
        if ($value -notlike "*klick@test.example*") { throw "Im Feld 'An' steht '$value' statt des Kontakts" }
        Start-Sleep -Milliseconds 300
        Save-Shot "schreiben-empfaenger-chip.png"
        # Kai 14.12.2026 (wie am Mac): erste Rücktaste im leeren Feld markiert den Empfänger, die zweite entfernt ihn.
        # Das Feld 'An' ist ein Vorschlagsfeld; fokussieren lässt sich nur das Textfeld darin.
        $toBox = Need (Find-One (ById "To") $window) "Das Feld 'An' fehlt"
        $toEdit = Find-One (ByType $Type::Edit) $toBox
        if ($toEdit) { $toEdit.SetFocus() } else { $b = $toBox.Current.BoundingRectangle; Click-Screen ([int]($b.X + $b.Width / 2)) ([int]($b.Y + $b.Height / 2)) }
        Start-Sleep -Milliseconds 300
        [System.Windows.Forms.SendKeys]::SendWait("{BACKSPACE}")
        $marked = Need (Wait-For { $c = Find-One (ById "ToChip0") $window; if ($c -and $c.Current.HelpText -eq "markiert") { $c } } 5) "Die erste Rücktaste markiert den Empfänger nicht (oder entfernt ihn gleich)"
        Save-Shot "schreiben-empfaenger-markiert.png"
        [System.Windows.Forms.SendKeys]::SendWait("{BACKSPACE}")
        Need (Wait-For { if (-not (Find-One (ById "ToChip0") $window)) { $true } } 5) "Die zweite Rücktaste entfernt den Empfänger nicht" | Out-Null
        Close-Compose
        if (-not (Wait-For { if (Compose-Gone) { $true } } 5)) { throw "Das Schreibfenster lässt sich nicht schließen" }

        Click (Need (Find-One (ById "ContactDelete") $script:Main) "Am Kontakt fehlt 'Löschen'")
        Click (Need (Wait-For { @($script:Main.FindAll($Scope::Descendants, (Both (ByType $Type::Button) (ByName "Löschen")))) | Where-Object { $_.Current.AutomationId -ne "ContactDelete" } | Select-Object -First 1 } 6) "Die Nachfrage vor dem Löschen erscheint nicht")
        Need (Wait-For { $n = Card-Name; if ($n -ne "" -and $n -ne "Klick Tester") { $true } } 8) "Der gelöschte Kontakt wird noch gezeigt" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Adressbuch erscheint die Mailliste nicht wieder" | Out-Null
    }

    Test "KI: Mail zusammenfassen und Antwort vorschlagen" {
        function Ai-Menu([string]$entry) {
            Click (Need (Find-One (ById "AiButton") $script:Main) "Oben rechts fehlt der KI-Knopf")
            Activate (Need (Menu-Entry $entry) "Im KI-Menü fehlt '$entry'")
        }
        function Close-Ai {
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Schließen")) $script:Main) "Im KI-Fenster fehlt 'Schließen'")
            Need (Wait-For { if (-not (Find-One (ById "AiSource") $script:Main) -and -not (Find-One (ById "AiStatus") $script:Main)) { $true } } 8) "Das KI-Fenster schließt sich nicht" | Out-Null
        }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1 } 10) "Die Mail von Anna Schmidt steht nicht im Eingang"
        Open-Row $row | Out-Null

        # KI aus: klare Meldung, nichts geht raus.
        Ai-Menu "Mail zusammenfassen"
        Need (Wait-For { $s = Find-One (ById "AiStatus") $script:Main; if ($s -and (Name-Of $s) -like "*ausgeschaltet*") { $s } } 10) "Bei ausgeschalteter KI kommt keine klare Meldung" | Out-Null
        Close-Ai

        # KI ein: Das Beispielkonto zeigt, wie das Ergebnis aussieht.
        Ai-Menu "KI eingeschaltet"
        Start-Sleep -Milliseconds 800
        try {
            $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1 } 10) "Mit KI steht die Mail von Anna Schmidt nicht mehr in der Liste"
            Open-Row $row | Out-Null
            # Aufbereitete Fassung: liegt über der Mail, ein Klick auf die leise Zeile zeigt das Original und wieder zurück.
            $tidy = Need (Wait-For { $t = Find-One (ById "TidyToggle") $script:Main; if ($t -and (Name-Of $t) -like "Aufbereitet*") { $t } } 15) "Mit KI erscheint die aufbereitete Fassung nicht"
            Need (Find-One (ById "TidyText") $script:Main) "In der aufbereiteten Fassung fehlt der Text" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "mail-aufbereitet.png"
            Click $tidy
            Need (Wait-For { $t = Find-One (ById "TidyToggle") $script:Main; if ($t -and (Name-Of $t) -like "Original*") { $t } } 8) "Ein Klick auf 'Original zeigen' wechselt nicht zum Original" | Out-Null
            if (Find-One (ById "TidyText") $script:Main) { throw "Im Original steht noch die aufbereitete Fassung" }
            Click (Find-One (ById "TidyToggle") $script:Main)
            Need (Wait-For { Find-One (ById "TidyText") $script:Main } 8) "Zurück zur aufbereiteten Fassung geht nicht" | Out-Null
            Ai-Menu "Mail zusammenfassen"
            Need (Wait-For { $t = Find-One (ById "AiText") $script:Main; if ($t -and (Name-Of $t) -like "*Anna Schmidt*") { $t } } 15) "Die Zusammenfassung erscheint nicht" | Out-Null
            Need (Find-One (ById "AiSource") $script:Main) "Unter der Zusammenfassung fehlt, woher sie kommt" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "ki-zusammenfassung.png"
            Close-Ai

            Ai-Menu "Antwort vorschlagen"
            Need (Wait-For { $t = Find-One (ById "AiText") $script:Main; if ($t -and (Name-Of $t) -like "Guten Tag*") { $t } } 15) "Der Antwortvorschlag erscheint nicht" | Out-Null
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "In Antwort übernehmen")) $script:Main) "Im KI-Fenster fehlt 'In Antwort übernehmen'")
            $window = Need (Wait-For { (Compose-Windows) | Select-Object -First 1 } 10) "Mit dem Vorschlag geht kein Schreibfenster auf"
            $body = Need (Wait-For { Find-One (ById "Body") $window } 20) "Im Schreibfenster fehlt das Textfeld"
            $written = Body-Value $body
            if ($written -notlike "Guten Tag*") { throw "Der Vorschlag steht nicht im Schreibfenster: '$($written.Substring(0, [Math]::Min(60, $written.Length)))'" }
            Start-Sleep -Milliseconds 300
            Save-Shot "ki-antwort.png"
            Close-Compose

            # Antwort-Bausteine unter der Mail: erst holen, dann öffnet ein Klick die fertige Antwort.
            $other = Need ((Get-Rows) | Where-Object { (Name-Of $_) -notlike "Anna Schmidt*" } | Select-Object -First 1) "Im Eingang steht keine zweite Mail"
            Open-Row $other | Out-Null
            $row = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1) "Die Mail von Anna Schmidt steht nicht mehr in der Liste"
            Open-Row $row | Out-Null
            Click (Need (Wait-For { Find-One (ById "ReplyOptionsLoad") $script:Main } 10) "Unter der Mail fehlt 'Vorschläge holen'")
            $option = Need (Wait-For { Find-One (ById "ReplyOption0") $script:Main } 15) "Die Antwort-Bausteine erscheinen nicht"
            Need (Find-One (ById "ReplyOption2") $script:Main) "Es stehen keine drei Antwort-Bausteine da" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "antwort-bausteine.png"
            Click $option
            $written = Wait-For {
                $value = $null
                foreach ($one in (Compose-Windows)) {
                    $field = Find-One (ById "Body") $one
                    if ($field) { $value = Body-Value $field }
                }
                if ($value -like "Hallo,*das passt so*") { $value }
            } 20
            Need $written "Der Antwort-Baustein steht nicht im Schreibfenster" | Out-Null
            Close-Compose
        }
        finally {
            # Wieder aus, damit die folgenden Tests den Eingang wie gewohnt sehen.
            Ai-Menu "KI eingeschaltet"
            Start-Sleep -Milliseconds 600
        }
    }

    Test "Filter oben: eigenen Filter anlegen, er filtert die Liste, löschen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipEdit") $script:Main } 10) "Über der Liste fehlt das Plus für eigene Filter")
        $name = Need (Wait-For { Find-One (ById "ChipNewName") } 8) "Der Dialog 'Filter oben' ist nicht aufgegangen"
        Need (Find-One (ById "ChipFocusTab")) "Im Dialog 'Filter oben' fehlt der Schalter für 'Fokus'" | Out-Null
        Need (Find-One (ById "ChipOtherTab")) "Im Dialog 'Filter oben' fehlt der Schalter für 'Sonstige'" | Out-Null
        Set-Value $name "Testfilter"
        Set-Value (Need (Find-One (ById "ChipNewKeywords")) "Im Dialog fehlt das Feld für Stichwörter") "Rechnung"
        Click (Need (Find-One (ById "ChipNewAdd")) "Im Dialog fehlt 'Filter anlegen'")
        Need (Wait-For { $s = Find-One (ById "ChipEditorStatus"); if ($s -and (Name-Of $s) -like "*Testfilter*") { $true } } 8) "Der Filter wurde nicht angelegt" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "filter-oben.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig"))) "Im Dialog fehlt 'Fertig'")
        $chip = Need (Wait-For { (Find-All (ByType $Type::Button) $script:Main) | Where-Object { (Name-Of $_) -eq "Testfilter" } | Select-Object -First 1 } 10) "Der neue Filter steht nicht über der Liste"
        $before = (Get-Rows).Count
        Click $chip
        Need (Wait-For { $n = (Get-Rows).Count; if ($n -gt 0 -and $n -lt $before) { $true } } 8) "Der Filter grenzt die Liste nicht ein" | Out-Null
        foreach ($row in (Get-Rows)) { if ((Name-Of $row) -notlike "*Rechnung*") { throw "Im Filter steht eine Mail ohne 'Rechnung': $(Name-Of $row)" } }
        Save-Shot "filter-eigener.png"
        # Aufräumen: Filter wieder löschen, die Liste steht danach auf 'Alle'.
        Click (Need (Find-One (ById "ChipEdit") $script:Main) "Das Plus für eigene Filter fehlt")
        $delete = Need (Wait-For { (Find-All (ByType $Type::Button)) | Where-Object { (Name-Of $_) -like "Filter*Testfilter*löschen" } | Select-Object -First 1 } 8) "Im Dialog fehlt 'löschen' am eigenen Filter"
        Click $delete
        Start-Sleep -Milliseconds 400
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig"))) "Im Dialog fehlt 'Fertig'")
        Need (Wait-For { if (-not ((Find-All (ByType $Type::Button) $script:Main) | Where-Object { (Name-Of $_) -eq "Testfilter" })) { $true } } 8) "Der gelöschte Filter steht noch über der Liste" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge $before) { $true } } 8) "Nach dem Löschen des Filters zeigt die Liste nicht wieder alles" | Out-Null
    }

    Test "Reiter 'Angeheftet': angeheftete Mails nur dort, gelöst wieder unter 'Alle'" {
        function Right-Click($element) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 200
            [M42Input]::mouse_event(0x8, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [M42Input]::mouse_event(0x10, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 400
        }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipEverything") $script:Main } 10) "Über der Liste fehlt 'Alle'")
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 10) "Die Liste unter 'Alle' erscheint nicht" | Out-Null
        Start-Sleep -Milliseconds 400
        $before = (Get-Rows).Count
        if (Find-One (ById "ChipPinned") $script:Main) { throw "Der Reiter 'Angeheftet' steht schon da, bevor er eingeschaltet wurde" }
        Click (Need (Find-One (ById "ChipEdit") $script:Main) "Das Plus für die Filter fehlt")
        $toggle = Need (Wait-For { Find-One (ById "ChipPinnedTab") } 8) "Im Dialog 'Filter oben' fehlt der Schalter für 'Angeheftet'"
        $toggle.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Start-Sleep -Milliseconds 300
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Fertig"))) "Im Dialog fehlt 'Fertig'")
        try {
            $tab = Need (Wait-For { Find-One (ById "ChipPinned") $script:Main } 10) "Der Reiter 'Angeheftet' erscheint nicht über der Liste"
            Click (Need (Wait-For { Find-One (ById "ChipEverything") $script:Main } 6) "'Alle' fehlt")
            Need (Wait-For { $n = (Get-Rows).Count; if ($n -gt 0 -and $n -lt $before) { $true } } 8) "Unter 'Alle' stehen die angehefteten Mails noch ($((Get-Rows).Count) von $before)" | Out-Null
            Click $tab
            Need (Wait-For { $n = (Get-Rows).Count; if ($n -gt 0 -and $n -lt $before) { $true } } 8) "Der Reiter 'Angeheftet' zeigt keine Mails" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "reiter-angeheftet.png"
            Right-Click $tab
            Activate (Need (Menu-Entry "Reiter lösen") "Rechtsklick auf den Reiter bietet 'Reiter lösen' nicht an")
            Need (Wait-For { if (-not (Find-One (ById "ChipPinned") $script:Main)) { $true } } 8) "Nach 'Reiter lösen' steht der Reiter noch da" | Out-Null
        }
        finally {
            if (Find-One (ById "ChipPinned") $script:Main) {
                Click (Need (Find-One (ById "ChipEdit") $script:Main) "Das Plus für die Filter fehlt")
                $t = Wait-For { Find-One (ById "ChipPinnedTab") } 8
                if ($t) { $t.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle(); Start-Sleep -Milliseconds 300 }
                $done = Find-One (Both (ByType $Type::Button) (ByName "Fertig"))
                if ($done) { Click $done }
            }
        }
        Click (Need (Wait-For { Find-One (ById "ChipEverything") $script:Main } 6) "'Alle' fehlt")
        Need (Wait-For { if ((Get-Rows).Count -ge $before) { $true } } 8) "Nach dem Lösen stehen die angehefteten Mails nicht wieder unter 'Alle'" | Out-Null
    }

    Test "Anheften: Die Mail bleibt oben in der Liste, Lösen stellt sie zurück" {
        function Right-Click($element) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 200
            [M42Input]::mouse_event(0x8, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [M42Input]::mouse_event(0x10, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 400
        }
        function Lager-Row { Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Lager*" } | Select-Object -First 1 } 10 }
        # Markierte Mails (Fahne) gelten seit 12.12.2026 auch als angeheftet und stehen mit oben: Die Mail vom
        # Lager rückt in diesen Block, nicht zwingend auf Platz 1.
        function Lager-Index { $rows = @(Get-Rows); for ($i = 0; $i -lt $rows.Count; $i++) { if ((Name-Of $rows[$i]) -like "Lager*") { return $i } }; return -1 }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
        Start-Sleep -Milliseconds 500
        $start = Lager-Index
        if ($start -le 0) { throw "Die Mail vom Lager steht schon vor dem Anheften ganz oben (Platz $start)" }
        Right-Click (Need (Lager-Row) "Die Mail vom Lager steht nicht im Eingang")
        Activate (Need (Menu-Entry "Anheften") "Im Rechtsklick-Menü fehlt 'Anheften'")
        try {
            Need (Wait-For { $i = Lager-Index; if ($i -ge 0 -and $i -lt $start) { $true } } 8) "Nach dem Anheften rückt die Mail nicht nach oben (Platz $(Lager-Index), vorher $start)" | Out-Null
            Start-Sleep -Milliseconds 500
            Save-Shot "liste-angeheftet.png"
        }
        finally {
            $row = Lager-Row
            if ($row -and (Lager-Index) -lt $start) {
                Right-Click $row
                Activate (Need (Menu-Entry "Lösen") "Im Rechtsklick-Menü der angehefteten Mail fehlt 'Lösen'")
            }
        }
        Need (Wait-For { if ((Lager-Index) -ge $start) { $true } } 8) "Nach dem Lösen steht die Mail weiter oben (Platz $(Lager-Index), vorher $start)" | Out-Null
        Start-Sleep -Milliseconds 3000   # die Meldung unten rechts verschwindet wieder
    }

    Test "Gemeinsames Postfach: Mail übernehmen und wieder freigeben" {
        function Right-Click($element) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 200
            [M42Input]::mouse_event(0x8, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [M42Input]::mouse_event(0x10, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 400
        }
        function Chip([string]$like) {
            (Find-All (ByType $Type::Text) $script:Main) | Where-Object { (Name-Of $_) -like $like } | Select-Object -First 1
        }
        function Work([string]$entry) {
            $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Lager*" } | Select-Object -First 1 } 10) "Die Mail vom Lager steht nicht im Eingang"
            Right-Click $row
            Activate (Need (Menu-Entry "Bearbeitung") "Im Rechtsklick-Menü fehlt 'Bearbeitung'")
            Activate (Need (Menu-Entry $entry) "Unter 'Bearbeitung' fehlt '$entry'")
        }
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
        Start-Sleep -Milliseconds 500
        if (Chip "In Arbeit*") { throw "Schon vor dem Übernehmen steht 'In Arbeit' an einer Mail" }
        Work "Ich übernehme*"
        Need (Wait-For { Chip "In Arbeit*ich" } 8) "Nach dem Übernehmen steht nicht 'In Arbeit · ich' an der Mail" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "in-arbeit.png"
        Work "Erledigt"
        Need (Wait-For { Chip "Erledigt*" } 8) "Nach 'Erledigt' steht der Stand nicht an der Mail" | Out-Null
        Work "Wieder offen"
        Need (Wait-For { if (-not (Chip "Erledigt*") -and -not (Chip "In Arbeit*")) { $true } } 8) "Nach 'Wieder offen' steht der Stand noch an der Mail" | Out-Null
    }

    Test "Gemeinsames Postfach: Mail einer Kollegin zuweisen" {
        function Right-Click($element) {
            $r = $element.Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            [M42Input]::SetCursorPos([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2)) | Out-Null
            Start-Sleep -Milliseconds 200
            [M42Input]::mouse_event(0x8, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [M42Input]::mouse_event(0x10, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 400
        }
        function Chip([string]$like) {
            (Find-All (ByType $Type::Text) $script:Main) | Where-Object { (Name-Of $_) -like $like } | Select-Object -First 1
        }
        function Open-Assign {
            $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Lager*" } | Select-Object -First 1 } 10) "Die Mail vom Lager steht nicht im Eingang"
            Right-Click $row
            Activate (Need (Menu-Entry "Bearbeitung") "Im Rechtsklick-Menü fehlt 'Bearbeitung'")
            Activate (Need (Menu-Entry "Zuweisen an*") "Unter 'Bearbeitung' fehlt 'Zuweisen an'")
            return (Need (Wait-For { Find-One (ById "AssignName") $script:Main } 8) "Das Fenster zum Zuweisen erscheint nicht")
        }
        function Assign-Button { Find-One (Both (ByType $Type::Button) (ByName "Zuweisen")) $script:Main }
        Open-Nav "all-inboxes"
        $box = Open-Assign
        $go = Need (Assign-Button) "Im Fenster fehlt 'Zuweisen'"
        if ($go.Current.IsEnabled) { throw "'Zuweisen' ist ohne Namen schon anklickbar" }
        $box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue("Simone")
        Need (Wait-For { $b = Assign-Button; if ($b -and $b.Current.IsEnabled) { $true } } 5) "'Zuweisen' bleibt trotz Namen grau" | Out-Null
        Click (Assign-Button)
        Need (Wait-For { Chip "In Arbeit*Simone" } 8) "Nach dem Zuweisen steht nicht 'In Arbeit · Simone' an der Mail" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "zugewiesen.png"
        # Beim zweiten Mal steht Simone als Vorschlag im Fenster.
        Open-Assign | Out-Null
        Need (Wait-For { Find-One (Both (ByType $Type::Button) (ByName "Simone")) $script:Main } 5) "Der schon benutzte Name wird nicht vorgeschlagen" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "zuweisen-fenster.png"
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Fenster fehlt 'Abbrechen'")
        Start-Sleep -Milliseconds 500
        # Aufräumen, damit spätere Tests die Liste wie gewohnt vorfinden.
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Lager*" } | Select-Object -First 1 } 10) "Die Mail vom Lager steht nicht im Eingang"
        Right-Click $row
        Activate (Need (Menu-Entry "Bearbeitung") "Im Rechtsklick-Menü fehlt 'Bearbeitung'")
        Activate (Need (Menu-Entry "Wieder offen") "Unter 'Bearbeitung' fehlt 'Wieder offen'")
        Need (Wait-For { if (-not (Chip "In Arbeit*")) { $true } } 8) "Nach 'Wieder offen' steht der Stand noch an der Mail" | Out-Null
    }

    Test "Schmaler Kopf: 'Konto wählen' mit Kontokarten" {
        function Switch-Name { Name-Of (Need (Find-One (ById "AccountLogoToggle") $script:Main) "Im Kopf fehlt das Zeichen des Kontos") }
        function Label-Shown { $l = Find-One (ById "AccountSwitchLabel") $script:Main; if ($l -and $l.Current.BoundingRectangle.Width -gt 10) { $true } else { $false } }
        # 'Konto wählen' wird wie die Startseite mit echten Mausklicks bedient: Die App schreibt auf, wo die Karten liegen.
        function Panel-Map {
            $map = @{}
            $file = Join-Path $script:DataDir "account-panel.txt"
            try {
                if (Test-Path $file) {
                    foreach ($line in @(Get-Content $file -Encoding UTF8 -ErrorAction Stop)) {
                        $p = $line.Split(";")
                        if ($p.Count -ge 6) { $map[$p[0]] = @([int]$p[1], [int]$p[2], [int]$p[3], [int]$p[4], $p[5]) }
                    }
                }
            } catch { }
            return $map
        }
        function Panel-Open { (Panel-Map).ContainsKey("AccountPanelAdd") }
        function Panel-Click([string]$name) {
            $map = Panel-Map
            if (-not $map.ContainsKey($name)) { throw "In 'Konto wählen' fehlt '$name'" }
            $r = $map[$name]
            Click-Screen ([int](($r[0] + $r[2]) / 2)) ([int](($r[1] + $r[3]) / 2))
        }
        function Open-Panel {
            $logo = (Find-One (ById "AccountLogoToggle") $script:Main).Current.BoundingRectangle
            Click-Screen ([int]($logo.X + $logo.Width / 2)) ([int]($logo.Y + $logo.Height / 2))
        }
        Remove-Item (Join-Path $script:DataDir "account-panel.txt") -ErrorAction SilentlyContinue
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Switch-Name) -eq "Konto: Alle Konten") { $true } } 8) "Im Eingang aller Konten steht im Kopf: '$(Switch-Name)'" | Out-Null
        # Der Kopf ist ein schmaler Streifen ohne Pfeil und ohne Panik-Schalter.
        $bar = (Find-One (ById "AccountLogoToggle") $script:Main).Current.BoundingRectangle
        $top = $script:Main.Current.BoundingRectangle.Y
        if (($bar.Bottom - $top) -gt 60) { throw "Der Kopf ist kein schmaler Streifen (Unterkante des Kontozeichens bei $([int]($bar.Bottom - $top)) Pixeln)" }
        if (Find-One (ById "AccountSwitch") $script:Main) { throw "Im Kopf steht noch der Pfeil zum Kontowechsel" }
        if (Find-One (ById "ModeSwitch") $script:Main) { throw "Der Panik-Schalter steht noch im Kopf der Mailansicht" }
        if (Label-Shown) { throw "Der Kontoname steht im Kopf, obwohl 'Konto wählen' zu ist" }
        if (Panel-Open) { throw "'Konto wählen' ist offen, ohne dass es jemand geöffnet hat" }
        # Ein Klick auf das Zeichen: 'Konto wählen' fährt herunter, der Name erscheint daneben.
        Open-Panel
        Need (Wait-For { if (Panel-Open) { $true } } 8) "Ein Klick auf das Kontozeichen öffnet 'Konto wählen' nicht" | Out-Null
        $cardId = Need (@((Panel-Map).Keys | Where-Object { $_ -like "AccountPick_*" -and $_ -ne "AccountPick_all" } | Sort-Object)[0]) "In 'Konto wählen' steht keine Kontokarte"
        Need (Wait-For { if (Label-Shown) { $true } } 6) "Bei offenem 'Konto wählen' erscheint der Kontoname nicht im Kopf" | Out-Null
        Start-Sleep -Milliseconds 500
        Save-Shot "konto-waehlen.png"
        # Das Kreuz schließt es wieder.
        Panel-Click "AccountPanelClose"
        Need (Wait-For { if (-not (Panel-Open)) { $true } } 6) "'Konto wählen' lässt sich nicht schließen" | Out-Null
        if (Label-Shown) { throw "Nach dem Schließen bleibt der Kontoname im Kopf stehen" }
        # Eine Karte wählen: Der Kopf zeigt das Konto, die Liste seine Mails.
        Open-Panel
        Need (Wait-For { if ((Panel-Map).ContainsKey($cardId)) { $true } } 8) "Beim zweiten Öffnen steht keine Kontokarte da" | Out-Null
        $account = ((Panel-Map)[$cardId][4]) -replace ", gew.hlt$", ""
        Panel-Click $cardId
        Need (Wait-For { if ((Switch-Name) -eq "Konto: $account") { $true } } 8) "Nach dem Wechsel steht im Kopf: '$(Switch-Name)' statt '$account'" | Out-Null
        Need (Wait-For { if (-not (Panel-Open)) { $true } } 6) "Nach der Wahl bleibt 'Konto wählen' offen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 3) { $true } } 10) "Nach dem Kontowechsel bleibt die Mailliste leer" | Out-Null
        Start-Sleep -Milliseconds 500
        Save-Shot "kopf-schwarz.png"
        # Die gewählte Karte ist danach als gewählt gekennzeichnet.
        Open-Panel
        Need (Wait-For { $m = Panel-Map; if ($m.ContainsKey($cardId) -and $m[$cardId][4] -eq "$account, gewählt") { $true } } 8) "Die Karte des gewählten Kontos ist nicht hervorgehoben" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "konto-waehlen-gewaehlt.png"
        # Zurück zu allen Konten: über die Karte, wenn es mehrere Konten gibt, sonst über die Ordnerliste.
        if ((Panel-Map).ContainsKey("AccountPick_all")) { Panel-Click "AccountPick_all" } else { Panel-Click "AccountPanelClose"; Start-Sleep -Milliseconds 600; Open-Nav "all-inboxes" }
        Need (Wait-For { if ((Switch-Name) -eq "Konto: Alle Konten") { $true } } 8) "Zurück im Eingang aller Konten steht im Kopf: '$(Switch-Name)'" | Out-Null
        Need (Wait-For { if (-not (Panel-Open)) { $true } } 6) "'Konto wählen' bleibt am Ende offen" | Out-Null
        # Die Maus aus der Liste nehmen, damit folgende Tests nichts unter ihr vorfinden.
        $window = $script:Main.Current.BoundingRectangle
        [M42Input]::SetCursorPos([int]($window.X + 420), [int]($window.Y + 20)) | Out-Null
        # Das Haus führt zur Startseite.
        Click (Need (Find-One (ById "OverviewButton") $script:Main) "Im Kopf fehlt das Haus zur Startseite")
        Need (Wait-For { if ((Home-Positions).Count -gt 0) { $true } } 10) "Das Haus führt nicht zur Startseite" | Out-Null
        Start-Sleep -Milliseconds 600
        Save-Shot "kopf-schwarz-start.png"
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 3) { $true } } 10) "Von der Startseite zurück bleibt die Mailliste leer" | Out-Null
    }

    Test "Verschlüsselung: Schlüssel anlegen, Beispiel-Mail zeigt das Schloss" {
        Open-Nav "settings"
        $pro = Need (Wait-For { Find-One (ById "SettingsProToggle") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Pro-Einstellungen'"
        if (Find-One (ById "PgpImport") $script:Main) { throw "Normal zeigt schon die Verschlüsselung, die nur zu Pro gehört" }
        $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        $state = Need (Wait-For { Find-One (ById "PgpState0") $script:Main } 8) "Pro zeigt den Abschnitt 'Verschlüsselung' nicht"
        if ((Name-Of $state) -ne "Noch kein Schlüssel") { throw "Vor dem Anlegen steht am Konto: '$(Name-Of $state)'" }
        # Schlüssel anlegen: Danach steht der Fingerabdruck am Konto, und der Knopf kopiert den öffentlichen Schlüssel.
        Click (Need (Find-One (ById "PgpCreate0") $script:Main) "Am Konto fehlt 'Schlüssel anlegen'")
        Need (Wait-For { $s = Find-One (ById "PgpState0") $script:Main; if ($s -and (Name-Of $s) -like "Schlüssel ???? ????*") { $s } } 10) "Nach dem Anlegen steht kein Fingerabdruck am Konto" | Out-Null
        $copy = Need (Wait-For { Find-One (ById "PgpCopy0") $script:Main } 6) "Nach dem Anlegen fehlt 'Öffentlichen Schlüssel kopieren'"
        try { [System.Windows.Forms.Clipboard]::Clear() } catch { }
        Click $copy
        $key = Wait-For { $c = ""; try { $c = [System.Windows.Forms.Clipboard]::GetText() } catch { }; if ($c -like "-----BEGIN PGP PUBLIC KEY BLOCK-----*") { $c } } 6
        Need $key "In der Zwischenablage steht nicht der öffentliche Schlüssel" | Out-Null
        if ($key -like "*PRIVATE*") { throw "In der Zwischenablage steht ein geheimer Schlüssel" }
        # Schlüssel aufnehmen: Unsinn wird abgelehnt, das Fenster lässt sich schließen.
        Click (Need (Find-One (ById "PgpImport") $script:Main) "Der Knopf 'Schlüssel eines Kontakts aufnehmen' fehlt")
        $box = Need (Wait-For { Find-One (ById "PgpImportText") $script:Main } 8) "Das Fenster zum Aufnehmen erscheint nicht"
        $take = Need (Find-One (Both (ByType $Type::Button) (ByName "Aufnehmen")) $script:Main) "Im Fenster fehlt 'Aufnehmen'"
        if ($take.Current.IsEnabled) { throw "'Aufnehmen' ist ohne Text schon anklickbar" }
        Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main) "Im Fenster fehlt 'Abbrechen'")
        Need (Wait-For { if (-not (Find-One (ById "PgpImportText") $script:Main)) { $true } } 6) "Das Fenster zum Aufnehmen schließt sich nicht" | Out-Null
        # Beispiel-Mail: liegt danach im Eingang, öffnet sich von selbst und zeigt das Schloss.
        $example = Need (Find-One (ById "PgpExample") $script:Main) "Am Demo-Postfach fehlt 'Beispiel-Mail schicken'"
        Click $example
        Need (Wait-For { (Find-All (ByType $Type::Text) $script:Main) | Where-Object { (Name-Of $_) -like "Mail42 Beispiel*" } | Select-Object -First 1 } 10) "Der Schlüssel des Beispiel-Absenders steht nicht unter 'Schlüssel von Kontakten'" | Out-Null
        try { (Find-One (ById "PgpImport") $script:Main).GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView() } catch { }
        Start-Sleep -Milliseconds 500
        Save-Shot "verschluesselung-einstellungen.png"
        $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        Open-Nav "all-inboxes"
        Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "Mail42 Beispiel*" } | Select-Object -First 1 } 10) "Die Beispiel-Mail steht nicht im Eingang"
        Open-Row $row | Out-Null
        $note = Need (Wait-For { Find-One (ById "ProtectionText") $script:Main } 8) "Über der verschlüsselten Mail fehlt das Schloss"
        if ((Name-Of $note) -notlike "*verschlüsselt*Unterschrift von Mail42 Beispiel*gültig*") { throw "Am Schloss steht: '$(Name-Of $note)'" }
        Start-Sleep -Milliseconds 800
        Save-Shot "verschluesselte-mail.png"
        # Eine gewöhnliche Mail zeigt kein Schloss.
        $other = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "Lager*" } | Select-Object -First 1) "Die Mail vom Lager steht nicht im Eingang"
        Open-Row $other | Out-Null
        Need (Wait-For { if (-not (Find-One (ById "ProtectionText") $script:Main)) { $true } } 6) "Auch die gewöhnliche Mail zeigt ein Schloss" | Out-Null
        # Aufräumen: Die Beispiel-Mail wieder löschen, damit spätere Tests den Eingang wie gewohnt vorfinden.
        $row = Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "Mail42 Beispiel*" } | Select-Object -First 1) "Die Beispiel-Mail ist verschwunden"
        $name = Name-Of $row
        Open-Row $row | Out-Null
        Click (Need (Find-One (ById "ActionDelete") $script:Main) "Knopf 'Löschen' fehlt")
        Need (Wait-For { if (-not (Find-Row $name)) { $true } } 8) "Die gelöschte Beispiel-Mail steht noch in der Liste" | Out-Null
    }

    Test "Panik-Modus und seriöser Modus: Schalter in den Einstellungen" {
        $togglePattern = [System.Windows.Automation.TogglePattern]::Pattern
        function Fun-Switch { Need (Wait-For { Find-One (ById "FunModeToggle") $script:Main } 8) "In den Einstellungen fehlt der Schalter 'Panik-Modus'" }
        function Fun-On { (Fun-Switch).GetCurrentPattern($togglePattern).Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On }
        # Der Schalter steht nicht mehr im Kopf, auch nicht auf der Startseite: Dort ist jetzt Deep Thought.
        Show-Home
        if (Find-One (ById "ModeSwitch") $script:Main) { throw "Der Panik-Schalter steht noch im Kopf der Startseite" }
        Open-Nav "settings"
        if (-not (Fun-On)) { throw "Der Panik-Modus ist am Anfang nicht eingeschaltet" }
        try {
            (Fun-Switch).GetCurrentPattern($togglePattern).Toggle()
            Need (Wait-For { if (-not (Fun-On)) { $true } } 6) "Der Schalter stellt nicht auf den seriösen Modus um" | Out-Null
            Start-Sleep -Milliseconds 600
            Save-Shot "modus-serioes.png"
            # Im seriösen Modus öffnet die 42 kein Spiel.
            $state = Join-Path $script:DataDir "game-state.txt"
            Remove-Item $state -ErrorAction SilentlyContinue
            $orbit = (Need (Find-One (ById "Orbit42") $script:Main) "Die 42 in der Titelleiste ist kein Knopf").Current.BoundingRectangle
            Click-Screen ([int]($orbit.X + $orbit.Width / 2)) ([int]($orbit.Y + $orbit.Height / 2))
            Start-Sleep -Seconds 2
            if ((Test-Path $state) -or (Get-AppWindows | Where-Object { (Name-Of $_) -like "Keine Panik*" })) { throw "Im seriösen Modus öffnet die 42 das Spiel" }
        }
        finally {
            Open-Nav "settings"
            if (-not (Fun-On)) { (Fun-Switch).GetCurrentPattern($togglePattern).Toggle() }
        }
        Need (Wait-For { if (Fun-On) { $true } } 6) "Der Schalter kommt nicht zurück in den Panik-Modus" | Out-Null
        Start-Sleep -Milliseconds 3000   # die Meldung unten rechts verschwindet wieder
        Save-Shot "modus-panik.png"
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Fehler melden: Knopf in den Einstellungen, ein Feld, geht direkt raus" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Show-Home
        if ((Home-Positions).ContainsKey("bug")) { throw "Der Käfer-Knopf steht noch auf der Startseite" }
        Open-Nav "settings"
        Click (Need (Wait-For { Find-One (ById "SettingsBug") $script:Main } 10) "In den Einstellungen fehlt 'Fehler melden'")
        try {
            $text = Need (Wait-For { Find-One (ById "BugText") } 10) "'Fehler melden' zeigt kein Feld für die Beschreibung"
            $send = Need (Find-One (Both (ByType $Type::Button) (ByName "Senden"))) "Im Dialog 'Fehler melden' fehlt 'Senden'"
            if ($send.Current.IsEnabled) { throw "'Senden' geht schon ohne Beschreibung" }
            Set-Value $text "Klicktest: Liste springt nach oben"
            # Nur ohne eingebaute Adresse (eigener Bau) fragt Mail42 zusätzlich danach.
            $address = Find-One (ById "BugAddress")
            if ($address) { Set-Value $address "fehler@example.com" }
            Start-Sleep -Milliseconds 400
            Save-Shot "fehler-melden.png"
            Need (Wait-For { if ($send.Current.IsEnabled) { $true } } 4) "'Senden' bleibt mit Beschreibung gesperrt" | Out-Null
            Click $send
            Need (Wait-For { if (-not (Find-One (ById "BugText"))) { $true } } 10) "Nach 'Senden' bleibt der Dialog offen" | Out-Null
            if (Compose-Windows) { throw "'Fehler melden' öffnet ein Schreibfenster, statt direkt zu senden" }
        }
        finally {
            $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen"))
            if ($cancel -and (Find-One (ById "BugText"))) { Click $cancel }
        }
    }

    Test "Deep Thought: Vollbild-Chat öffnen, fragen, schließen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Show-Home
        Click-Home "bigthought"
        try {
            $field = Need (Wait-For { Find-One (ById "BigThoughtInput") $script:Main } 10) "Ein Klick auf Deep Thought öffnet den Chat nicht"
            Need (Find-One (ById "BigThoughtWaiting") $script:Main) "Im leeren Chat fehlt der Satz, dass Deep Thought auf die Frage wartet" | Out-Null
            Start-Sleep -Milliseconds 900
            Save-Shot "big-thought.png"
            # Eine Frage stellen: Sie steht danach im Gespräch, und es kommt eine Antwort oder ein klarer Hinweis.
            Set-Value $field "Was ist heute wichtig?"
            $send = Need (Wait-For { $b = Find-One (ById "BigThoughtSend") $script:Main; if ($b -and $b.Current.IsEnabled) { $b } } 6) "Der Knopf zum Fragen wird nach der Eingabe nicht aktiv"
            Click $send
            $mine = Need (Wait-For { Find-One (ById "BigThoughtMine0") $script:Main } 8) "Die eigene Frage steht nicht im Gespräch"
            if ((Name-Of $mine) -ne "Was ist heute wichtig?") { throw "Im Gespräch steht '$(Name-Of $mine)' statt der Frage" }
            Need (Wait-For { $e = Find-One (ById "BigThoughtError") $script:Main; $a = Find-One (ById "BigThoughtAnswer1") $script:Main; if ($e -or $a) { $true } } 40) "Auf die Frage kommt weder eine Antwort noch ein Hinweis" | Out-Null
            $error1 = Find-One (ById "BigThoughtError") $script:Main
            if ($error1) {
                Write-Host ("        Hinweis von Deep Thought: " + (Name-Of $error1))
                Need (Find-One (ById "BigThoughtSetup") $script:Main) "Beim Hinweis fehlt der Weg zu 'KI einrichten'" | Out-Null
            }
            Start-Sleep -Milliseconds 500
            Save-Shot "big-thought-frage.png"
            # Lautsprecher: schaltet das Vorlesen ein und wieder aus (bleibt für die folgenden Tests aus).
            Need (Find-One (ById "BigThoughtMic") $script:Main) "Im Chat fehlt der Mikrofon-Knopf" | Out-Null
            $voice = Need (Find-One (ById "BigThoughtVoice") $script:Main) "Im Chat fehlt der Lautsprecher-Knopf"
            if ((Name-Of $voice) -ne "Vorlesen an") { throw "Der Lautsprecher heißt '$(Name-Of $voice)', erwartet war 'Vorlesen an'" }
            Click $voice
            Need (Wait-For { $v = Find-One (ById "BigThoughtVoice") $script:Main; if ($v -and (Name-Of $v) -eq "Vorlesen aus") { $true } } 6) "Der Lautsprecher schaltet das Vorlesen nicht ein" | Out-Null
            Save-Shot "big-thought-stimme.png"
            Click (Find-One (ById "BigThoughtVoice") $script:Main)
            Need (Wait-For { $v = Find-One (ById "BigThoughtVoice") $script:Main; if ($v -and (Name-Of $v) -eq "Vorlesen an") { $true } } 6) "Der Lautsprecher schaltet das Vorlesen nicht wieder aus" | Out-Null
            # Neues Gespräch räumt auf.
            Click (Need (Find-One (ById "BigThoughtClear") $script:Main) "Im Chat fehlt 'Neues Gespräch'")
            Need (Wait-For { if (-not (Find-One (ById "BigThoughtMine0") $script:Main)) { $true } } 6) "'Neues Gespräch' leert das Gespräch nicht" | Out-Null
        }
        finally {
            $close = Find-One (ById "BigThoughtClose") $script:Main
            if ($close) { Click $close }
        }
        Need (Wait-For { if (-not (Find-One (ById "BigThoughtInput") $script:Main)) { $true } } 6) "Deep Thought lässt sich nicht schließen" | Out-Null
        if (-not (Home-Shown)) { throw "Nach dem Schließen von Deep Thought steht nicht wieder die Startseite da" }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Einstellungen: Postfach-Server für Deep Thought eintragen und wieder ausschalten" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        function Status { $s = Find-One (ById "McpStatus") $script:Main; if ($s) { Name-Of $s } else { "" } }
        Open-Nav "settings"
        $pro = Need (Wait-For { Find-One (ById "SettingsProToggle") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Pro-Einstellungen'"
        $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        try {
            $url = Need (Wait-For { Find-One (ById "McpUrl") $script:Main } 8) "In den Pro-Einstellungen fehlt die Adresse des Postfach-Servers"
            Need (Find-One (ById "McpToken") $script:Main) "In den Pro-Einstellungen fehlt der Zugangsschlüssel des Postfach-Servers" | Out-Null
            Need (Find-One (ById "VoiceToggle") $script:Main) "In den Pro-Einstellungen fehlt 'Deep Thought spricht'" | Out-Null
            Need (Find-One (ById "VoiceProvider") $script:Main) "In den Pro-Einstellungen fehlt die Auswahl der Stimme" | Out-Null
            # Eine Adresse ohne https wird nicht angenommen.
            Set-Value $url "postfach ohne adresse"
            Click (Need (Find-One (ById "McpSave") $script:Main) "Beim Postfach-Server fehlt 'Speichern'")
            Need (Wait-For { $t = Status; if ($t.Length -gt 0 -and $t -ne "Gespeichert.") { $true } } 8) "Eine ungültige Adresse wird ohne Hinweis angenommen" | Out-Null
            Set-Value $url "https://postfach.example.invalid/mcp"
            Click (Find-One (ById "McpSave") $script:Main)
            Need (Wait-For { if ((Status) -eq "Gespeichert.") { $true } } 8) "Nach dem Speichern steht dort '$(Status)' statt 'Gespeichert.'" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "einstellungen-postfach-server.png"
        }
        finally {
            $url = Find-One (ById "McpUrl") $script:Main
            if ($url) {
                Set-Value $url ""
                Click (Find-One (ById "McpSave") $script:Main)
                Wait-For { if ((Status) -eq "Postfach-Zugriff ist aus.") { $true } } 8 | Out-Null
            }
            $pro.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        }
        if ((Status) -ne "" -and (Status) -ne "Postfach-Zugriff ist aus.") { throw "Der Postfach-Zugriff ließ sich nicht wieder ausschalten ('$(Status)')" }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Bildbetrachter: Vollbild, vergrößern, nächstes Bild, schließen" {
        function Zoom-Label { $z = Find-One (ById "ImageZoomLabel") $script:Main; if ($z) { Name-Of $z } else { "" } }
        function Title { $t = Find-One (ById "ImageTitle") $script:Main; if ($t) { Name-Of $t } else { "" } }
        Open-Nav "all-inboxes"
        # Das Beispielpostfach hat keine Bilder im Anhang; die App öffnet den Betrachter auf Zuruf mit zwei Beispielbildern.
        Set-Content -Path (Join-Path $script:DataDir "test-command.txt") -Value "pictures" -Encoding ASCII
        try {
            Need (Wait-For { Find-One (ById "ImageClose") $script:Main } 10) "Der Bildbetrachter geht nicht auf" | Out-Null
            Need (Wait-For { if ((Title) -like "*1 von 2") { $true } } 6) "Über dem Bild steht '$(Title)' statt Name und '1 von 2'" | Out-Null
            if ((Zoom-Label) -notlike "100*") { throw "Das Bild beginnt mit '$(Zoom-Label)' statt 100 %" }
            Start-Sleep -Milliseconds 600
            Save-Shot "bild-vollbild.png"
            Click (Need (Find-One (ById "ImageZoomIn") $script:Main) "Im Bildbetrachter fehlt 'Vergrößern'")
            Need (Wait-For { if ((Zoom-Label) -like "150*") { $true } } 6) "'Vergrößern' ändert die Anzeige nicht (steht auf '$(Zoom-Label)')" | Out-Null
            Start-Sleep -Milliseconds 600
            Save-Shot "bild-zoom.png"
            Click (Need (Find-One (ById "ImageZoomOut") $script:Main) "Im Bildbetrachter fehlt 'Verkleinern'")
            Need (Wait-For { if ((Zoom-Label) -like "100*") { $true } } 6) "'Verkleinern' führt nicht zurück auf 100 % (steht auf '$(Zoom-Label)')" | Out-Null
            Click (Need (Find-One (ById "ImageNext") $script:Main) "Im Bildbetrachter fehlt 'Nächstes Bild'")
            Need (Wait-For { if ((Title) -like "*2 von 2") { $true } } 6) "'Nächstes Bild' zeigt nicht das zweite Bild ('$(Title)')" | Out-Null
        }
        finally {
            $close = Find-One (ById "ImageClose") $script:Main
            if ($close) { Click $close }
        }
        Need (Wait-For { if (-not (Find-One (ById "ImageClose") $script:Main)) { $true } } 6) "Der Bildbetrachter lässt sich nicht schließen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Bildbetrachter fehlt die Mailliste" | Out-Null
    }

    # Kai 15.12.2026: Word, Excel und Co. direkt in Mail42 lesen. Das Beispielpostfach hat keine solchen Anhänge,
    # die App öffnet die Ansicht auf Zuruf mit einer Beispieltabelle.
    Test "Office-Ansicht: Tabelle lesen, Leiste mit Öffnen mit und Speichern, schließen" {
        Set-Content -Path (Join-Path $script:DataDir "test-command.txt") -Value "office" -Encoding ASCII
        $window = Need (Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Wartungsplan.csv · Mail42" } | Select-Object -First 1 } 15) "Die Office-Ansicht geht nicht auf"
        try {
            Need (Wait-For { Find-One (ById "OfficeOpenWith") $window } 8) "In der Office-Ansicht fehlt 'Öffnen mit …'" | Out-Null
            Need (Find-One (ById "OfficeSave") $window) "In der Office-Ansicht fehlt 'Speichern'" | Out-Null
            $title = Need (Find-One (ById "OfficeTitle") $window) "Oben fehlt der Name der Datei"
            if ((Name-Of $title) -ne "Wartungsplan.csv") { throw "Oben steht '$(Name-Of $title)'" }
            Start-Sleep -Milliseconds 2500
            Save-Shot "office-ansicht.png"
            # Der Inhalt der Webansicht ist für die Bedienhilfe nicht sichtbar: dunkle Schrift unter der Leiste suchen.
            $bar = $title.Current.BoundingRectangle
            $area = New-Object System.Drawing.Bitmap 500, 120
            $g = [System.Drawing.Graphics]::FromImage($area)
            $g.CopyFromScreen([int]($bar.X - 20), [int]($bar.Bottom + 30), 0, 0, $area.Size)
            $darkest = 765
            for ($x = 0; $x -lt 500; $x += 2) { for ($y = 0; $y -lt 120; $y += 2) { $p = $area.GetPixel($x, $y); $v = [int]$p.R + [int]$p.G + [int]$p.B; if ($v -lt $darkest) { $darkest = $v } } }
            $g.Dispose(); $area.Dispose()
            if ($darkest -gt 300) { throw "Die Tabelle wird nicht angezeigt (dunkelster Punkt $darkest)" }
            Click (Find-One (ById "OfficeClose") $window)
            Need (Wait-For { if (-not (Get-AppWindows | Where-Object { (Name-Of $_) -eq "Wartungsplan.csv · Mail42" })) { $true } } 8) "'Schließen' schließt die Office-Ansicht nicht" | Out-Null
        }
        finally {
            Close-Window $window
        }
    }

    Test "Mailkopf: kompakt 'an dich', Adressen per Klick und per Einstellung" {
        $togglePattern = [System.Windows.Automation.TogglePattern]::Pattern
        function Head-Text([string]$id) { $e = Find-One (ById $id) $script:Main; if ($e) { Name-Of $e } else { "" } }
        function Open-Invoice {
            Open-Nav "all-inboxes"
            $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Rechnung 2026-11873*" } | Select-Object -First 1 } 10) "Die Beispiel-Mail mit der Rechnung steht nicht in der Liste"
            Open-Row $row | Out-Null
            Need (Wait-For { if ((Head-Text "ReaderRecipients") -like "*an *") { $true } } 10) "Im Kopf der Mail fehlt, an wen sie ging" | Out-Null
        }
        function Addr-Switch { Need (Wait-For { Find-One (ById "HeaderAddressesToggle") $script:Main } 8) "In den Einstellungen fehlt der Schalter 'Adressen im Mailkopf'" }
        Open-Invoice
        if ((Head-Text "ReaderRecipients") -notlike "*an dich*") { throw "Im Kopf steht '$(Head-Text "ReaderRecipients")' statt 'an dich'" }
        if ((Head-Text "ReaderDetails") -ne "") { throw "Der Mailkopf zeigt die Einzelheiten, obwohl nur Namen eingestellt sind: '$(Head-Text "ReaderDetails")'" }
        if ((Head-Text "ReaderTime") -eq "") { throw "Im Kopf der Mail fehlt die Uhrzeit" }
        Start-Sleep -Milliseconds 400
        Save-Shot "mailkopf-nur-namen.png"
        # Ein Klick auf den Absender klappt Adressen, Empfänger und Datum auf, ein zweiter klappt sie wieder ein.
        $box = (Need (Find-One (ById "ReaderSender") $script:Main) "Im Kopf der Mail fehlt der Absender").Current.BoundingRectangle
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { $d = Head-Text "ReaderDetails"; if ($d -like "*Von:*@*" -and $d -like "*An: Kai Muster*@*") { $true } } 6) "Ein Klick auf den Absender zeigt die Adressen nicht ('$(Head-Text "ReaderDetails")')" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "mailkopf-adressen.png"
        Click-Screen ([int]($box.X + $box.Width / 2)) ([int]($box.Y + $box.Height / 2))
        Need (Wait-For { if ((Head-Text "ReaderDetails") -eq "") { $true } } 6) "Ein zweiter Klick klappt die Adressen nicht wieder ein" | Out-Null
        # Die Einstellung zeigt die Adressen dauerhaft.
        Open-Nav "settings"
        try {
            (Addr-Switch).GetCurrentPattern($togglePattern).Toggle()
            Open-Invoice
            Need (Wait-For { if ((Head-Text "ReaderDetails") -like "*@*") { $true } } 6) "Mit eingeschalteter Einstellung zeigt der Mailkopf keine Adressen" | Out-Null
        }
        finally {
            Open-Nav "settings"
            $switch = Addr-Switch
            if ($switch.GetCurrentPattern($togglePattern).Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) { $switch.GetCurrentPattern($togglePattern).Toggle() }
            Start-Sleep -Milliseconds 300
        }
        Open-Invoice
        if ((Head-Text "ReaderDetails") -ne "") { throw "Nach dem Ausschalten zeigt der Mailkopf weiter Adressen" }
    }

    Test "Anhänge: alle in einen Ordner speichern" {
        Open-Nav "all-inboxes"
        $row = Need (Wait-For { (Get-Rows) | Where-Object { (Name-Of $_) -like "*Rechnung 2026-11873*" } | Select-Object -First 1 } 10) "Die Beispiel-Mail mit der Rechnung steht nicht in der Liste"
        Open-Row $row | Out-Null
        $all = Need (Wait-For { Find-One (ById "AttachmentsSaveAll") $script:Main } 10) "Neben den Anhängen fehlt der Knopf zum Speichern in einen Ordner"
        $folder = Join-Path $script:DataDir "gespeichert"
        Remove-Item $folder -Recurse -Force -ErrorAction SilentlyContinue
        Click $all
        Need (Wait-For { if (@(Get-ChildItem $folder -Filter *.pdf -ErrorAction SilentlyContinue).Count -ge 1) { $true } } 15) "Nach 'In Ordner speichern' liegt die Rechnung nicht im Ordner" | Out-Null
        $file = @(Get-ChildItem $folder -Filter *.pdf)[0]
        if ($file.Length -lt 200) { throw "Die gespeicherte Datei ist leer ($($file.Length) Bytes)" }
        Start-Sleep -Milliseconds 500
        Save-Shot "anhaenge-speichern.png"
    }

    Test "Startseite anpassen: Kachel ziehen, die anderen weichen aus" {
        function Edit-Tiles {
            $map = Home-Positions
            return , @($map.Keys | Where-Object { $_ -like "edit:?*" } | Sort-Object { $map[$_][1] }, { $map[$_][0] })
        }
        Show-Home
        try {
            Click-Home "edit"
            Need (Wait-For { if ((Edit-Tiles).Count -ge 3) { $true } } 8) "Im Anpassen-Modus melden die Kacheln ihre Plätze nicht" | Out-Null
            Start-Sleep -Milliseconds 800
            $order = Edit-Tiles
            $first = $order[0]; $second = $order[1]
            $map = Home-Positions
            $a = $map[$first]; $b = $map[$second]
            Write-Host ("        Ziehe " + $first + " auf " + $second)
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            $ax = [int](($a[0] + $a[2]) / 2); $ay = [int]($a[1] + ($a[3] - $a[1]) * 0.7)
            $bx = [int](($b[0] + $b[2]) / 2); $by = [int]($b[1] + ($b[3] - $b[1]) * 0.7)
            [M42Input]::Drag($ax, $ay, $bx - $ax, $by - $ay)
            Need (Wait-For { $now = Edit-Tiles; if ($now.Count -ge 2 -and $now[0] -ne $first) { $true } } 10) "Nach dem Ziehen steht '$first' immer noch an erster Stelle" | Out-Null
            Start-Sleep -Milliseconds 600
            Save-Shot "start-kachel-gezogen.png"
            Click-Home "reset"
            Need (Wait-For { $now = Edit-Tiles; if ($now.Count -ge 2 -and $now[0] -eq $first) { $true } } 10) "'Zurücksetzen' stellt die Reihenfolge nicht wieder her" | Out-Null
        }
        finally {
            if ((Home-Positions).ContainsKey("reset")) { Click-Home "edit"; Start-Sleep -Milliseconds 600 }
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
    }

    Test "Suche oben: 'Hier' im Ordner, 'Überall' in allen Konten, Filter 'Alle'" {
        function Newsletter { (Get-Rows) | Where-Object { (Name-Of $_) -like "Sicherheitstechnik aktuell*" } | Select-Object -First 1 }
        function Set-Search([string]$text) { (Find-One (ById "SearchBox") $script:Main).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Open-Nav "all-inboxes"
        # Kai 15.12.2026: nur noch eine Suche, oben in der schwarzen Leiste.
        if (Find-One (ById "ListSearch") $script:Main) { throw "Über der Liste steht noch ein zweites Suchfeld" }
        try {
            # 'Alle' zeigt wirklich alles, auch den Newsletter. 'Fokus' lässt ihn weg.
            Click (Need (Wait-For { Find-One (ById "ChipAll") $script:Main } 10) "Über der Liste fehlt 'Fokus'")
            Need (Wait-For { if ((Get-Rows).Count -gt 0 -and -not (Newsletter)) { $true } } 8) "Im Fokus steht der Newsletter zwischen der Post" | Out-Null
            Click (Need (Find-One (ById "ChipEverything") $script:Main) "Über der Liste fehlt der Filter 'Alle'")
            Need (Wait-For { Newsletter } 8) "'Alle' zeigt den Newsletter nicht" | Out-Null
            Need ((Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" } | Select-Object -First 1) "'Alle' zeigt die normale Post nicht" | Out-Null
            if (Find-One (ByName "Newsletter und Werbung") $script:Main) { throw "'Alle' teilt die Liste noch in Abschnitte wie 'Newsletter und Werbung'" }
            Start-Sleep -Milliseconds 400
            Save-Shot "liste-alle.png"
            # Klick ins Suchfeld oben: die Wahl 'Hier · Überall' steht schon vor dem Tippen da.
            (Need (Find-One (ById "SearchBox") $script:Main) "Oben fehlt das Suchfeld").SetFocus()
            Need (Wait-For { Find-One (ById "ScopeEverywhere") $script:Main } 5) "Beim Klick ins Suchfeld fehlt die Wahl 'Überall'" | Out-Null
            Start-Sleep -Milliseconds 300
            Save-Shot "suche-oben-leer.png"
            # 'Hier': sucht nur im offenen Ordner, die Liste bleibt im Eingang.
            Click (Need (Find-One (ById "ScopeHere") $script:Main) "Unter den Reitern fehlt 'Hier'")
            Set-Search "Wartungstermin"
            Need (Wait-For { $r = @(Get-Rows); if ($r.Count -gt 0 -and -not ($r | Where-Object { (Name-Of $_) -notlike "*Wartungstermin*" })) { $true } } 8) "Mit 'Hier' grenzt die Suche oben den Eingang nicht auf 'Wartungstermin' ein" | Out-Null
            Need (Find-One (ById "ChipAll") $script:Main) "Mit 'Hier' verlässt die Suche den Eingang" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "suche-hier.png"
            # 'Überall': dieselbe Suche in allen Konten, mit Papierkorb-Wahl und 'Mit KI suchen'.
            Click (Need (Find-One (ById "ScopeEverywhere") $script:Main) "Es fehlt 'Überall'")
            Need (Wait-For { $r = @(Get-Rows); if ($r.Count -gt 0 -and -not ($r | Where-Object { (Name-Of $_) -notlike "*Wartungstermin*" })) { $true } } 8) "Mit 'Überall' findet die Suche 'Wartungstermin' nicht" | Out-Null
            Need (Wait-For { Find-One (ById "ScopeTrash") $script:Main } 5) "Es fehlt 'Mit Papierkorb'" | Out-Null
            Click (Need (Find-One (ById "AiSearch") $script:Main) "Es fehlt 'Mit KI suchen'")
            try {
                Need (Wait-For { $h = Find-One (ById "AiSearchHit0") $script:Main; if ($h) { $h } else { $st = Find-One (ById "AiSearchStatus") $script:Main; if ($st -and (Name-Of $st) -notlike "*sucht in allen*") { $st } } } 30) "'Mit KI suchen' bringt weder Treffer noch eine Meldung" | Out-Null
                Start-Sleep -Milliseconds 400
                Save-Shot "suche-ki.png"
            }
            finally {
                $close = Find-One (Both (ByType $Type::Button) (ByName "Schließen")) $script:Main
                if ($close) { Click $close }
            }
            Need (Wait-For { if (-not (Find-One (ById "AiSearchStatus") $script:Main)) { $true } } 8) "Das Fenster 'Mit KI suchen' schließt nicht" | Out-Null
            Set-Search ""
            Need (Wait-For { if ((Get-Rows) | Where-Object { (Name-Of $_) -like "Anna Schmidt*" }) { $true } } 8) "Nach dem Leeren der Suche kommt die Liste nicht zurück" | Out-Null
        }
        finally {
            try { Set-Search "" } catch { }
            Start-Sleep -Milliseconds 600
            Open-Nav "all-inboxes"
            $focus = Wait-For { Find-One (ById "ChipAll") $script:Main } 6
            if ($focus) { Click $focus }
            Start-Sleep -Milliseconds 500
        }
    }

    Test "Trenner zwischen Liste und Mail: mit der Maus ziehen" {
        function List-Width { [int](Need (Find-One (ById "List") $script:Main) "Die Mailliste fehlt").Current.BoundingRectangle.Width }
        function Drag-Edge([int]$dx, [double]$part) {
            $r = (Find-One (ById "List") $script:Main).Current.BoundingRectangle
            [M42Input]::SetForegroundWindow([IntPtr]$script:Main.Current.NativeWindowHandle) | Out-Null
            Start-Sleep -Milliseconds 200
            # Der Trenner ist über die ganze Höhe greifbar: einmal oben, einmal weit unten anfassen.
            [M42Input]::Drag([int]($r.Left + $r.Width), [int]($r.Top + $r.Height * $part), $dx, 0)
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 3) { $true } } 10) "Die Mailliste bleibt leer" | Out-Null
        Start-Sleep -Milliseconds 500
        $before = List-Width
        Drag-Edge 90 0.15
        Need (Wait-For { if ([Math]::Abs((List-Width) - $before - 90) -le 12) { $true } } 6) "Ziehen am Trenner (oben) macht die Liste nicht breiter: $before, danach $(List-Width)" | Out-Null
        Start-Sleep -Milliseconds 300
        Save-Shot "trenner.png"
        Drag-Edge -90 0.9
        Need (Wait-For { if ([Math]::Abs((List-Width) - $before) -le 12) { $true } } 6) "Ziehen am Trenner (unten) bringt die Liste nicht zurück: $before, danach $(List-Width)" | Out-Null
    }

    Test "Kalender-Knopf links neben dem Haus öffnet den Kalender" {
        Open-Nav "all-inboxes"
        Need (Wait-For { Find-One (ById "Nav_calendar") $script:Main } 10) "In der Seitenleiste fehlt der Kalender" | Out-Null
        if (Find-One (ById "CalendarPeek") $script:Main) { throw "Neben der Suche steht noch der alte Kalender-Knopf" }
        $button = Need (Wait-For { Find-One (ById "CalendarButton") $script:Main } 10) "Neben dem Haus fehlt der Kalender-Knopf"
        $house = Need (Find-One (ById "OverviewButton") $script:Main) "Im Kopf fehlt das Haus"
        $b = $button.Current.BoundingRectangle
        $h = $house.Current.BoundingRectangle
        if ($b.Right -gt $h.X + 2 -or $h.X - $b.Right -gt 16) { throw "Der Kalender-Knopf steht nicht direkt links neben dem Haus ($([int]$b.Right) / $([int]$h.X))" }
        if ([Math]::Abs($b.Width - $h.Width) -gt 2) { throw "Kalender-Knopf und Haus sind nicht gleich groß" }
        Start-Sleep -Milliseconds 300
        Save-Shot "kalender-knopf.png"
        Click $button
        Need (Wait-For { Find-One (ById "CalendarModeWeek") $script:Main } 10) "Der Kalender-Knopf öffnet den Kalender nicht" | Out-Null
        # Im Kalender selbst und auf der Startseite (große Kalenderkachel) steht der Knopf nicht.
        Need (Wait-For { if (-not (Find-One (ById "CalendarButton") $script:Main)) { $true } } 8) "Im Kalender steht der Kalender-Knopf noch im Kopf" | Out-Null
        Open-Nav "home"
        Start-Sleep -Milliseconds 800
        if (Find-One (ById "CalendarButton") $script:Main) { throw "Auf der Startseite steht der kleine Kalender-Knopf" }
        Open-Nav "all-inboxes"
        Need (Wait-For { Find-One (ById "CalendarButton") $script:Main } 8) "Zurück in der Mailliste fehlt der Kalender-Knopf" | Out-Null
    }

    Test "Konto bearbeiten: Klick auf die Kontozeile in den Einstellungen" {
        function Set-Value($element, [string]$text) { $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
        Open-Nav "settings"
        Need (Wait-For { Find-One (ById "AccountEdit") $script:Main } 10) "Am Konto fehlt der Knopf 'Bearbeiten'" | Out-Null
        Click (Need (Wait-For { Find-One (ById "AccountRow") $script:Main } 10) "Die Kontozeile in den Einstellungen ist nicht anklickbar")
        try {
            foreach ($id in "AccountLabel", "ServerName", "ServerEmail", "ServerImapHost", "ServerImapPort", "ServerImapSecurity", "ServerUser", "ServerPassword", "ServerSmtpHost", "ServerSmtpPort", "ServerSmtpSecurity") {
                Need (Wait-For { Find-One (ById $id) $script:Main } 8) "In den Server-Einstellungen fehlt das Feld $id" | Out-Null
            }
            Start-Sleep -Milliseconds 400
            Save-Shot "server-einstellungen.png"
            # Das Beispielkonto hat keinen Server: eine Änderung am Server wird mit einer klaren Meldung abgelehnt, der Dialog bleibt offen.
            Set-Value (Need (Find-One (ById "ServerUser") $script:Main) "Das Feld für den Benutzernamen fehlt") "klicktest"
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Speichern")) $script:Main) "Im Dialog fehlt 'Speichern'")
            $error = Need (Wait-For { $e = Find-One (ById "ServerError") $script:Main; if ($e -and (Name-Of $e)) { $e } } 8) "Ohne Server speichert der Dialog, ohne etwas zu melden"
            if ((Name-Of $error) -notlike "*Server und Port*") { throw "Die Meldung lautet '$(Name-Of $error)'" }
        }
        finally {
            $cancel = Find-One (Both (ByType $Type::Button) (ByName "Abbrechen")) $script:Main
            if ($cancel) { Click $cancel; Start-Sleep -Milliseconds 600 }
        }
        Need (Wait-For { if (-not (Find-One (ById "ServerSmtpHost") $script:Main)) { $true } } 6) "Der Dialog 'Konto bearbeiten' schließt sich nicht" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 10) "Nach den Einstellungen erscheint die Mailliste nicht" | Out-Null
    }

    Test "Klick auf die 42 öffnet das Mini-Spiel" {
        $state = Join-Path $script:DataDir "game-state.txt"
        Remove-Item $state -ErrorAction SilentlyContinue
        function Game-State { if (Test-Path $state) { return @((Get-Content $state -Raw).Trim() -split ";") } return $null }
        # Ein echter Mausklick: Die 42 sitzt in der Titelleiste, dort darf der Klick nicht als Fenster-Ziehen enden.
        $orbit = (Need (Find-One (ById "Orbit42") $script:Main) "Die 42 in der Titelleiste ist kein Knopf").Current.BoundingRectangle
        Click-Screen ([int]($orbit.X + $orbit.Width / 2)) ([int]($orbit.Y + $orbit.Height / 2))
        # Die Bedienhilfen von Windows sehen das Spiel nicht; es schreibt seinen Stand mit --test-hooks selbst auf.
        Need (Wait-For { $g = Game-State; if ($g -and $g[0] -eq "Ready") { $true } } 10) "Nach dem Klick auf die 42 erscheint das Spiel nicht" | Out-Null
        Start-Sleep -Milliseconds 800
        Save-Shot "spiel-start.png"
        # Das Spiel läuft in einem eigenen Fenster, nicht über der ganzen App.
        $gameWindow = Need (Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -like "Keine Panik*" } | Select-Object -First 1 } 8) "Das Spiel hat kein eigenes Fenster"
        $gameBox = $gameWindow.Current.BoundingRectangle
        $mainBox = $script:Main.Current.BoundingRectangle
        if ($gameBox.Width -ge $mainBox.Width * 0.95) { throw "Das Spielfenster ist so breit wie das Hauptfenster ($([int]$gameBox.Width) von $([int]$mainBox.Width))" }
        [M42Input]::SetForegroundWindow([IntPtr]$gameWindow.Current.NativeWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 400
        [System.Windows.Forms.SendKeys]::SendWait(" ")
        Need (Wait-For { $g = Game-State; if ($g -and $g[0] -eq "Playing" -and [int]$g[3] -gt 20) { $true } } 8) "Die Leertaste startet das Spiel nicht" | Out-Null
        foreach ($i in 1..6) {
            [System.Windows.Forms.SendKeys]::SendWait(" ")
            Start-Sleep -Milliseconds 350
            [System.Windows.Forms.SendKeys]::SendWait("{LEFT}")
        }
        Need (Wait-For { $g = Game-State; if ($g -and [int]$g[4] -ge 3) { $true } } 6) "Im Spiel lässt sich nicht feuern" | Out-Null
        Start-Sleep -Seconds 2
        Save-Shot "spiel.png"
        if ($app.HasExited) { throw "Mail42 hat sich im Spiel beendet (Exitcode $($app.ExitCode))" }
        [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
        Need (Wait-For { $g = Game-State; if ($g -and $g[0] -eq "Closed") { $true } } 8) "Esc beendet das Spiel nicht" | Out-Null
        Need (Wait-For { if (-not (Get-AppWindows | Where-Object { (Name-Of $_) -like "Keine Panik*" })) { $true } } 8) "Das Spielfenster bleibt nach Esc offen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 10) "Nach dem Spiel ist die Mailliste nicht mehr da" | Out-Null
    }

    Test "Mails mit KI aufräumen: Vorschläge je Gruppe, aufräumen und zurücknehmen" {
        function Open-Cleanup {
            Click (Need (Find-One (ById "AiButton") $script:Main) "Oben rechts fehlt der KI-Knopf")
            Activate (Need (Menu-Entry "Mails mit KI aufr*umen*") "Im KI-Menü fehlt 'Mails mit KI aufräumen'")
            Need (Wait-For { Find-One (ById "CleanupAsk") $script:Main } 10) "Das Fenster zum Aufräumen erscheint nicht" | Out-Null
        }
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 3) { $true } } 15) "Die Mailliste erscheint nicht" | Out-Null
        $before = (Get-Rows).Count
        Open-Cleanup
        try {
            Need (Find-One (ById "CleanupWish") $script:Main) "Im Fenster fehlt das Feld 'Eigener Wunsch'" | Out-Null
            Click (Find-One (ById "CleanupAsk") $script:Main)
            Need (Wait-For { Find-One (ById "CleanupGroup0") $script:Main } 30) "Zum Aufräumen kommt kein Vorschlag: $(Name-Of (Find-One (ById 'CleanupStatus') $script:Main))" | Out-Null
            Need (Find-One (ById "CleanupAction0") $script:Main) "Am Vorschlag fehlt die Auswahl, was geschehen soll" | Out-Null
            Start-Sleep -Milliseconds 400
            Save-Shot "aufraeumen.png"
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Aufräumen")) $script:Main) "Im Fenster fehlt 'Aufräumen'")
            Need (Wait-For { if (-not (Find-One (ById "CleanupAsk") $script:Main)) { $true } } 10) "Nach 'Aufräumen' bleibt das Fenster offen" | Out-Null
            Need (Wait-For { if ((Get-Rows).Count -lt $before) { $true } } 12) "Nach dem Aufräumen liegen noch gleich viele Mails im Eingang ($before)" | Out-Null
            # Das letzte Aufräumen lässt sich im selben Fenster zurücknehmen.
            Open-Cleanup
            Click (Need (Wait-For { Find-One (ById "CleanupUndo") $script:Main } 8) "Im Fenster fehlt 'Rückgängig' für das letzte Aufräumen")
            Need (Wait-For { if ((Name-Of (Find-One (ById "CleanupStatus") $script:Main)) -ne "") { $true } } 30) "'Rückgängig' meldet nichts" | Out-Null
            Click (Need (Find-One (Both (ByType $Type::Button) (ByName "Schließen")) $script:Main) "Im Fenster fehlt 'Schließen'")
            Need (Wait-For { if ((Get-Rows).Count -ge $before) { $true } } 15) "Nach 'Rückgängig' fehlen Mails im Eingang (vorher $before, jetzt $((Get-Rows).Count))" | Out-Null
        }
        finally {
            $close = Find-One (Both (ByType $Type::Button) (ByName "Schließen")) $script:Main
            if ($close -and (Find-One (ById "CleanupAsk") $script:Main)) { Click $close }
        }
    }

    Test "Anhänge ablegen: 'Wo sollen Anhänge hin?', Ordner auf dem PC, alte Anhänge ablegen" {
        Open-Nav "settings"
        $section = Wait-For { Find-One (ById "Section_Anhänge ablegen") $script:Main } 10
        if ($section -and -not (Find-One (ById "FilingEnabled") $script:Main)) { Click $section }
        $switch = Need (Wait-For { Find-One (ById "FilingEnabled") $script:Main } 10) "In den Einstellungen fehlt der Schalter 'Automatisch ablegen'"
        $switch.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
        $folder = Need (Wait-For { Find-One (ById "FilingWhere_folder") $script:Main } 8) "Beim Einschalten ohne Ziel kommt die Frage 'Wo sollen Anhänge hin?' nicht"
        foreach ($id in "FilingWhere_drive", "FilingWhere_cloud") { Need (Find-One (ById $id) $script:Main) "In der Frage fehlt die Wahl $id" | Out-Null }
        Start-Sleep -Milliseconds 400
        Save-Shot "ablage-wohin.png"
        Click $folder
        Need (Wait-For { Find-One (ById "FilingLocalOn") $script:Main } 10) "Nach 'Ordner auf dem PC' ist kein Ordner eingetragen" | Out-Null
        $on = (Find-One (ById "FilingEnabled") $script:Main).GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState
        if ($on -ne [System.Windows.Automation.ToggleState]::On) { throw "Nach der Wahl des Ordners ist 'Automatisch ablegen' nicht an" }
        Click (Need (Find-One (ById "FilingRange0") $script:Main) "Bei 'Alte Anhänge ablegen' fehlt 'Alles'")
        Click (Need (Wait-For { Find-One (ById "FilingScanStart") $script:Main } 5) "Bei 'Alte Anhänge ablegen' fehlt 'Durchsehen'")
        $summary = Wait-For { Find-One (ById "FilingPlanSummary") $script:Main } 30
        if ($summary) {
            Start-Sleep -Milliseconds 400
            Save-Shot "ablage-vorschau.png"
            Click (Need (Find-One (ById "FilingScanApply") $script:Main) "In der Vorschau fehlt 'Ablegen'")
        } else {
            Write-Host "  Hinweis: Durchsehen fand nichts Neues (die Hintergrund-Ablage war schneller)."
            $ok = Find-One (ById "FilingScanOk") $script:Main
            if ($ok) { Click $ok }
        }
        $row = Need (Wait-For { (Find-All (ByType $Type::Button) $script:Main) | Where-Object { $_.Current.AutomationId -like "Filed*" -and $_.Current.AutomationId -notlike "FiledBadge*" } | Select-Object -First 1 } 30) "Nach dem Ablegen steht nichts unter 'Zuletzt abgelegt'"
        $files = @(Get-ChildItem -Recurse -File (Join-Path $script:DataDir "ablage-beispiel") -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) { throw "Im gewählten Ordner liegt nach dem Ablegen keine Datei" }
        Write-Host "  Abgelegt: $(($files | ForEach-Object { $_.FullName.Substring((Join-Path $script:DataDir 'ablage-beispiel').Length + 1) }) -join ', ')"
        Click $row
        Need (Wait-For { (Find-All (ByType $Type::Button) $script:Main) | Where-Object { $_.Current.AutomationId -like "FiledUndo*" } | Select-Object -First 1 } 6) "Ein Klick auf die abgelegte Datei zeigt 'Rückgängig' nicht" | Out-Null
        Start-Sleep -Milliseconds 400
        Save-Shot "ablage-einstellungen.png"
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 10) "Nach den Einstellungen erscheint die Mailliste nicht" | Out-Null
    }

    Test "Die App läuft danach noch" {
        if ($app.HasExited) { throw "Mail42 hat sich während der Tests beendet (Exitcode $($app.ExitCode))" }
        Open-Row (Get-Rows)[0] | Out-Null
    }

    # Genau der Weg eines Menschen am Morgen: App frisch starten, sie zeigt die Startseite,
    # und der erste Klick geht auf eine Kachel.
    Test "Frisch gestartet: erster Klick auf eine Kachel" {
        if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
        Start-Sleep -Seconds 2
        Remove-Item (Join-Path $data "home-positions.txt") -ErrorAction SilentlyContinue
        $fresh = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--no-intro", "--maximized", "--theme=light", "--test-hooks" -PassThru
        $script:AppPid = $fresh.Id
        $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
        Need $script:Main "Das Hauptfenster erscheint nach dem Neustart nicht" | Out-Null
        Need (Wait-For { if (Home-Shown) { $true } } 20) "Nach dem Start erscheint die Startseite nicht" | Out-Null
        Start-Sleep -Seconds 3
        Click-Home (Home-Tiles)[0]
        Start-Sleep -Seconds 2
        if ($fresh.HasExited) { throw "Mail42 ist beim ersten Klick auf eine Kachel abgestürzt (Exitcode $($fresh.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel bleibt die Startseite stehen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf die Kachel erscheint die Mailliste nicht" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
    }

    # Das Intro bleibt stehen, bis jemand den Start-Knopf drückt.
    Test "Intro wartet auf den Start-Knopf" {
        Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Seconds 2
        Remove-Item (Join-Path $data "home-positions.txt") -ErrorAction SilentlyContinue
        # Mit --animations läuft die Animation auch auf dem Testrechner, der sonst keine zeigt. Ein Fehler darin
        # ließ das Intro bei Menschen einmal hängen, während dieser Test grün war.
        Remove-Item (Join-Path $data "intro-state.txt") -ErrorAction SilentlyContinue
        $withIntro = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--maximized", "--theme=light", "--test-hooks", "--animations" -PassThru
        $script:AppPid = $withIntro.Id
        $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
        Need $script:Main "Das Hauptfenster erscheint nicht" | Out-Null
        $start = Need (Wait-For { Find-One (ById "IntroStart") $script:Main } 20) "Im Intro fehlt der Start-Knopf"
        $introState = Wait-For { $f = Join-Path $data "intro-state.txt"; if (Test-Path $f) { (Get-Content $f -Raw).Trim() } } 10
        if ($introState -ne "animated") { throw "Die Animation des Intros läuft nicht (Stand: $introState)" }
        Start-Sleep -Seconds 3
        Save-Shot "intro-animation.png"
        # Lange genug warten, dass die Animation durch ist: Das Intro muss dann immer noch stehen.
        Start-Sleep -Seconds 7
        Need (Find-One (ById "IntroStart") $script:Main) "Das Intro ist von selbst verschwunden" | Out-Null
        Save-Shot "intro-start.png"
        # Der Start-Knopf muss wirklich zu sehen sein: In seiner Fläche steht helle Schrift.
        $box = $start.Current.BoundingRectangle
        $strip = New-Object System.Drawing.Bitmap ([int]$box.Width), ([int]$box.Height)
        $graphics = [System.Drawing.Graphics]::FromImage($strip)
        $graphics.CopyFromScreen([int]$box.X, [int]$box.Y, 0, 0, $strip.Size)
        $brightest = 0
        for ($x = 0; $x -lt $strip.Width; $x += 2) { for ($y = 0; $y -lt $strip.Height; $y += 2) { $p = $strip.GetPixel($x, $y); $v = [int]$p.R + [int]$p.G + [int]$p.B; if ($v -gt $brightest) { $brightest = $v } } }
        $graphics.Dispose(); $strip.Dispose()
        if ($brightest -lt 520) { throw "Der Start-Knopf des Intros ist nicht zu sehen (hellster Punkt $brightest von 765)" }
        if ((Name-Of $start) -ne "Mail42 starten") { throw "Der Start-Knopf heißt '$(Name-Of $start)'" }
        # Kai 14.12.2026: Unter dem Start-Knopf die Wahl Panik oder Performance. Panik lässt den Start-Knopf stehen.
        Need (Find-One (ById "ModePerformance") $script:Main) "Unter dem Start-Knopf fehlt 'Performance'" | Out-Null
        Click (Need (Find-One (ById "ModePanic") $script:Main) "Unter dem Start-Knopf fehlt 'Normal'")
        Start-Sleep -Milliseconds 700
        Need (Find-One (ById "IntroStart") $script:Main) "Nach 'Panikmodus' ist der Start-Knopf weg" | Out-Null
        Click $start
        # Erst steht kurz 'Keine Panik' auf dem Knopf, dann zerfällt er in Pixelstaub, dann kommt immer die Startseite.
        Start-Sleep -Milliseconds 250
        Save-Shot "intro-keine-panik.png"
        Start-Sleep -Milliseconds 500
        Save-Shot "intro-pixelstaub.png"
        Need (Wait-For { if (-not (Find-One (ById "IntroStart") $script:Main)) { $true } } 8) "Der Start-Knopf beendet das Intro nicht" | Out-Null
        Need (Wait-For { if (Home-Shown) { $true } } 20) "Nach dem Start-Knopf erscheint die Startseite nicht" | Out-Null
        if ($withIntro.HasExited) { throw "Mail42 hat sich nach dem Intro beendet" }
        Start-Sleep -Milliseconds 1800
        Save-Shot "intro-danach.png"
        # Deep Thought mit Animationen: Der ganze Bildschirm zerfällt in Pixel, dahinter erscheint der Chat mit dem Nebel.
        Click-Home "bigthought"
        Start-Sleep -Milliseconds 450
        Save-Shot "big-thought-zerfall.png"
        Need (Wait-For { Find-One (ById "BigThoughtInput") $script:Main } 10) "Mit Animationen öffnet der Klick auf Deep Thought den Chat nicht" | Out-Null
        Start-Sleep -Milliseconds 1800
        if ($withIntro.HasExited) { throw "Mail42 ist beim Zerfallen in Pixel abgestürzt (Exitcode $($withIntro.ExitCode))" }
        Save-Shot "big-thought-nebel.png"
        Click (Need (Find-One (ById "BigThoughtClose") $script:Main) "Im Chat fehlt 'Zurück'")
        Need (Wait-For { if (-not (Find-One (ById "BigThoughtInput") $script:Main)) { $true } } 6) "Deep Thought lässt sich mit Animationen nicht schließen" | Out-Null
        # Mit Animationen löst sich der angeklickte Schnellzugriff erst in Pixelstaub auf, dann wird gewechselt.
        # Das Foto fällt mitten in den Staub.
        Show-Home
        Start-Sleep -Seconds 1
        Click-Home "mails"
        Start-Sleep -Milliseconds 150
        Save-Shot "start-pixelstaub.png"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Pixelstaub bleibt die Startseite stehen" | Out-Null
        if ($withIntro.HasExited) { throw "Mail42 ist beim Auflösen in Pixelstaub abgestürzt (Exitcode $($withIntro.ExitCode))" }
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Pixelstaub erscheint die Mailliste nicht" | Out-Null
        # Eine Mail löschen, mit Animationen: Die Zeile zerfällt zu Pixelstaub und ist danach weg.
        $rowsBefore = (Get-Rows).Count
        Open-Row (Get-Rows)[1] | Out-Null
        Click (Need (Wait-For { Find-One (ById "ActionDelete") $script:Main } 8) "Knopf 'Löschen' fehlt")
        Start-Sleep -Milliseconds 180
        Save-Shot "liste-pixelstaub.png"
        Need (Wait-For { if ((Get-Rows).Count -eq $rowsBefore - 1) { $true } } 10) "Nach dem Löschen mit Pixelstaub stehen $((Get-Rows).Count) statt $($rowsBefore - 1) Mails in der Liste" | Out-Null
        if ($withIntro.HasExited) { throw "Mail42 ist beim Löschen mit Pixelstaub abgestürzt (Exitcode $($withIntro.ExitCode))" }
        Start-Sleep -Milliseconds 700
        Save-Shot "liste-nach-loeschen.png"
        # So wie ein Mensch: nach dem Intro, mit Animationen, ein echter Mausklick auf die 42.
        Start-Sleep -Seconds 2
        $gameState = Join-Path $data "game-state.txt"
        Remove-Item $gameState -ErrorAction SilentlyContinue
        $orbit = (Need (Find-One (ById "Orbit42") $script:Main) "Die 42 in der Titelleiste ist kein Knopf").Current.BoundingRectangle
        Click-Screen ([int]($orbit.X + $orbit.Width / 2)) ([int]($orbit.Y + $orbit.Height / 2))
        Need (Wait-For { if (Test-Path $gameState) { $true } } 10) "Nach dem Intro öffnet der Klick auf die 42 das Spiel nicht" | Out-Null
        Need (Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -like "Keine Panik*" } | Select-Object -First 1 } 8) "Das Spiel hat kein eigenes Fenster" | Out-Null
        Start-Sleep -Milliseconds 800
        Save-Shot "spiel-fenster.png"
    }

    # Kai 14.12.2026: 'Performance-Modus' im Startbild schaltet still auf schlicht und zeigt gleich die Startseite.
    Test "Startbild: Performance-Modus wählen" {
        Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue | Stop-Process -Force
        Get-AppWindows | Where-Object { (Name-Of $_) -like "Keine Panik*" } | ForEach-Object { Close-Window $_ }
        Start-Sleep -Seconds 2
        $again = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--maximized", "--theme=light", "--test-hooks", "--animations" -PassThru
        $script:AppPid = $again.Id
        $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
        Need $script:Main "Das Hauptfenster erscheint nicht" | Out-Null
        Need (Wait-For { Find-One (ById "IntroStart") $script:Main } 20) "Im Intro fehlt der Start-Knopf" | Out-Null
        Start-Sleep -Seconds 7
        Save-Shot "startbild-moduswahl.png"
        Click (Need (Find-One (ById "ModePerformance") $script:Main) "Unter dem Start-Knopf fehlt 'Performance'")
        Start-Sleep -Milliseconds 450
        Save-Shot "startbild-performance-staub.png"
        Need (Wait-For { if (-not (Find-One (ById "IntroStart") $script:Main)) { $true } } 8) "'Performance-Modus' beendet das Startbild nicht" | Out-Null
        Need (Wait-For { if (Home-Shown) { $true } } 20) "Nach 'Performance-Modus' erscheint die Startseite nicht" | Out-Null
        if ($again.HasExited) { throw "Mail42 hat sich nach 'Performance-Modus' beendet" }
        Start-Sleep -Milliseconds 800
        Save-Shot "startbild-performance-danach.png"
        Open-Nav "settings"
        $fun = Need (Wait-For { Find-One (ById "FunModeToggle") $script:Main } 8) "In den Einstellungen fehlt der Schalter 'Panik-Modus'"
        if ($fun.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::Off) { throw "Nach 'Performance-Modus' steht der Panik-Modus noch an" }
    }
}
catch {
    Write-Host "FEHLER  Start: $_"
    Write-Host "::warning::Klicktest konnte nicht starten. $_"
    $script:Failed += "Start"
    Save-Shot "klicktest-fehler-start.png"
}
finally {
    Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue | Stop-Process -Force
    if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
    Start-Sleep -Seconds 1
    $log = Join-Path $data "mail42.log"
    if (Test-Path $log) { Write-Host "Protokoll der App:"; Get-Content $log -Tail 40 }
}

if ($script:Failed.Count -gt 0) {
    Write-Host ("{0} von {1} Klicktests fehlgeschlagen: {2}" -f $script:Failed.Count, $script:Number, ($script:Failed -join ", "))
    exit 1
}
Write-Host "Alle $($script:Number) Klicktests bestanden."
exit 0
