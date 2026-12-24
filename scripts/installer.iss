; ============================================================================
;  ADB Tools - Inno Setup 6 script
;
;  Normally compiled by scripts/release.ps1 -Package, which passes the build
;  paths and version as /D defines:
;
;    ISCC.exe /DAppVersion=0.8.0
;             /DSourceDir=D:\...\build\windows\x64\runner\Release
;             /DOutputDir=D:\...\dist
;             /DIconFile=D:\...\assets\icons\app_icon_light.ico
;             /DExeName=ADBTools.exe
;             scripts\installer.iss
;
;  The #ifndef defaults below let you open/compile this file from the Inno
;  Setup IDE without passing defines (paths are relative to scripts\).
;
;  Design notes for this app:
;   - Per-user install (PrivilegesRequired=lowest) into %LOCALAPPDATA%\Programs.
;     lib/utils/setup.dart resolves adb/scrcpy from <app>\data\flutter_assets\
;     assets\exec\win, so the folder layout must stay intact - do not flatten.
;   - The Explorer context-menu entry is written by the app itself at runtime
;     (lib/utils/shell_menu_utils.dart, HKCU\Software\Classes\*\shell), so the
;     installer intentionally registers no file associations.
;   - DisableDirPage=no: power users may want to drop it on another drive.
;
;  无人值守安装（和 NSIS 版对齐）：
;    adb-tools-windows-x.y.z-setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART ^
;        /DIR="D:\Apps\ADBTools" /LOG="install.log"
;    静默时不创建桌面图标；要图标就加 /TASKS="desktopicon"。
;
;  升级时的自带 adb / scrcpy：
;    默认「保留」现有的 tools（有人会把手里的 platform-tools / scrcpy 换进去），
;    想跟随安装包覆盖就加 /REPLACETOOLS。
; ============================================================================

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
; Inno Setup 的 VersionInfoVersion / ProductVersion 必须是四段纯数字（x.x.x.x），
; 不能带 "dev" 之类的后缀，所以单独用 AppVersionInfo 传入。
#ifndef AppVersionInfo
  #define AppVersionInfo "0.0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif
#ifndef IconFile
  #define IconFile "..\assets\icons\app_icon_light.ico"
#endif
#ifndef ExeName
  #define ExeName "ADBTools.exe"
#endif
; 可选代码签名：ISCC 里配置好 Sign Tool 之后用 /DSignTool=名字 传进来。
; 没配置就整块跳过，CI 里是编译完再用 signtool 直接签 setup.exe。
#ifndef SignTool

#endif

#define AppName "ADB Tools"
#define AppPublisher "buyili"
#define AppURL "https://github.com/buyili/adb-tools"
#define AppIdValue "{{7C4E2B90-5D18-4F6A-A3C7-9B2E6D41F8B5}"

[Setup]
AppId={#AppIdValue}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
VersionInfoVersion={#AppVersionInfo}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} Setup
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersionInfo}
DefaultDirName={localappdata}\Programs\ADBTools
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=adb-tools-windows-{#AppVersion}-setup
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#ExeName}
UninstallDisplayName={#AppName} {#AppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
AllowNoIcons=yes
CloseApplications=yes
RestartApplications=no
ChangesAssociations=no
; 支持 /SILENT /VERYSILENT /DIR= /LOG= /TASKS=，见文件头的说明
UsePreviousAppDir=yes
#ifdef SignTool
SignTool={#SignTool}
SignedUninstaller=yes
#endif

[Languages]
; Add Chinese by dropping ChineseSimplified.isl into Inno Setup's Languages\
; folder (https://jrsoftware.org/files/istrans/) and uncommenting the line.
Name: "en"; MessagesFile: "compiler:Default.isl"
;Name: "zh"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; The whole Flutter release folder: ADBTools.exe, flutter_windows.dll, the
; plugin DLLs and data\flutter_assets (which carries adb.exe / scrcpy.exe).
; 内置工具目录单独处理（见下面的两条），这里排除掉。
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "data\flutter_assets\assets\exec\*"; Flags: ignoreversion recursesubdirs createallsubdirs

; 内置 adb / scrcpy。两条互斥：
;   ReplaceBundledTools - 全新安装，或用户传了 /REPLACETOOLS：整目录覆盖
;   KeepBundledTools    - 升级且没传 /REPLACETOOLS：只补缺失的文件，保留用户换过的
Source: "{#SourceDir}\data\flutter_assets\assets\exec\*"; DestDir: "{app}\data\flutter_assets\assets\exec"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist; Check: ReplaceBundledTools
Source: "{#SourceDir}\data\flutter_assets\assets\exec\*"; DestDir: "{app}\data\flutter_assets\assets\exec"; Flags: onlyifdoesntexist recursesubdirs createallsubdirs skipifsourcedoesntexist; Check: KeepBundledTools

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#ExeName}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#ExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#ExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Remove anything the app created inside its own folder (logs, caches).
Type: filesandordirs; Name: "{app}"

[Code]
// 命令行开关：/KEEPTOOLS 强制保留、/REPLACETOOLS 强制覆盖
function HasSwitch(const Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), Name) = 0 then
    begin
      Result := True;
      Exit;
    end;
end;

// 目标目录里已经有装过的 adb.exe 就认为是升级
function BundledToolsExist(): Boolean;
begin
  Result := FileExists(ExpandConstant('{app}\data\flutter_assets\assets\exec\win\adb.exe'));
end;

function ReplaceBundledTools(): Boolean;
begin
  if HasSwitch('/KEEPTOOLS') then
  begin
    Result := False;
    Exit;
  end;
  Result := HasSwitch('/REPLACETOOLS') or not BundledToolsExist();
end;

function KeepBundledTools(): Boolean;
begin
  Result := not ReplaceBundledTools();
end;
