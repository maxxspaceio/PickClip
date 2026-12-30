; ============================================================================
; PickClip · 拾集 — Inno Setup installer (Windows x64)
;
; Paths are relative to this script file (app/windows/installer/):
;   Release bundle : ..\..\build\windows\x64\runner\Release
;   Application icon: ..\runner\resources\app_icon.ico
;   Output setup exe: ..\..\pickclip-setup-x64.exe  (app/ directory)
;
; This script is compiled on the windows-latest CI runner by ISCC.exe. The
; Linux sandbox cannot run Inno Setup; only script structure and relative
; references are validated locally.
; ============================================================================

#define AppName "PickClip · 拾集"
#define AppPublisher "com.pickclip"
#define AppVersion "1.0.0"
#define AppExeName "pickclip.exe"

[Setup]
; Stable identity so upgrades install over the previous version.
AppId={{B7E3C2A4-9D41-4F2A-9C1E-5A6B7C8D9E01}
AppName={#AppName}
AppPublisher={#AppPublisher}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
; Per-user install by default; no machine-wide admin elevation required.
DefaultDirName={autopf}\PickClip
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Single shared application icon for setup, shortcuts and uninstall entry.
SetupIconFile=..\runner\resources\app_icon.ico
UninstallIconFile=..\runner\resources\app_icon.ico
OutputDir=..\..
OutputBaseFilename=pickclip-setup-x64
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Full Flutter Release bundle: exe, runtime DLLs, flutter_assets and data.
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
; Ship the master icon alongside the bundle so shortcuts can reference it.
Source: "..\runner\resources\app_icon.ico"; DestDir: "{app}\resources"; Flags: ignoreversion

[Icons]
; Start-menu shortcut, uninstall entry and optional desktop shortcut all use
; the same application icon.
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\resources\app_icon.ico"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"; IconFilename: "{app}\resources\app_icon.ico"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\resources\app_icon.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
