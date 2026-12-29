# 5. Start Zabbix

[Start](README.md) · back: [4. Create the databases](4-create-the-databases.md) · next: [6. Daily use](6-daily-use.md)

## Start all containers

In **Ubuntu**. The first time, this downloads the rest. The block first checks that steps 3 and 4 are complete:

```bash
cd ~/zabbix &&
ls ssl/ssl.crt ssl/ssl.key ssl/dhparam.pem &&
[ "$(docker exec pg18ts psql --username zabbix --dbname zabbixDB --no-align --tuples-only --command 'SELECT count(*) FROM timescaledb_information.hypertables')" -ge 10 ] &&
docker compose up --detach --wait --wait-timeout 300 &&
echo "OK: all containers are running" ||
echo "FAILED: stopped at the error above, or step 3 or 4 is not complete" >&2
```

## Finish the setup

This small script logs in to Zabbix and connects it to the logs and traces. It also sets your lists to 500 rows per page:

```bash
cd ~/zabbix && ./after-run.py
```

It worked if the last line is `Request through Envoy seen by Zabbix`. The first time, `not configured`, `not registered` and a
warning about missing PostgreSQL logs are normal: the script fixes what it finds, and the logs arrive a little later. If you see
a line with `ERROR`, wait a minute and run it again: that is safe.

## Log in

Open **<https://localhost/>** in your Windows browser.

1. The browser warns about the certificate, because you signed it yourself. Choose *Advanced* → *Continue*.
   ([Use a real one](extras/own-certificate.md))
2. Log in with user name `Admin` (capital A) and password `zabbix`.
3. Change the password right away: *User settings → Profile → Change password*.

## Look around

Click through a few pages, wait 15 seconds, then open the **APM** menu:

| Page | What you see |
|---|---|
| *APM → Traces* | Every page you just opened, and how long it took |
| *APM → Logs* | Messages of the web server (`nginx`), the entrance (`envoy-proxy`) and the database (`postgresql`) |
| *APM → Metrics* | Counters of the entrance, names start with `envoy_` |

Now cause a slow database query on purpose. It does nothing but wait for one second:

```bash
docker exec pg18ts psql --username postgres --command "SELECT pg_sleep(1)"
```

About 10 seconds later, *APM → Logs* shows it for the service `postgresql`, with its duration. More ideas:
[Exploring APM](extras/apm.md)

Next: [6. Daily use](6-daily-use.md)
