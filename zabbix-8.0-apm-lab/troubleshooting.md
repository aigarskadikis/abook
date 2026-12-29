# Troubleshooting

[Start](README.md)

Look here first, in **Ubuntu**. All seven containers should be *Up*:

```bash
cd ~/zabbix && docker compose ps --all
```

For a container that is not, read its last messages. Replace `z00pg` with its name:

```bash
docker logs --tail 50 z00pg
```

| Problem | Solution |
|---|---|
| `wsl --install` only shows a help text | WSL is already there. Run `wsl --update`, then `wsl --install -d Ubuntu-26.04` |
| The download stops at 0.0% | `wsl --install --web-download -d Ubuntu-26.04` |
| *VERSION* is `1` | In PowerShell: `wsl --set-version Ubuntu-26.04 2` |
| `permission denied` for `docker.sock` | Run `sudo poweroff` and open Ubuntu again ([step 2](2-install-docker.md#restart-ubuntu)) |
| You forgot your Linux password | In PowerShell: `wsl -d Ubuntu-26.04 -u root passwd yourname` |
| The browser can't open `https://localhost/` | Is an Ubuntu window open? Are all containers *Up*? Then see [ports](#another-program-uses-the-port) |
| The page opens, but it isn't Zabbix | Another program uses port 443. See [ports](#another-program-uses-the-port) |
| Containers can't reach each other: `i/o timeout`, `no route to host`, `Connection reset by peer` | See [address range](#the-address-range-is-already-used) |
| `python3\r: No such file or directory` | The file has Windows line endings. Repeat the first block of [step 3](3-prepare-the-lab.md#copy-the-files-into-linux) |
| Step 4 says `not in gzip format` or `Unexpected EOF` | The Zabbix download is damaged. Delete it with `rm ~/zabbix-src/zabbix-*.tar.gz` and repeat the block |
| Step 3 says `invalid user: '70'` | You have an older copy of this guide. Use the data folder block of the current [step 3](3-prepare-the-lab.md#create-the-data-folders) |
| Windows becomes slow | [Switch the lab off](6-daily-use.md#switch-the-lab-off-and-on) |
| *APM → Logs* is empty | Run `after-run.py` again ([step 5](5-start-zabbix.md#finish-the-setup)), click around in Zabbix and wait 15 seconds |

## Messages that are normal

* `database "zabbix" does not exist` in the PostgreSQL log, each time Zabbix starts
* `connection refused` and `schema detection failed` in the log of `otelcol`, right after a start
* About 17 *Not supported* items on the host `otlp health`. They belong to parts that this lab doesn't start. The host
  `Zabbix server` has about 13 for the same reason
* The problem `Linux: Zabbix agent is not available` on the host `Zabbix server`. The lab has no Zabbix agent

## systemd is not running

In **Ubuntu**, open the settings file:

```bash
sudo nano /etc/wsl.conf
```

It must contain these two lines. Save, run `wsl --shutdown` in PowerShell and open Ubuntu again.

```
[boot]
systemd=true
```

## Another program uses the port

The lab uses ports 80, 443, 7418, 8123, 9000, 10000 and 30051. On Windows, IIS or another web server often holds 80 or 443. In
**PowerShell**, see who it is:

```powershell
Get-NetTCPConnection -State Listen -LocalPort 80,443 -ErrorAction SilentlyContinue | Select-Object LocalAddress, LocalPort, @{n='Process';e={(Get-Process -Id $_.OwningProcess).ProcessName}}
```

`wslrelay` is the lab itself. Stop any other program, or move the lab: in `~/zabbix/docker-compose.yml`, change
`'443:10443'` to `'8443:10443'`, run `cd ~/zabbix && docker compose up --detach`, and open `https://localhost:8443/`. Then
`after-run.py` needs the new address too: `./after-run.py --url https://127.0.0.1:8443/api_jsonrpc.php`

## The address range is already used

All Linux systems in WSL share one network. If another one also runs Docker with the range `10.88.0.0/16`, the containers of
this lab can't reach each other. Find out which systems you have, in **PowerShell**:

```powershell
wsl --list --verbose
```

Run `wsl --shutdown`, open only this Ubuntu, and repeat the network block of
[step 2](2-install-docker.md#create-the-lab-network). For a permanent solution, remove the Docker network in the other system.
