# 4. Create the databases

[Start](README.md) · back: [3. Prepare the lab](3-prepare-the-lab.md) · next: [5. Start Zabbix](5-start-zabbix.md)

Zabbix uses two databases: **PostgreSQL** for its settings and measurements, and **ClickHouse** for logs and traces.
All blocks on this page go into **Ubuntu**. Do them in order, and only continue after `OK`.

**1. Start the two databases.** The first time, Docker downloads them. The block waits until both are ready:

```bash
cd ~/zabbix &&
[ -d ~/postgresql/18/log ] && [ -d ~/otelcol/storage ] &&
docker compose up --detach --wait --wait-timeout 300 pg18ts clickhouse &&
echo "OK: both databases are running" ||
echo "FAILED: stopped at the error above, or the data folders from step 3 are missing" >&2
```

**2. Download the Zabbix source.** It contains the scripts that create the tables:

```bash
( . ~/zabbix/.env && SRC=zabbix-${ZABBIX_VERSION:?} &&
  mkdir --parents ~/zabbix-src && cd ~/zabbix-src &&
  { [ -s "$SRC.tar.gz" ] ||
    { curl --fail --location --output "$SRC.tar.gz.part" "https://cdn.zabbix.com/zabbix/sources/stable/${ZABBIX_VERSION%.*}/$SRC.tar.gz" &&
      mv "$SRC.tar.gz.part" "$SRC.tar.gz"; }; } &&
  tar --extract --gzip --file "$SRC.tar.gz" "$SRC/database/postgresql" "$SRC/database/clickhouse" ) &&
echo "OK: Zabbix source is ready" ||
echo "FAILED: stopped at the error above" >&2
```

**3. Create the Zabbix user and an empty database** in PostgreSQL:

```bash
( cd ~/zabbix && . ./.env &&
  docker exec --interactive pg18ts psql --quiet --set ON_ERROR_STOP=1 --username postgres --set pw="${ZBX_DB_PASSWORD:?}" ) <<'SQL' &&
SELECT 'CREATE ROLE zabbix LOGIN'
  WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zabbix') \gexec
ALTER ROLE zabbix PASSWORD :'pw';
SELECT 'CREATE DATABASE "zabbixDB" OWNER zabbix ENCODING ''UTF8'' TEMPLATE template0'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'zabbixDB') \gexec
\c "zabbixDB"
CREATE EXTENSION IF NOT EXISTS timescaledb CASCADE;
SQL
echo "OK: the empty database is ready" ||
echo "FAILED: stopped at the error above" >&2
```

**4. Fill it** with the Zabbix tables and templates. It takes about a minute. If the tables already exist, that part is skipped:

```bash
( set -o pipefail
  . ~/zabbix/.env &&
  cd ~/zabbix-src/zabbix-${ZABBIX_VERSION:?}/database/postgresql &&
  ls schema.sql images.sql data.sql timescaledb/schema.sql >/dev/null &&
  { docker exec pg18ts psql --quiet --username zabbix --dbname zabbixDB --command 'SELECT 1 FROM dbversion' >/dev/null 2>&1 ||
  cat schema.sql images.sql data.sql |
    docker exec --interactive --env PGOPTIONS=--client-min-messages=error pg18ts \
      psql --quiet --set ON_ERROR_STOP=1 --single-transaction --username zabbix --dbname zabbixDB >/dev/null; } &&
  docker exec --interactive --env PGOPTIONS=--client-min-messages=error pg18ts \
    psql --quiet --set ON_ERROR_STOP=1 --single-transaction --username zabbix --dbname zabbixDB < timescaledb/schema.sql ) &&
echo "OK: the Zabbix database is filled" ||
echo "FAILED: stopped at the error above" >&2
```

**5. Create the tables in ClickHouse:**

```bash
( cd ~/zabbix && . ./.env &&
  bash ~/zabbix-src/zabbix-${ZABBIX_VERSION:?}/database/clickhouse/otel_all.sh \
    --server http://127.0.0.1:8123 --db zabbix --user zabbix --password "${CH_PASSWORD:?}" ) &&
echo "OK: ClickHouse tables are ready" ||
echo "FAILED: stopped at the error above" >&2
```

**6. Apply the PostgreSQL settings.** They fit its memory use to a PC and switch on the logs that Zabbix will show you.
[What they do](extras/tuning.md)

```bash
docker exec pg18ts install --directory --owner postgres --group postgres --mode 0750 /var/lib/postgresql/data/log &&
docker exec --interactive pg18ts psql --quiet --set ON_ERROR_STOP=1 --username postgres < ~/zabbix/postgresql-settings.sql &&
docker restart pg18ts &&
timeout 120 bash -c 'until docker exec pg18ts pg_isready --host 127.0.0.1 --username postgres --quiet; do sleep 2; done' &&
echo "OK: PostgreSQL is set up and running" ||
echo "FAILED: stopped at the error above" >&2
```

**7. Check the result:**

```bash
docker exec pg18ts psql --username zabbix --dbname zabbixDB --no-align --tuples-only --command "SELECT 'dbversion '||mandatory FROM dbversion" &&
docker exec pg18ts psql --username zabbix --dbname zabbixDB --no-align --tuples-only --command "SELECT 'hypertables '||count(*) FROM timescaledb_information.hypertables" &&
( cd ~/zabbix && . ./.env &&
  curl --silent --show-error --fail --user "zabbix:${CH_PASSWORD:?}" http://127.0.0.1:8123 \
    --data-binary "SELECT 'clickhouse tables ' || toString(count()) FROM system.tables WHERE database='zabbix'" ) &&
echo "OK: compare the three numbers with the guide" ||
echo "FAILED: stopped at the error above" >&2
```

You should see:

```
dbversion 8000000
hypertables 10
clickhouse tables 6
```

Next: [5. Start Zabbix](5-start-zabbix.md)
