# 6. Daily use

[Start](README.md) · back: [5. Start Zabbix](5-start-zabbix.md)

All commands go into **Ubuntu**, unless the text says PowerShell.

## Switch the lab off and on

Off. All data is kept:

```bash
cd ~/zabbix && docker compose stop
```

Then give the memory back to Windows, in **PowerShell**. This closes all WSL windows:

```powershell
wsl --shutdown
```

On. Open Ubuntu, and leave the window open:

```bash
cd ~/zabbix && docker compose start
```

* If you switched the lab off with `stop`, it stays off until you start it.
* If you only closed Ubuntu or restarted Windows, it comes back by itself the next time you open Ubuntu.
* After a longer pause, Zabbix may show a few problems about missing data. They disappear by themselves.

## Look inside

| To see | Command |
|---|---|
| Is everything running? | `cd ~/zabbix && docker compose ps` |
| Memory and CPU of each container | `docker stats --no-stream` |
| Last messages of the Zabbix server | `docker logs --tail 50 z00pg` |
| Is the setup still correct? Changes nothing | `cd ~/zabbix && ZBX_API_PASSWORD='your Admin password' ./after-run.py --check` |

The names of the other containers are in [How it works](extras/how-it-works.md).

## Add a frontend module

Copy the folder of the module (it contains `manifest.json`) to `~/zabbix/modules/`. In Zabbix, open *Administration →
General → Modules*, click *Scan directory* and enable it.

## Change or update something

The lab is described in `~/zabbix/docker-compose.yml`. After you edit it, apply the change:

```bash
cd ~/zabbix && docker compose up --detach
```

If you changed one of the settings under `configs:`, recreate the containers that use them:

```bash
cd ~/zabbix && docker compose up --detach --force-recreate clickhouse otelcol envoy
```

To update Zabbix within 8.0, change `ZABBIX_VERSION` in the file `~/zabbix/.env` (`nano ~/zabbix/.env`). For the other
programs, change the version at the end of their `image:` line in `docker-compose.yml`. Then:

```bash
cd ~/zabbix &&
docker compose pull &&
docker compose up --detach --wait --wait-timeout 300 &&
echo "OK: updated and running" ||
echo "FAILED: stopped at the error above" >&2
```

## Make a backup

This saves the whole Ubuntu with the lab in it to one file. Stop the lab first. In **PowerShell**:

```powershell
wsl --shutdown
wsl --export Ubuntu-26.04 "$env:USERPROFILE\zabbix-lab-backup.tar"
```

## Start again from zero

**This deletes all data in Zabbix.** The block does nothing until you type `DELETE`:

```bash
( cd ~/zabbix &&
  ls -d ~/postgresql/18/pgdata ~/clickhouse_data &&
  read -r -p 'Type DELETE to erase all data in these two folders: ' answer &&
  [ "$answer" = DELETE ] &&
  docker compose down &&
  sudo rm --recursive --force ~/postgresql/18/pgdata &&
  sudo find ~/clickhouse_data -mindepth 1 -delete ) &&
echo "OK: lab data deleted. Continue with step 4" ||
echo "STOPPED: not confirmed, or an error above" >&2
```

Then repeat steps [4](4-create-the-databases.md) and [5](5-start-zabbix.md).

## Remove everything

**This deletes the whole Ubuntu, with everything you ever stored in it.** There is no confirmation and no undo. In
**PowerShell**:

```powershell
wsl --unregister Ubuntu-26.04
```
