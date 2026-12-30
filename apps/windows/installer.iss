; Builds digital-munshi-setup.exe with Inno Setup (.github/workflows/windows.yml):
;   iscc /DVersion=0.1.7 apps\windows\installer.iss
; Installs for the current user only, so nobody needs administrator rights.
#ifndef Version
  #error Pass the version with /DVersion=
#endif

[Setup]
AppId={{2C9A7C54-51F0-4B0E-8E0B-6F2B7B1C9D38}
AppName=Digital Munshi
AppVersion={#Version}
AppPublisher=Digital Munshi
AppPublisherURL=https://digitalmunshi.huzaifakhan.com
DefaultDirName={localappdata}\Programs\Digital Munshi
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
CloseApplications=force
RestartApplications=no
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\digital_munshi.exe
UninstallDisplayName=Digital Munshi
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=build
OutputBaseFilename=digital-munshi-setup

[InstallDelete]
; Files that a newer version no longer has. Business data is elsewhere
; ({userappdata}) and stays.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Tasks]
Name: desktop; Description: "Put Digital Munshi on the desktop"

[Icons]
Name: "{autoprograms}\Digital Munshi"; Filename: "{app}\digital_munshi.exe"
Name: "{autodesktop}\Digital Munshi"; Filename: "{app}\digital_munshi.exe"; Tasks: desktop

[Run]
; Also after an update, which runs without questions.
Filename: "{app}\digital_munshi.exe"; Description: "Open Digital Munshi"; Flags: nowait postinstall
