; Installer Inno Setup per NobuVision (Windows x64).
; Compila con:  "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer\NobuVision.iss
; Prima serve la build:  flutter build windows --release

#define MyAppName "NobuVision"
#define MyAppVersion "0.4.22"
#define MyAppPublisher "Nobuscimmia"
#define MyAppExeName "nobuvision.exe"
; Radice del progetto (percorsi assoluti: l'installer si compila da qualsiasi cwd).
#define MyAppRoot "C:\Users\andre\Downloads\claude\NobuVision"
#define MyBuild MyAppRoot + "\build\windows\x64\runner\Release"

[Setup]
; AppId FISSO: identifica l'app tra le versioni (gli aggiornamenti installano
; sopra la stessa voce invece di duplicarla). NON cambiarlo tra le release.
AppId={{A7F3C2E1-9B4D-4E6A-8C1F-2D5E7A9B0C3D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
OutputDir={#MyAppRoot}\dist
OutputBaseFilename=NobuVision-Setup-{#MyAppVersion}
SetupIconFile={#MyAppRoot}\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; App a 64 bit: si installa solo su Windows x64 e in modalità 64 bit.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Program Files richiede i privilegi di amministratore.
PrivilegesRequired=admin
DisableProgramGroupPage=yes

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Tutta la cartella di build (exe + DLL + data\), ricorsiva.
;
; ESCLUSIONI — non sono un vezzo. Quando l'app gira, la WebView2 si crea
; accanto all'eseguibile la cartella "nobuvision.exe.WebView2" col PROPRIO
; PROFILO: cache di navigazione, cookie e dati SmartScreen della macchina su
; cui si e' provato il programma. Senza escluderla finiva nell'installer (14 MB
; di roba nostra spedita agli utenti, e un profilo vecchio piazzato in Program
; Files, dove poi l'app non puo' nemmeno scriverci). Si rigenera da sola al
; primo avvio, quindi non va distribuita. Insieme a lei si tengono fuori gli
; avanzi del compilatore, che a volte restano nella cartella di Release.
Source: "{#MyBuild}\*"; DestDir: "{app}"; \
  Excludes: "*.WebView2,*.pdb,*.exp,*.lib,*.ilk"; \
  Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent
; Aggiornamento partito dall'app (/SILENT): finito, la riapre da sola, con
; l'utente di prima e non da amministratore.
Filename: "{app}\{#MyAppExeName}"; Flags: nowait skipifnotsilent runasoriginaluser
