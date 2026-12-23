; Versions up to 2.3 used another installer: remove that copy first, so there are never two.
!macro NSIS_HOOK_PREINSTALL
  ReadRegStr $R0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\dedcbc16-44ee-58ab-889b-59e2f8384890" "QuietUninstallString"
  StrCmp $R0 "" +2
  ExecWait '$R0'
!macroend
