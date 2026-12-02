# Real-life example: flipping real Zabbix items

The [README](README.md) uses two made-up items, `firstKey` and `secondKey`.
This page uses the keys of real Zabbix items instead: a simple `icmpping`
and an nginx check whose key has parameters, double quotes and user macros.

## The command

```
./psswitch.py -z 192.168.88.18 -p 30051 -s newhost2 --first-key 'net.tcp.service[http,"{$NGINX.STUB_STATUS.HOST}","{$NGINX.STUB_STATUS.PORT}"]' --second-key icmpping
```

| Part | Meaning |
|---|---|
| `-z 192.168.88.18 -p 30051` | The Zabbix server (or proxy) and its trapper port |
| `-s newhost2` | The Zabbix host that owns both items |
| `--first-key 'net.tcp.service[...]'` | The nginx check: ✕ Cross sends 0 (down), □ Square sends 1 (up) |
| `--second-key icmpping` | The ping check: ○ Circle sends 0 (down), △ Triangle sends 1 (up) |

Both items must be of type **Zabbix trapper** on `newhost2`, or Zabbix rejects
the values.

## What it looks like

```
Sending to 192.168.88.18:30051 as host 'newhost2': Cross/Square -> net.tcp.service[http,"{$NGINX.STUB_STATUS.HOST}","{$NGINX.STUB_STATUS.PORT}"], Circle/Triangle -> icmpping. Ctrl+C to quit.
[psx2] Cross -> net.tcp.service[http,"{$NGINX.STUB_STATUS.HOST}","{$NGINX.STUB_STATUS.PORT}"] = 0
[ds4] Square -> net.tcp.service[http,"{$NGINX.STUB_STATUS.HOST}","{$NGINX.STUB_STATUS.PORT}"] = 1
[ds3] Circle -> icmpping = 0
[psx1] Triangle -> icmpping = 1
```

Yes, you just took down a web server check with a PS1 and brought it back with
a PS4. Any controller can flip any switch.

## Three rules for keys like this

1. **Copy the key exactly as it's written in the item's settings in Zabbix.**
   Zabbix compares keys letter by letter, like a very strict spelling teacher.
2. **Don't replace macros with their values.** If the item key in Zabbix says
   `{$NGINX.STUB_STATUS.HOST}`, send `{$NGINX.STUB_STATUS.HOST}`, not
   `localhost`. The server matches the key *before* it fills in macros. So
   `net.tcp.service[http,"localhost","80"]` is a different key and gets
   rejected, even if the macros work out to exactly those values.
3. **Put the key in single quotes `'...'` in the terminal.** Without them, the
   shell gets creative: it treats `$NGINX` as a variable, replaces it with
   nothing, and eats the double quotes. Single quotes pass everything through
   untouched.

The script does the rest. It escapes the double quotes for `zabbix_sender`, so
the key reaches Zabbix exactly as you typed it.

## If Zabbix says no

```
FAILED host=newhost2 key=icmpping value=0 (zabbix_sender exit 2): Response from "192.168.88.18:30051": "processed: 0; failed: 1; total: 1; ..."
```

The server heard you but has no trapper item with that key on that host. Go
through the three rules above, and check that the item type is **Zabbix
trapper**, not Simple check or Zabbix agent.
