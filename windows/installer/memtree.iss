; Inno Setup 6 script for memtree on Windows.
; Build: windows\build-installer.cmd (builds memtree.exe first, then runs ISCC).

#define AppName "memtree"
#define AppVersion "0.1.2"
#define AppPublisher "Alex"
#define AppURL "https://github.com/alexkme/memtree"
#define AppExe "memtree.exe"

[Setup]
AppId={{6F3C2A1E-8B4D-4E7A-9C51-2D7E0F9A4B63}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName={#AppName}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\build\installer
OutputBaseFilename={#AppName}-{#AppVersion}-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ChangesEnvironment=yes
CloseApplications=force
RestartApplications=no
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName} {#AppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "autostart"; Description: "Start memtree at login (elevated logon task, no UAC prompt)"; GroupDescription: "Startup:"
Name: "addtopath"; Description: "Add memtree to PATH so the memtree command works in terminals"; GroupDescription: "Command line:"

[Files]
Source: "..\build\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; Comment: "Memory and CPU monitor in the tray"
Name: "{autoprograms}\{#AppName} treemap"; Filename: "{app}\{#AppExe}"; Parameters: "open treemap"; Comment: "Open the memtree treemap"

[Run]
; Runs elevated (the installer is elevated), which registering a RunLevel Highest task needs.
Filename: "{app}\{#AppExe}"; Parameters: "install-autostart"; Flags: runhidden waituntilterminated; Tasks: autostart; StatusMsg: "Registering the logon task..."
; Drop a task left by an earlier install or a source build when the user unchecked it.
Filename: "{app}\{#AppExe}"; Parameters: "uninstall-autostart"; Flags: runhidden waituntilterminated; Tasks: not autostart
; `start` runs the logon task when it is installed (elevated, no UAC), else starts normally.
Filename: "{app}\{#AppExe}"; Parameters: "start"; Description: "Launch memtree"; Flags: postinstall nowait runhidden runasoriginaluser

[UninstallRun]
Filename: "{sys}\schtasks.exe"; Parameters: "/End /TN memtree"; Flags: runhidden waituntilterminated; RunOnceId: "EndTask"
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM {#AppExe}"; Flags: runhidden waituntilterminated; RunOnceId: "KillApp"
Filename: "{app}\{#AppExe}"; Parameters: "uninstall-autostart"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveTask"

[Code]
const
  EnvKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';

procedure StopMemtree;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\schtasks.exe'), '/End /TN memtree', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#AppExe}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(500);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopMemtree;
  Result := '';
end;

function PathHas(const Paths, Dir: String): Boolean;
begin
  Result := Pos(';' + Uppercase(Dir) + ';', ';' + Uppercase(Paths) + ';') > 0;
end;

procedure AddToPath(const Dir: String);
var
  Paths: String;
begin
  if not RegQueryStringValue(HKLM, EnvKey, 'Path', Paths) then
    Paths := '';
  if PathHas(Paths, Dir) then
    Exit;
  if (Paths <> '') and (Copy(Paths, Length(Paths), 1) <> ';') then
    Paths := Paths + ';';
  RegWriteExpandStringValue(HKLM, EnvKey, 'Path', Paths + Dir);
end;

procedure RemoveFromPath(const Dir: String);
var
  Paths, Upper, Needle: String;
  P: Integer;
begin
  if not RegQueryStringValue(HKLM, EnvKey, 'Path', Paths) then
    Exit;
  Paths := ';' + Paths + ';';
  Upper := Uppercase(Paths);
  Needle := ';' + Uppercase(Dir) + ';';
  P := Pos(Needle, Upper);
  while P > 0 do
  begin
    Delete(Paths, P, Length(Needle) - 1);
    Upper := Uppercase(Paths);
    P := Pos(Needle, Upper);
  end;
  Paths := Copy(Paths, 2, Length(Paths) - 2);
  RegWriteExpandStringValue(HKLM, EnvKey, 'Path', Paths);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    if WizardIsTaskSelected('addtopath') then
      AddToPath(ExpandConstant('{app}'))
    else
      RemoveFromPath(ExpandConstant('{app}'));
  end;
end;

function InitializeUninstall(): Boolean;
begin
  StopMemtree;
  Result := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    RemoveFromPath(ExpandConstant('{app}'));
end;
