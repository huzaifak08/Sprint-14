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
; The id is how Windows knows whose reminders it shows (also in main.cpp and
; lib\reminders\windows_reminders.dart).
Name: "{autoprograms}\Digital Munshi"; Filename: "{app}\digital_munshi.exe"; AppUserModelID: "DigitalMunshi.Windows"
Name: "{autodesktop}\Digital Munshi"; Filename: "{app}\digital_munshi.exe"; AppUserModelID: "DigitalMunshi.Windows"; Tasks: desktop

[Registry]
; Where the window was (windows\runner\window_place.cpp).
Root: HKCU; Subkey: "Software\Digital Munshi"; Flags: dontcreatekey uninsdeletekey
; A click on a reminder opens the app; the app itself adds the rest
; (lib\reminders\windows_reminders.dart).
Root: HKCU; Subkey: "Software\Classes\CLSID\{{7d0c2f5e-3b7a-4c55-9a53-3d1f0c6e8b21}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\CLSID\{{7d0c2f5e-3b7a-4c55-9a53-3d1f0c6e8b21}\LocalServer32"; ValueType: string; ValueData: """{app}\digital_munshi.exe"""
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\DigitalMunshi.Windows"; Flags: dontcreatekey uninsdeletekey

[Run]
; Also after an update, which runs without questions.
Filename: "{app}\digital_munshi.exe"; Description: "Open Digital Munshi"; Flags: nowait postinstall
