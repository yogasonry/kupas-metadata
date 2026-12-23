; Versions up to 2.3 used another installer: remove that copy first, so there are never two.
!macro NSIS_HOOK_PREINSTALL
  ReadRegStr $R0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\dedcbc16-44ee-58ab-889b-59e2f8384890" "QuietUninstallString"
  StrCmp $R0 "" +2
  ExecWait '$R0'
!macroend

; Right-click menu in File Explorer, for this user only.
!macro KUPAS_JENIS DO
  !insertmacro ${DO} ".jpg"
  !insertmacro ${DO} ".jpeg"
  !insertmacro ${DO} ".png"
  !insertmacro ${DO} ".webp"
  !insertmacro ${DO} ".heic"
  !insertmacro ${DO} ".heif"
  !insertmacro ${DO} ".avif"
  !insertmacro ${DO} ".gif"
  !insertmacro ${DO} ".mp4"
  !insertmacro ${DO} ".mov"
  !insertmacro ${DO} ".m4v"
  !insertmacro ${DO} ".mkv"
  !insertmacro ${DO} ".webm"
  !insertmacro ${DO} ".mp3"
  !insertmacro ${DO} ".m4a"
  !insertmacro ${DO} ".wav"
  !insertmacro ${DO} ".flac"
  !insertmacro ${DO} ".pdf"
!macroend
!macro KUPAS_MENU EXT
  WriteRegStr HKCU "Software\Classes\SystemFileAssociations\${EXT}\shell\KupasMetadata" "" "Bersihkan dengan Kupas Metadata"
  WriteRegStr HKCU "Software\Classes\SystemFileAssociations\${EXT}\shell\KupasMetadata" "Icon" '"$INSTDIR\${MAINBINARYNAME}.exe"'
  WriteRegStr HKCU "Software\Classes\SystemFileAssociations\${EXT}\shell\KupasMetadata\command" "" '"$INSTDIR\${MAINBINARYNAME}.exe" --bersihkan "%1"'
!macroend
!macro KUPAS_TANPA_MENU EXT
  DeleteRegKey HKCU "Software\Classes\SystemFileAssociations\${EXT}\shell\KupasMetadata"
!macroend
!macro NSIS_HOOK_POSTINSTALL
  !insertmacro KUPAS_JENIS KUPAS_MENU
!macroend
!macro NSIS_HOOK_POSTUNINSTALL
  !insertmacro KUPAS_JENIS KUPAS_TANPA_MENU
!macroend
