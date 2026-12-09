@echo off
REM ==========================================================================
REM  proxy-and-portproxy.cmd
REM  Network settings for the legacy reporting application server:
REM   - system proxy (WinHTTP) for outbound calls
REM   - port forwarding for clients that still use the old port
REM   - URL reservation and certificate binding for the self-hosted API
REM  SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
REM ==========================================================================

set PROXY=proxy.corp.example.com:8080
set BYPASS=*.corp.example.com;192.0.2.*;198.51.100.*;localhost;<local>
set APIPORT=8443
set APIACCOUNT=CORP\svc-reporting
REM thumbprint of the server certificate, update when the certificate is renewed
set CERTHASH=0123456789abcdef0123456789abcdef01234567
set APPID={6a3c1f0e-2b7d-4c55-9e1a-0f6d2c8b9a11}

echo === WinHTTP proxy
netsh winhttp set proxy proxy-server="%PROXY%" bypass-list="%BYPASS%"
netsh winhttp show proxy

echo === Port forwarding (old clients connect to 8080, app now listens on 9090)
netsh interface portproxy delete v4tov4 listenport=8080 listenaddress=0.0.0.0
netsh interface portproxy add v4tov4 listenport=8080 listenaddress=0.0.0.0 connectport=9090 connectaddress=127.0.0.1
netsh interface portproxy show all
REM portproxy needs the IP Helper service
sc config iphlpsvc start= auto
net start iphlpsvc

echo === URL reservation for the API
netsh http delete urlacl url=https://+:%APIPORT%/api/
netsh http add urlacl url=https://+:%APIPORT%/api/ user=%APIACCOUNT% listen=yes

echo === Certificate binding
netsh http delete sslcert ipport=0.0.0.0:%APIPORT%
netsh http add sslcert ipport=0.0.0.0:%APIPORT% certhash=%CERTHASH% appid=%APPID% certstorename=MY

echo === Firewall
netsh advfirewall firewall delete rule name="Reporting-API"
netsh advfirewall firewall add rule name="Reporting-API" dir=in action=allow protocol=TCP localport=%APIPORT%,8080 remoteip=192.0.2.0/24 enable=yes

echo === Restart application service
net stop ReportingService
net start ReportingService

echo Done.
