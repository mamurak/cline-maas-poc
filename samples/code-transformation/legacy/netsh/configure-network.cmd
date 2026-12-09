@echo off
REM ==========================================================================
REM  configure-network.cmd
REM  Sets the static network configuration of a Windows server.
REM  Usage: configure-network.cmd <ip-address> [site]
REM         site = A (default) or B
REM  SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
REM ==========================================================================
setlocal enabledelayedexpansion

set IFNAME=Ethernet0
set IFMGMT=Ethernet1
set IP=%1
set SITE=%2
if "%SITE%"=="" set SITE=A

if "%IP%"=="" (
    echo Usage: %0 ^<ip-address^> [A^|B]
    exit /b 1
)

if /I "%SITE%"=="A" (
    set MASK=255.255.255.0
    set GW=192.0.2.1
    set DNS1=192.0.2.53
    set DNS2=192.0.2.54
    set MGMTNET=198.51.100.0
    set MGMTGW=198.51.100.1
) else (
    set MASK=255.255.255.0
    set GW=203.0.113.1
    set DNS1=203.0.113.53
    set DNS2=192.0.2.53
    set MGMTNET=198.51.100.0
    set MGMTGW=198.51.100.129
)

echo Configuring %IFNAME% with %IP%/%MASK% gateway %GW% (site %SITE%)

REM --- static address and gateway
netsh interface ipv4 set address name="%IFNAME%" source=static address=%IP% mask=%MASK% gateway=%GW% gwmetric=1
if errorlevel 1 goto :error

REM --- DNS servers (primary, then secondary as index 2)
netsh interface ipv4 set dnsservers name="%IFNAME%" source=static address=%DNS1% register=primary validate=no
netsh interface ipv4 add dnsservers name="%IFNAME%" address=%DNS2% index=2 validate=no

REM --- DNS suffix search list (registry, netsh cannot do this)
reg add HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters /v SearchList /t REG_SZ /d "corp.example.com,example.com" /f

REM --- management interface: no gateway, static route to the management network
netsh interface ipv4 set interface interface="%IFMGMT%" metric=50
netsh interface ipv4 add route prefix=%MGMTNET%/24 interface="%IFMGMT%" nexthop=%MGMTGW% metric=10 store=persistent

REM --- disable NetBIOS over TCP/IP on all adapters (wmic, deprecated)
wmic nicconfig where TcpipNetbiosOptions=0 call SetTcpipNetbios 2
wmic nicconfig where TcpipNetbiosOptions=1 call SetTcpipNetbios 2

REM --- disable IPv6 on the production interface
netsh interface ipv6 set interface "%IFNAME%" routerdiscovery=disabled
reg add HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters /v DisabledComponents /t REG_DWORD /d 0xFF /f

REM --- register in DNS
ipconfig /registerdns

echo.
echo Done. Current configuration:
netsh interface ipv4 show config name="%IFNAME%"
exit /b 0

:error
echo ERROR: could not set the IP address on %IFNAME% (errorlevel %errorlevel%)
exit /b 2
