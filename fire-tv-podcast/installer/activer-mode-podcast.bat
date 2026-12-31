@echo off
chcp 65001 >nul
title Mode Podcast - installation sur la Fire TV
setlocal enabledelayedexpansion
cd /d "%~dp0"
set PKG=fr.modepodcast.tv

echo.
echo  ==============================================
echo     Mode Podcast - installation sur la Fire TV
echo  ==============================================
echo.
echo  Avant de commencer, sur la Fire TV :
echo    Parametres ^> Ma Fire TV ^> Options pour les developpeurs ^> Debogage ADB : Active
echo    (menu absent ? Ma Fire TV ^> A propos ^> clique 7 fois sur le nom de l'appareil)
echo.

rem --- outil ADB officiel de Google, telecharge une seule fois a cote du script ---
if not exist "platform-tools\adb.exe" (
  echo  Telechargement de l'outil ADB officiel de Google...
  powershell -NoProfile -Command "Invoke-WebRequest https://dl.google.com/android/repository/platform-tools-latest-windows.zip -OutFile pt.zip; Expand-Archive pt.zip -DestinationPath . -Force; Remove-Item pt.zip"
  if not exist "platform-tools\adb.exe" ( echo  Echec du telechargement. Verifie Internet et relance. & pause & exit /b 1 )
)
set ADB=platform-tools\adb.exe

set IP=
set IP2=
if exist "ip.txt" set /p IP=<ip.txt
if defined IP (
  echo  Fire TV : %IP%   (Entree pour confirmer, ou tape une autre adresse)
  set /p IP2= Adresse IP : 
  if defined IP2 set IP=!IP2!
) else (
  set /p IP= Adresse IP de la Fire TV (affichee dans l'appli Mode Podcast) : 
)
"%ADB%" disconnect >nul 2>&1
echo.
echo  Connexion... Si une fenetre apparait sur la tele, coche "Toujours autoriser" puis OK.
"%ADB%" connect %IP%:5555
timeout /t 8 >nul
"%ADB%" connect %IP%:5555 | find "connected" >nul || ( echo  Pas de connexion. Verifie l'adresse et le Debogage ADB, puis relance. & pause & exit /b 1 )

if exist "ModePodcast.apk" (
  echo  Installation de l'appli...
  "%ADB%" -s %IP%:5555 install -r "ModePodcast.apk"
)

echo  Activation...
"%ADB%" -s %IP%:5555 shell pm grant %PKG% android.permission.WRITE_SECURE_SETTINGS
"%ADB%" -s %IP%:5555 shell am start -n %PKG%/.MainActivity >nul
timeout /t 3 >nul
"%ADB%" -s %IP%:5555 shell settings get secure enabled_accessibility_services | find "%PKG%" >nul || (
  "%ADB%" -s %IP%:5555 shell settings put secure enabled_accessibility_services %PKG%/%PKG%.PodcastService
  "%ADB%" -s %IP%:5555 shell settings put secure accessibility_enabled 1
)
"%ADB%" -s %IP%:5555 shell settings get secure enabled_accessibility_services | find "%PKG%" >nul && (
  echo.
  echo  C'est pret ! Sur la tele, l'appli doit afficher "Pret".
  echo  Pendant une video : garde la touche Menu enfoncee 1 seconde pour le noir.
  echo  Tu peux desactiver le Debogage ADB si tu veux, ca ne change rien.
) || echo  L'activation n'a pas marche. Envoie une capture de cette fenetre.
"%ADB%" disconnect >nul 2>&1
echo.
pause
