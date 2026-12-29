; One click, like Slack or Discord: no questions, install, open.
!define MUI_CUSTOMFUNCTION_GUIINIT VcOneClick
!macro NSIS_HOOK_PREFINISHPAGE
  Function VcOneClick
    StrCpy $PassiveMode 1
  FunctionEnd
!macroend

; The first version (1.0.x) was a different, much bigger program. Take it off first, so nobody ends up with two.
!define OLD_KEY "a845da73-4668-5261-b07b-1e0c383fb6ac"
!macro NSIS_HOOK_PREINSTALL
  ReadRegStr $R8 HKCU "Software\${OLD_KEY}" "InstallLocation"
  ${If} $R8 != ""
  ${AndIf} ${FileExists} "$R8\Uninstall Vello Command.exe"
    DetailPrint "Replacing the older version"
    ExecWait '"$R8\Uninstall Vello Command.exe" /S /currentuser _?=$R8'
    Delete "$R8\Uninstall Vello Command.exe"
    RMDir "$R8"
  ${EndIf}
!macroend

; Open the app when a person installs it, and when the old version updated itself to this one.
!macro NSIS_HOOK_POSTINSTALL
  ${GetOptions} $InstallerArgs "--force-run" $R8
  ${IfNot} ${Errors}
    StrCpy $R9 1
  ${Else}
    StrCpy $R9 0
  ${EndIf}
  ${IfNot} ${Silent}
  ${OrIf} $R9 = 1
    nsis_tauri_utils::RunAsUser "$INSTDIR\${MAINBINARYNAME}.exe" ""
  ${EndIf}
!macroend
