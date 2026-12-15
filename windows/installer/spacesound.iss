; SpaceSound Windows installer (Inno Setup)
; Run from the project root: iscc windows/installer/spacesound.iss

[Setup]
AppName=SpaceSound
AppVersion=1.5.6
DefaultDirName={autopf}\SpaceSound
DefaultGroupName=SpaceSound
OutputDir=..\..\build\windows\installer
OutputBaseFilename=SpaceSound-Setup
Compression=lzma
SolidCompression=yes
WizardImageFile=..\..\assets\brand\installer_wizard.bmp
WizardSmallImageFile=..\..\assets\brand\installer_small.bmp
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
LicenseFile=..\..\LICENSE

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\LICENSE"; DestDir: "{app}"

[Icons]
Name: "{commondesktop}\SpaceSound.lnk"; Flags: ignore_readonly
Name: "{autoprograms}\SpaceSound\SpaceSound.lnk"; Flags: ignore_readonly
