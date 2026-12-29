# Install without internet

[Start](../README.md)

Prepare everything on a PC with internet, and carry it over. Both PCs need Ubuntu and Docker (steps
[1](../1-install-ubuntu.md) and [2](../2-install-docker.md)), and the program `lz4`. Installing these needs internet once:

```bash
sudo apt install --yes lz4
```

## On the PC with internet

First do the first two blocks of [step 3](../3-prepare-the-lab.md): copy the files and create the passwords. The list of
containers and the Zabbix version come from there.

**1. Download the containers:**

```bash
mkdir --parents ~/zabbix-offline && cd ~/zabbix &&
docker compose pull &&
docker compose config --images > ~/zabbix-offline/images.txt &&
echo "OK: all containers downloaded" ||
echo "FAILED: stopped at the error above" >&2
```

**2. Pack them** into one file of about 750 MB:

```bash
cd ~/zabbix-offline && [ -s images.txt ] &&
( set -o pipefail; docker save $(cat images.txt) | lz4 --compress --stdout > images.tar.lz4.part ) &&
mv images.tar.lz4.part images.tar.lz4 &&
echo "OK: images.tar.lz4 written" ||
echo "FAILED: stopped at the error above" >&2
```

**3. Download the Zabbix source**, and write checksums so that a copy error on the way is noticed:

```bash
( . ~/zabbix/.env && SRC=zabbix-${ZABBIX_VERSION:?} &&
  cd ~/zabbix-offline &&
  curl --fail --location --output "$SRC.tar.gz.part" "https://cdn.zabbix.com/zabbix/sources/stable/${ZABBIX_VERSION%.*}/$SRC.tar.gz" &&
  mv "$SRC.tar.gz.part" "$SRC.tar.gz" &&
  sha256sum "$SRC.tar.gz" images.tar.lz4 > SHA256SUMS ) &&
echo "OK: source and checksums written" ||
echo "FAILED: stopped at the error above" >&2
```

Copy the folder `zabbix-offline` to a USB stick with File Explorer (*Linux* → *Ubuntu-26.04* → *home* → your name), together with
this guide.

## On the PC without internet

Copy `zabbix-offline` into the Linux home folder there, then:

```bash
cd ~/zabbix-offline &&
sha256sum --check SHA256SUMS &&
( set -o pipefail; lz4 --decompress --stdout images.tar.lz4 | docker load ) &&
mkdir --parents ~/zabbix-src &&
cp zabbix-[0-9]*.tar.gz ~/zabbix-src/ &&
echo "OK: everything is loaded" ||
echo "FAILED: stopped at the error above" >&2
```

Continue with [step 3](../3-prepare-the-lab.md). Nothing is downloaded any more.
