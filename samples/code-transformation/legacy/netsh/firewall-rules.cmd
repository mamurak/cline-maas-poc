@echo off
REM ==========================================================================
REM  firewall-rules.cmd
REM  Applies the Windows Defender Firewall standard for member servers.
REM  Rules are read from firewall-rules.txt (same directory):
REM    name;direction;action;protocol;localport;remoteip
REM  SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
REM ==========================================================================
setlocal enabledelayedexpansion

set RULEFILE=%~dp0firewall-rules.txt
set LOGDIR=%SystemRoot%\System32\LogFiles\Firewall

echo [%date% %time%] applying firewall standard

REM --- profiles: on, block inbound by default, allow outbound
netsh advfirewall set allprofiles state on
netsh advfirewall set allprofiles firewallpolicy blockinbound,allowoutbound
netsh advfirewall set allprofiles settings inboundusernotification disable

REM --- logging
if not exist "%LOGDIR%" mkdir "%LOGDIR%"
netsh advfirewall set allprofiles logging filename "%LOGDIR%\pfirewall.log"
netsh advfirewall set allprofiles logging maxfilesize 16384
netsh advfirewall set allprofiles logging droppedconnections enable
netsh advfirewall set allprofiles logging allowedconnections disable

REM --- remove built-in rule groups we do not want
netsh advfirewall firewall set rule group="File and Printer Sharing" new enable=no
netsh advfirewall firewall set rule group="Network Discovery" new enable=no

REM --- rules from file: delete then re-add (so changes in the file are picked up)
for /f "usebackq tokens=1-6 delims=; eol=#" %%a in ("%RULEFILE%") do (
    echo   rule %%a
    netsh advfirewall firewall delete rule name="%%a" >nul 2>&1
    if /I "%%e"=="any" (
        netsh advfirewall firewall add rule name="%%a" dir=%%b action=%%c protocol=%%d remoteip=%%f profile=domain,private enable=yes
    ) else (
        netsh advfirewall firewall add rule name="%%a" dir=%%b action=%%c protocol=%%d localport=%%e remoteip=%%f profile=domain,private enable=yes
    )
    if errorlevel 1 echo   WARNING: rule %%a failed
)

REM --- ICMP echo from the monitoring network only
netsh advfirewall firewall delete rule name="ICMP-Echo-Monitoring" >nul 2>&1
netsh advfirewall firewall add rule name="ICMP-Echo-Monitoring" dir=in action=allow protocol=icmpv4:8,any remoteip=198.51.100.0/24 enable=yes

REM --- block SMB from everywhere except the file server subnet
netsh advfirewall firewall delete rule name="Block-SMB-Inbound" >nul 2>&1
netsh advfirewall firewall add rule name="Block-SMB-Inbound" dir=in action=block protocol=TCP localport=445 remoteip=0.0.0.0-192.0.2.255,192.0.3.0-255.255.255.255 enable=yes

echo [%date% %time%] done
netsh advfirewall show allprofiles state
