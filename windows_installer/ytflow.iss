#ifndef MyAppVersion
  #define MyAppVersion "1.11.1"
#endif

[Setup]
AppId={{8D6B4A2E-1B89-4F0F-9D6A-3E8A9175E2B4}
AppName=YT Flow
AppVersion={#MyAppVersion}
AppVerName=YT Flow {#MyAppVersion}
AppPublisher=Ashish Sharma
AppPublisherURL=https://itx-ashu-5k.github.io/yt-flow/
AppSupportURL=https://itx-ashu-5k.github.io/yt-flow/
DefaultDirName={localappdata}\Programs\YT Flow
DefaultGroupName=YT Flow
DisableProgramGroupPage=yes
OutputDir=..\dist_windows
OutputBaseFilename=YT-Flow-v{#MyAppVersion}-windows-x64-setup
SetupIconFile=yt_flow_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\yt_flow.exe

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall skipifsourcedoesntexist

[Icons]
Name: "{autoprograms}\YT Flow"; Filename: "{app}\yt_flow.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\YT Flow"; Filename: "{app}\yt_flow.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Checking Microsoft Visual C++ Runtime..."; Flags: skipifdoesntexist waituntilterminated
Filename: "{app}\yt_flow.exe"; Description: "{cm:LaunchProgram,YT Flow}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
