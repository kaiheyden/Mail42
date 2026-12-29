; Meldet Browse42 bei Windows als Browser an, damit es in den Standard-Apps auswählbar ist.
!macro customInstall
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42" "" "Browse42"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\DefaultIcon" "" "$INSTDIR\Browse42.exe,0"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\shell\open\command" "" '"$INSTDIR\Browse42.exe"'
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities" "ApplicationName" "Browse42"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities" "ApplicationDescription" "Das Netz, klar und ruhig."
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities\URLAssociations" "http" "Browse42URL"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities\URLAssociations" "https" "Browse42URL"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities\FileAssociations" ".html" "Browse42URL"
  WriteRegStr HKCU "Software\Clients\StartMenuInternet\Browse42\Capabilities\FileAssociations" ".htm" "Browse42URL"
  WriteRegStr HKCU "Software\Classes\Browse42URL" "" "Browse42"
  WriteRegStr HKCU "Software\Classes\Browse42URL\DefaultIcon" "" "$INSTDIR\Browse42.exe,0"
  WriteRegStr HKCU "Software\Classes\Browse42URL\shell\open\command" "" '"$INSTDIR\Browse42.exe" "%1"'
  ; Links aus Mail42 öffnen im passenden Bereich.
  WriteRegStr HKCU "Software\Classes\browse42-mail" "" "URL:Browse42 Link aus Mail42"
  WriteRegStr HKCU "Software\Classes\browse42-mail" "URL Protocol" ""
  WriteRegStr HKCU "Software\Classes\browse42-mail\shell\open\command" "" '"$INSTDIR\Browse42.exe" "%1"'
  WriteRegStr HKCU "Software\RegisteredApplications" "Browse42" "Software\Clients\StartMenuInternet\Browse42\Capabilities"
!macroend
!macro customUnInstall
  DeleteRegKey HKCU "Software\Clients\StartMenuInternet\Browse42"
  DeleteRegKey HKCU "Software\Classes\Browse42URL"
  DeleteRegKey HKCU "Software\Classes\browse42-mail"
  DeleteRegValue HKCU "Software\RegisteredApplications" "Browse42"
!macroend
