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

; An update that Breeze itself started (lib/desktop/updates.dart).
[Run]
Filename: "{app}\Breeze.exe"; WorkingDir: "{app}"; Flags: nowait; Check: Relaunch

[Code]
function OpenProcess(Access: LongWord; Inherit: BOOL; Pid: LongWord): LongWord;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: LongWord; Milliseconds: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: LongWord): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';

function Relaunch: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;

{ Lets Breeze save and close before its files are replaced. }
function InitializeSetup: Boolean;
var
  Pid: Integer;
  Handle: LongWord;
begin
  Result := True;
  Pid := StrToIntDef(ExpandConstant('{param:waitpid|0}'), 0);
  if Pid <= 0 then Exit;
  Handle := OpenProcess($00100000, False, Pid);
  if Handle = 0 then Exit;
  WaitForSingleObject(Handle, 30000);
  CloseHandle(Handle);
end;
