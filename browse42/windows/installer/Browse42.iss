; Installationsprogramm für Browse42 (Inno Setup). Ergebnis: eine einzige Datei Browse42-Setup.exe.
; Installiert ohne Administratorrechte in das Benutzerprofil. Cookies, Verlauf und Einstellungen
; liegen getrennt davon in %LOCALAPPDATA%\Browse42 und bleiben bei Update und Deinstallation erhalten.
;
; Aufruf: ISCC /DSourceDir=<Ordner mit Browse42.exe> /DAppVersion=0.1.0 /O<Zielordner> Browse42.iss

#ifndef SourceDir
  #define SourceDir "..\..\..\publish\Browse42"
#endif
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

[Setup]
AppId={{B42B42A4-5C42-4E42-8B42-42726F777365}
AppName=Browse42
AppVersion={#AppVersion}
AppPublisher=Browse42
DefaultDirName={localappdata}\Programs\Browse42
DefaultGroupName=Browse42
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Browse42-Setup
SetupIconFile=..\Browse42.App\Assets\Browse42.ico
UninstallDisplayIcon={app}\Browse42.exe
UninstallDisplayName=Browse42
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
Type: filesandordirs; Name: "{app}\*"

[Icons]
Name: "{autoprograms}\Browse42"; Filename: "{app}\Browse42.exe"
Name: "{autodesktop}\Browse42"; Filename: "{app}\Browse42.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Browse42.exe"; Description: "Browse42 jetzt starten"; Flags: nowait postinstall skipifsilent
