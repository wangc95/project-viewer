#ifndef AppVersion
  #define AppVersion "0.0.5"
#endif
#define RepoRoot SourcePath + "\.."
#define SourceDir RepoRoot + "\build\windows\x64\runner\Release"
#define OutputDir RepoRoot + "\dist"

[Setup]
AppId={{BCA6EE23-31D6-4A79-8B87-7C51DE9F0AF1}
AppName=ProjectViewer
AppVersion={#AppVersion}
AppPublisher=ProjectViewer
DefaultDirName={autopf}\ProjectViewer
DefaultGroupName=ProjectViewer
UninstallDisplayName=ProjectViewer
UninstallDisplayIcon={app}\projectviewer.exe
SetupIconFile={#RepoRoot}\windows\runner\resources\app_icon.ico
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=admin
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename=ProjectViewer-{#AppVersion}-windows-x64-setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
; ChineseSimplified.isl is an unofficial Inno Setup translation and is not
; installed by Inno Setup itself, so it is vendored next to this script.
; MessagesFile entries are merged left to right and later files win, so
; Default.isl goes first and the translation overrides it.
Name: "chinesesimplified"; MessagesFile: "compiler:Default.isl,ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\ProjectViewer"; Filename: "{app}\projectviewer.exe"
Name: "{autodesktop}\ProjectViewer"; Filename: "{app}\projectviewer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\projectviewer.exe"; Description: "Launch ProjectViewer"; Flags: postinstall nowait skipifsilent
