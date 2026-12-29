# Open it to your home network

[Start](../README.md)

Normally only your own PC can open the lab. This page lets your phone or another PC in the same network use it.

> The Windows commands on this page have not been tested together with this lab. You can undo all of them, see below.

**First change the password of the user `Admin`.** Everyone in your network will see the login page.

```
Phone ──► Windows firewall ──► port proxy ──► localhost:443 ──► WSL ──► envoy
```

## 1. Find the address of your PC

In **PowerShell**. Look for *IPv4 Address* of your Wi-Fi or Ethernet adapter, not of the one called *WSL*:

```powershell
ipconfig
```

In your router, reserve this address for the PC, so that it doesn't change.

## 2. Open the port

In **PowerShell as Administrator**. Change the first line to your address:

```powershell
$ip = "192.168.1.50"
netsh interface portproxy add v4tov4 listenaddress=$ip listenport=443 connectaddress=127.0.0.1 connectport=443
New-NetFirewallRule -DisplayName "Zabbix lab HTTPS" -Direction Inbound -Protocol TCP -LocalPort 443 -RemoteAddress LocalSubnet -Action Allow -Profile Any
```

Both survive a restart. `LocalSubnet` keeps everyone outside your network out. Don't use `0.0.0.0` as the listen address: it can
clash with WSL.

## 3. Try it

On the phone, open `https://` followed by the address of your PC, and accept the certificate warning.

| Problem | Check |
|---|---|
| Works on the PC, but nowhere else | Is the phone in the guest Wi-Fi? Guests usually can't reach your PC |
| Stopped working after a Windows restart | In PowerShell as Administrator: `Restart-Service iphlpsvc` |
| Closes at once | Is the lab running? |

## Undo

In **PowerShell as Administrator**, with your address:

```powershell
$ip = "192.168.1.50"
netsh interface portproxy delete v4tov4 listenaddress=$ip listenport=443
Remove-NetFirewallRule -DisplayName "Zabbix lab HTTPS"
```
