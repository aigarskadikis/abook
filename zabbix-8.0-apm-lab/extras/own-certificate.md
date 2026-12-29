# Your own certificate

[Start](../README.md)

With a certificate from a real authority, the browser warning disappears. You need a certificate for a name you own, such as
`lab.example.com` or `*.example.com`.

## 1. Tell Windows the name

The name must lead to your own PC. Open Notepad **as Administrator**, open `C:\Windows\System32\drivers\etc\hosts` (show *All
files*) and add this line with your name:

```
127.0.0.1 lab.example.com
```

## 2. Convert a .pfx file

Skip this if you already have two text files, a certificate and a key. Otherwise put your `.pfx` file in `C:\Temp` and change
the first line. In **Ubuntu**:

```bash
PFX=/mnt/c/Temp/certificate.pfx
mkdir --parents ~/certs && cd ~/certs && [ -s "$PFX" ] &&
( read -r -s -p 'Password of the .pfx file: ' PFX_PASS && echo && export PFX_PASS &&
  umask 077 &&
  openssl pkcs12 -in "$PFX" -passin env:PFX_PASS -clcerts -nokeys -out own.pem &&
  openssl pkcs12 -in "$PFX" -passin env:PFX_PASS -cacerts -nokeys -out ca.pem &&
  openssl pkcs12 -in "$PFX" -passin env:PFX_PASS -nocerts -noenc -out key.pem &&
  cat own.pem ca.pem > cert.pem ) &&
echo "OK: ~/certs/cert.pem and ~/certs/key.pem are ready" ||
echo "FAILED: file not found, wrong password, or see the error above" >&2
```

If the error says `unsupported`, the file uses old encryption. Export it again from Windows with *AES256-SHA256*.

## 3. Install it

If you have text files, change the first two lines. The certificate file must contain your certificate first, then the
intermediate ones. The key must not have a password. The certificate in use is replaced only if the two files belong together:

```bash
CRT=~/certs/cert.pem
KEY=~/certs/key.pem
cd ~/zabbix/ssl &&
CRT_PUB=$(openssl x509 -in "$CRT" -noout -pubkey) &&
KEY_PUB=$(openssl pkey -in "$KEY" -passin pass: -pubout) &&
[ "$CRT_PUB" = "$KEY_PUB" ] &&
cp ssl.crt ssl.crt.bak && cp ssl.key ssl.key.bak &&
cat "$CRT" > ssl.crt && cat "$KEY" > ssl.key &&
openssl x509 -in ssl.crt -noout -subject -enddate &&
echo "OK: certificate installed" ||
echo "FAILED: a file is missing or unreadable, or the two do not belong together" >&2
```

## 4. Load it

Only if the lab is running:

```bash
cd ~/zabbix &&
docker compose restart z00web envoy &&
echo "OK: restarted" ||
echo "FAILED: stopped at the error above" >&2
```

Open `https://lab.example.com/` with your name. Repeat steps 2 to 4 when you renew the certificate.

To go back to the self-signed one, remove yours, repeat the certificate block of
[step 3 of the guide](../3-prepare-the-lab.md#create-the-certificate), then step 4 here:

```bash
rm ~/zabbix/ssl/ssl.crt ~/zabbix/ssl/ssl.key
```
