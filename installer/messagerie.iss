; Installateur Windows de Messagerie (Inno Setup). Pas besoin d'être administrateur.
#ifndef AppVersion
  #define AppVersion "2.0.0"
#endif

[Setup]
AppId={{6E4B1C2A-8F3D-4B7E-9A51-3C2D7E8F9A10}
AppName=Messagerie
AppVersion={#AppVersion}
AppPublisher=Messagerie
DefaultDirName={localappdata}\Programs\Messagerie
DefaultGroupName=Messagerie
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=Messagerie-Installation
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\messagerie.exe
CloseApplications=yes

[Languages]
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Tasks]
Name: "startup"; Description: "Lancer Messagerie au démarrage de Windows (pour recevoir les notifications)"

[Icons]
Name: "{userprograms}\Messagerie"; Filename: "{app}\messagerie.exe"
Name: "{userdesktop}\Messagerie"; Filename: "{app}\messagerie.exe"
Name: "{userstartup}\Messagerie"; Filename: "{app}\messagerie.exe"; Tasks: startup

[Run]
Filename: "{app}\messagerie.exe"; Description: "Ouvrir Messagerie"; Flags: nowait postinstall skipifsilent
