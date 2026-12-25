[Setup]
AppId=miloforza.Breeze.Desktop
AppName=Breeze
AppVersion={#AppVersion}
AppPublisher=Breeze
AppPublisherURL=https://github.com/miloforza/breeze
VersionInfoVersion={#AppVersion}.0
; Not Programs\Breeze: the older Breeze (0.3) lives there, and files of both would mix.
DefaultDirName={localappdata}\Programs\Breeze Desktop
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Breeze.exe
OutputDir={#Output}
OutputBaseFilename=Breeze-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Breeze"; Filename: "{app}\Breeze.exe"; WorkingDir: "{app}"
