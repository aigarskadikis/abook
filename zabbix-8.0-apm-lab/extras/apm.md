# Exploring APM

[Start](../README.md)

APM (*application performance monitoring*) shows what happens inside an application. This lab watches its own website, so you
can practise on real data.

| Signal | Answers | Look in |
|---|---|---|
| **Traces** | How long did this one request take, and where? | *APM → Traces* |
| **Metrics** | How many, how often, how much in total? | *APM → Metrics* |
| **Logs** | What exactly happened? | *APM → Logs* |

## Create something to look at

**A warning and an error in the database.** Nothing is read or changed. The second command prints an error on purpose:

```bash
docker exec pg18ts psql --username postgres --command 'DO $$ BEGIN RAISE WARNING $m$telemetry test: sample warning$m$; END $$'
```

```bash
docker exec pg18ts psql --username postgres --command 'SELECT 1/0 AS telemetry_test'
```

**A visitor who looks for secrets.** This asks the website for a file that must never be public:

```bash
curl --insecure --silent --output /dev/null --write-out 'HTTP %{http_code}\n' https://localhost/.env
```

Wait 15 seconds, then find all three in *APM → Logs*.

## What problems look like

| Problem | In the traces | In the logs of `nginx` |
|---|---|---|
| Website is down | status 503, flag `UF` | nothing |
| Website is too slow | status 504, flag `UT` | 499 |
| The user gave up waiting | flag `DC` or `DR` | 499 |
| Slow page because of the database | long `egress` span | 200, and slow queries in the logs of `postgresql` at the same second |
| Slow page because of PHP | long `egress` span | 200, and PostgreSQL is quiet |
| Someone is scanning you | odd addresses such as `/.git/config` | many 403 and 404 answers |

* Don't rely on the word *Error* in a trace. A closed page is not marked as one. Look at the status code and the flag.
* A failed Zabbix login still has the status 200.
* All visitors have the same address, because WSL hides the real one.

## A ready-made example: host `APM lab`

The file `apm-lab-host.yaml` contains a host that finds pages, addresses, failure types and services **by itself** and creates items
and triggers for them.

1. In Zabbix, open *Data collection → Hosts* and click *Import*.
2. Choose `lab-files\apm-lab-host.yaml` from the folder of this guide, and import it.
3. Click around in Zabbix for a few minutes, then open *Monitoring → Latest data* and filter for the host `APM lab`.

Its limits are macros named `{$APM.…}` on the host. If you use [your own certificate](own-certificate.md), add your name to
`{$APM.URL.MATCHES}`, otherwise its pages are ignored.

## Build your own

An item of the type **Telemetry query** runs a query on this data. It can filter, group, count, and calculate averages and
percentiles. You can use the result in graphs, triggers and dashboards.

A query that groups by a field can also feed low-level discovery. Example: one item for each Zabbix page.

1. **Item**, type *Telemetry query*: signal *Logs*, column `LogAttributes` / `zabbix.action`, function *count*, filter
   `ServiceName` = `nginx`.
2. **Discovery rule**, type *Dependent item*: macro `{#ACTION}` = `$['LogAttributes.zabbix.action']`
3. **Item prototype**, type *Dependent item*, preprocessing *JSONPath*:
   `$[?(@['LogAttributes.zabbix.action']=='{#ACTION}')].count.first()`, custom on fail: set value to `0`

Good to know:

* Use a time shift of 30 to 60 seconds. The newest data is always incomplete.
* Discover only fields with few different values. A scanner can invent thousands of addresses.
* Durations are in nanoseconds: multiply by `0.000000001` to get seconds.

Ideas for a dashboard: a honeycomb with one cell per Zabbix page, a gauge for users who gave up, or a list of the slowest pages.
