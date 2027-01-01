@echo off
chcp 65001 >nul
echo 这一步只把程序放到共享文件夹。第一次请使用空文件夹。
powershell.exe -NoProfile -File "%~dp0程序\publish.ps1"
if errorlevel 1 (
  echo 没有完成。请检查上方提示，确认路径可写，且系统允许运行此脚本。
  pause
  exit /b 1
)
echo 完成。首次安装请打开共享文件夹里的「1-主控电脑」，双击「打开管理面板.bat」。
echo 在设置的安装页点击「生成钥匙」。已经装好的电脑不用重复这一步。
pause
