; Inno Setup script for the Windows installer.
; Driven from .github/workflows/app-release.yml, which passes:
;   AppVersion, SourceDir (the flutter Release folder), OutputDir, OutputBaseName.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #error SourceDir must be passed with /DSourceDir=...
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif
#ifndef OutputBaseName
  #define OutputBaseName "ElysiumPlayer-setup"
#endif

[Setup]
; Stable identifier for upgrades. Do not change once released.
AppId={{8F3A2C61-7B4E-4D9A-A1C5-3E6B9D2F0A17}
AppName=Elysium Player
AppVersion={#AppVersion}
AppPublisher=BrainEno
DefaultDirName={autopf}\Elysium Player
DefaultGroupName=Elysium Player
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\ElysiumPlayer.exe
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseName}
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default: no administrator prompt, and the user can
; still choose an all-users install from the dialog.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Elysium Player"; Filename: "{app}\ElysiumPlayer.exe"
Name: "{autodesktop}\Elysium Player"; Filename: "{app}\ElysiumPlayer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ElysiumPlayer.exe"; Description: "Launch Elysium Player"; Flags: nowait postinstall skipifsilent
