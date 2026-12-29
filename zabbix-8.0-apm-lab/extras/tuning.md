# Tuning

[Start](../README.md)

Everything here is already applied when you follow the guide. Read on if you want to know what it does, or change it.

## PostgreSQL

The settings are in `~/zabbix/postgresql-settings.sql`.

| Group | Effect |
|---|---|
| Memory | 1 GB of cache (`shared_buffers`), 200 connections. Fits a PC with 16 GB of RAM |
| WAL and checkpoints | Fewer writes to your SSD |
| Autovacuum | Cleans up in small steps, with little CPU |
| Logging | Queries slower than 0.5 s, long lock waits and large temporary files are logged, together with the query plan. The logs of the last 7 days are kept |
| `synchronous_commit = off` | Faster. If the PC crashes, the last half second of data may be lost, but the database stays intact |

With more RAM, raise `shared_buffers` to about a quarter, and `effective_cache_size` to about half to three quarters, of the
memory that WSL has. Edit the file, then apply it:

```bash
docker exec --interactive pg18ts psql --quiet --set ON_ERROR_STOP=1 --username postgres < ~/zabbix/postgresql-settings.sql &&
docker restart pg18ts &&
echo "OK: applied" ||
echo "FAILED: stopped at the error above" >&2
```

Check the values in use:

```bash
docker exec pg18ts psql --username postgres \
  --command "SELECT count(*) AS pending_restart FROM pg_settings WHERE pending_restart" \
  --command "SHOW shared_buffers"
```

`pending_restart` must be `0`.

## ClickHouse

Its settings are at the end of `~/zabbix/docker-compose.yml`, under `configs:`.

| Setting | Effect |
|---|---|
| `ch_low_memory` | At most a quarter of the WSL memory. Without it, ClickHouse may take 90% |
| `ch_low_disk_writes` | Switches off most of its internal logs, to save your SSD |
| `ch_idle_cpu`, `ch_idle_cpu_users` | Fewer wake-ups, so an idle lab needs almost no CPU |
| `ch_docker_related_config` | Uses IPv4 only |

After a change:

```bash
cd ~/zabbix && docker compose up --detach --force-recreate clickhouse
```

## Memory for WSL

WSL may use half of the RAM of the PC. To change that, create the file `%USERPROFILE%\.wslconfig` in Windows, for example with
Notepad, and run `wsl --shutdown` in PowerShell afterwards:

```
[wsl2]
memory=10GB
```

Less than 8 GB is too little for this lab.
