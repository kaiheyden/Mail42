; Installationsprogramm für Mail42 (Inno Setup). Ergebnis: eine einzige Datei Mail42-Setup.exe.
; Installiert ohne Administratorrechte in das Benutzerprofil. Mails und Einstellungen liegen
; getrennt davon in %LOCALAPPDATA%\Mail42 und bleiben bei Update und Deinstallation erhalten.
;
; Aufruf: ISCC /DSourceDir=<Ordner mit Mail42.exe> /DAppVersion=0.1.0 /O<Zielordner> Mail42.iss

#ifndef SourceDir
  #define SourceDir "..\..\..\publish\Mail42"
#endif
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

[Setup]
AppId={{6B3F2C5E-42A4-4D42-9A42-4D61696C3432}
AppName=Mail42
AppVersion={#AppVersion}
AppPublisher=Mail42
DefaultDirName={localappdata}\Programs\Mail42
DefaultGroupName=Mail42
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Mail42-Setup
SetupIconFile=..\Mail42.App\Assets\Mail42.ico
UninstallDisplayIcon={app}\Mail42.exe
UninstallDisplayName=Mail42
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "german"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "desktopicon"; Description: "Symbol auf dem Desktop anlegen"; GroupDescription: "Zusätzlich:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[InstallDelete]
; Reste einer älteren Version entfernen, damit keine veralteten Dateien liegen bleiben.
Type: filesandordirs; Name: "{app}\*"

[Icons]
Name: "{autoprograms}\Mail42"; Filename: "{app}\Mail42.exe"
Name: "{autodesktop}\Mail42"; Filename: "{app}\Mail42.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Mail42.exe"; Description: "Mail42 jetzt starten"; Flags: nowait postinstall skipifsilent
; Nach einem Update aus Mail42 heraus (ohne Rückfragen) startet Mail42 von selbst wieder.
Filename: "{app}\Mail42.exe"; Flags: nowait; Check: Relaunch

[Code]
function Relaunch: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/RELAUNCH') = 0 then
      Result := True;
end;
