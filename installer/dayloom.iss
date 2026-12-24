#define SourceDir "..\build\windows\x64\runner\Release"
[Setup]
AppId={{3271763F-AC67-4DF2-B2DB-992BF14D2B58}
AppName=Dayloom
AppVersion=1.2.1
AppPublisher=QianYuan1437
AppPublisherURL=https://github.com/QianYuan1437/Dayloom
DefaultDirName={localappdata}\Programs\Dayloom
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=Dayloom-windows-x64-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\dayloom.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
[Languages]
Name: "zh"; MessagesFile: "ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"
[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "UserData\*"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{autoprograms}\Dayloom"; Filename: "{app}\dayloom.exe"
Name: "{autodesktop}\Dayloom"; Filename: "{app}\dayloom.exe"
[Run]
Filename: "{app}\dayloom.exe"; Description: "{cm:LaunchProgram,Dayloom}"; Flags: nowait postinstall skipifsilent

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "Dayloom"; Flags: uninsdeletevalue dontcreatekey
