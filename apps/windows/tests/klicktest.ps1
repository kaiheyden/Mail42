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
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        Thread.Sleep(600); // der Zeiger ruht kurz auf dem Ziel, wie bei einem Menschen
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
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

# Einen Eintrag der Seitenleiste öffnen, zum Beispiel "home" (Start) oder "all-inboxes" (Eingang).
function Open-Nav([string]$key) {
    $item = Need (Wait-For { Find-One (ById ("Nav_" + $key)) $script:Main } 10) "Der Eintrag $key fehlt in der Seitenleiste"
    try { $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); return } catch { }
    $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
}

# Wahr, wenn die (dunkle) Startseite das Fenster füllt.
function Home-Shown {
    $bitmap = New-Object System.Drawing.Bitmap 1, 1
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen(300, 600, 0, 0, (New-Object System.Drawing.Size 1, 1))
    $pixel = $bitmap.GetPixel(0, 0)
    $graphics.Dispose(); $bitmap.Dispose()
    return (([int]$pixel.R + [int]$pixel.G + [int]$pixel.B) -lt 150)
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

function Compose-Windows {
    $found = @()
    foreach ($window in (Get-AppWindows)) {
        if (Find-One (ById "SendButton") $window) { $found += $window }
    }
    return , $found
}

function Close-Compose {
    foreach ($window in (Compose-Windows)) { Close-Window $window }
    $gone = Wait-For { if ((Compose-Windows).Count -eq 0) { $true } } 4
    if (-not $gone) {
        # Die Nachfrage 'Als Entwurf speichern?' beantworten.
        $discard = Find-One (Both (ByType $Type::Button) (ByName "Verwerfen"))
        if ($discard) { Click $discard }
        Wait-For { if ((Compose-Windows).Count -eq 0) { $true } } 4 | Out-Null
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
$app = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--no-intro", "--maximized", "--view=inbox", "--theme=light" -PassThru
$script:AppPid = $app.Id

try {
    $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
    if (-not $script:Main) { throw "Das Hauptfenster von Mail42 ist nicht erschienen" }
    $ready = Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 30
    if (-not $ready) { throw "Die Liste mit den Beispiel-Mails ist nicht erschienen" }
    Write-Host "Mails in der Liste:"
    foreach ($row in (Get-Rows)) { Write-Host ("  " + (Name-Of $row)) }

    Test "Mail öffnen" {
        $rows = Get-Rows
        Open-Row $rows[1] | Out-Null
        Open-Row $rows[0] | Out-Null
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
            if ((Compose-Windows).Count -gt 0) { throw "Das Schreibfenster lässt sich nicht schließen" }
        }
    }

    Test "Löschen und zurückholen" {
        $row = (Get-Rows)[0]
        $name = Name-Of $row
        Open-Row $row | Out-Null
        Click (Need (Find-One (ById "ActionDelete") $script:Main) "Knopf 'Löschen' fehlt")
        Need (Wait-For { if (-not (Find-Row $name)) { $true } }) "Die gelöschte Mail steht noch in der Liste" | Out-Null
        Click (Need (Find-One (ById "ToastUndo") $script:Main) "Knopf 'Rückgängig' fehlt")
        Need (Wait-For { Find-Row $name }) "'Rückgängig' hat die Mail nicht zurückgeholt" | Out-Null
    }

    Test "In einen Ordner verschieben" {
        $row = (Get-Rows)[2]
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
        Click $attachment
        $viewer = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -like "*.pdf · Mail42" } | Select-Object -First 1 } 20
        Need $viewer "Der PDF-Betrachter ist nicht aufgegangen" | Out-Null
        Close-Window $viewer
    }

    # Die Startseite wird mit echten Mausklicks bedient, an festen Stellen des maximierten Fensters
    # (1920 x 1080). Ob sie zu sehen ist, zeigt die Farbe: Die Startseite ist dunkel, alles andere
    # in diesem Test hell. Ändert sich die Anordnung der Startseite, müssen die Stellen hier mit.
    Test "Von der Startseite in die Mailansicht und zurück" {
        Show-Home
        Click-Screen 1268 151   # Knopf "Zu den Mails"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf den Knopf zu den Mails bleibt die Startseite stehen" | Out-Null
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf den Knopf zu den Mails abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf den Knopf zu den Mails erscheint die Mailliste nicht" | Out-Null
        # Zurück zur Startseite und von dort in die Einstellungen.
        Show-Home
        Click-Screen 1469 151   # Knopf "Einstellungen"
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf Einstellungen bleibt die Startseite stehen" | Out-Null
        if ($app.HasExited) { throw "Mail42 ist beim Öffnen der Einstellungen von der Startseite abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { Find-One (ByName "Darstellung") $script:Main }) "Die Einstellungen erscheinen nicht" | Out-Null
    }

    Test "Kachel auf der Startseite öffnet ihre Mails" {
        Show-Home
        Click-Screen 1190 450   # Kachel "Posteingang"
        Start-Sleep -Seconds 2
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf die Kachel abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel bleibt die Startseite stehen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf die Kachel erscheint die Mailliste nicht" | Out-Null
        # Dasselbe mit der großen Kachel, damit der Wechsel hin und zurück sicher sitzt.
        Show-Home
        Click-Screen 760 350    # Kachel "Wichtig"
        Start-Sleep -Seconds 2
        if ($app.HasExited) { throw "Mail42 ist beim Klick auf die Kachel Wichtig abgestürzt (Exitcode $($app.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel Wichtig bleibt die Startseite stehen" | Out-Null
        Open-Nav "all-inboxes"
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Die Mailliste erscheint nicht wieder" | Out-Null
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
        $fresh = Start-Process -FilePath $Exe -ArgumentList "--data-dir=$data", "--demo", "--no-intro", "--maximized", "--theme=light" -PassThru
        $script:AppPid = $fresh.Id
        $script:Main = Wait-For { Get-AppWindows | Where-Object { (Name-Of $_) -eq "Mail42" } | Select-Object -First 1 } 30
        Need $script:Main "Das Hauptfenster erscheint nach dem Neustart nicht" | Out-Null
        Need (Wait-For { if (Home-Shown) { $true } } 20) "Nach dem Start erscheint die Startseite nicht" | Out-Null
        Start-Sleep -Seconds 3
        Click-Screen 1190 450   # Kachel "Posteingang"
        Start-Sleep -Seconds 2
        if ($fresh.HasExited) { throw "Mail42 ist beim ersten Klick auf eine Kachel abgestürzt (Exitcode $($fresh.ExitCode))" }
        Need (Wait-For { if (-not (Home-Shown)) { $true } } 8) "Nach dem Klick auf die Kachel bleibt die Startseite stehen" | Out-Null
        Need (Wait-For { if ((Get-Rows).Count -ge 5) { $true } } 15) "Nach dem Klick auf die Kachel erscheint die Mailliste nicht" | Out-Null
        Open-Row (Get-Rows)[0] | Out-Null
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
