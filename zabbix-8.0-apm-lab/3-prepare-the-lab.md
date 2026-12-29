# 3. Prepare the lab

[Start](README.md) · back: [2. Install Docker](2-install-docker.md) · next: [4. Create the databases](4-create-the-databases.md)

## Copy the files into Linux

1. In **File Explorer**, open the folder of this guide: the one that contains `README.md` and `lab-files`.
2. Click the address bar, type `wsl -d Ubuntu-26.04` and press `Enter`. Ubuntu opens in this folder.
3. Paste this. `~` is your Linux home folder, like `%USERPROFILE%`:

```bash
ls lab-files/docker-compose.yml &&
mkdir --parents ~/zabbix/modules ~/zabbix/ssl &&
cp --recursive lab-files/. ~/zabbix/ &&
cd ~/zabbix &&
sed --in-place 's/\r$//' .env.example after-run.py docker-compose.yml postgresql-settings.sql &&
chmod +x after-run.py &&
echo "OK: the files are in ~/zabbix" ||
echo "FAILED: is this the folder that contains lab-files? See the error above" >&2
```

From now on it doesn't matter which folder you are in.

## Create the passwords

This generates random passwords for the databases and takes the time zone from Windows. You don't need to remember them:
they are stored in the file `~/zabbix/.env`, together with the Zabbix version. An existing file is kept.

```bash
cd ~/zabbix &&
PG=$(openssl rand -hex 12) && ZBX=$(openssl rand -hex 12) && CH=$(openssl rand -hex 12) &&
TIMEZONE=$(timedatectl show --property Timezone --value) &&
{ [ -s .env ] ||
  { sed --expression "s|change-me-pg|$PG|" --expression "s|change-me-zabbix|$ZBX|" \
        --expression "s|change-me-clickhouse|$CH|" --expression "s|change-me-timezone|$TIMEZONE|" \
        .env.example > .env.new &&
    mv .env.new .env; }; } &&
chmod 600 .env &&
! grep 'change-me' .env &&
docker compose config --quiet &&
echo "OK: passwords are created" ||
echo "FAILED: stopped at the error above" >&2
```

## Create the data folders

The databases keep their data in your home folder. Two folders must belong to the internal users of the containers.
These users have only a number, `70` and `10001`, because Ubuntu itself doesn't know them:

```bash
mkdir --parents ~/postgresql/18 ~/clickhouse_data &&
sudo mkdir --parents ~/postgresql/18/log ~/otelcol/storage &&
sudo chown 70:70 ~/postgresql/18/log &&
sudo chown 10001:10001 ~/otelcol/storage &&
sudo chmod 0750 ~/postgresql/18/log ~/otelcol/storage &&
echo "OK: data folders are ready" ||
echo "FAILED: stopped at the error above" >&2
```

## Create the certificate

Zabbix is served over HTTPS, so it needs a certificate. This one is self-signed. The block can take a minute:

```bash
cd ~/zabbix/ssl &&
{ { [ -s ssl.crt ] && [ -s ssl.key ]; } ||
  openssl req -x509 -newkey rsa:2048 -noenc -sha256 -days 825 \
    -keyout ssl.key -out ssl.crt \
    -subj "/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "extendedKeyUsage=serverAuth"; } &&
{ [ -s dhparam.pem ] || openssl dhparam -out dhparam.pem 2048; } &&
chmod 644 ssl.crt ssl.key dhparam.pem &&
openssl x509 -in ssl.crt -noout -subject -enddate &&
echo "OK: the certificate is ready" ||
echo "FAILED: stopped at the error above" >&2
```

Next: [4. Create the databases](4-create-the-databases.md)
