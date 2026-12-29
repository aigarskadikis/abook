# How it works

[Start](../README.md)

## The containers

| Container | What it is | Address | Reachable from Windows |
|---|---|---|---|
| `envoy` | The entrance. Receives every browser request and measures it | `10.88.2.81` | `localhost:443`, `:80`, `:10000` |
| `z00web` | The Zabbix website (NGINX and PHP) | `10.88.2.80` | only through `envoy` |
| `z00pg` | The Zabbix server. Collects, checks, alerts | `10.88.2.100` | `localhost:30051` |
| `z00proxy` | A Zabbix proxy named `otlp`. Receives all logs, traces and metrics | `10.88.2.101` | no |
| `pg18ts` | PostgreSQL 18 with TimescaleDB. Settings and measurements | `10.88.74.18` | `localhost:7418` |
| `clickhouse` | ClickHouse. Logs, traces and metrics for the APM menu | `10.88.2.4` | `localhost:8123`, `:9000` |
| `otelcol` | OpenTelemetry Collector. Gathers logs and traces and passes them on | on the Linux host | no |

## The way of a request

```
Browser ──HTTPS──► envoy ──HTTPS──► z00web ──► pg18ts
                     │                │           │
                  traces,          web logs   database logs
                  metrics             │           │
                     └──────────► otelcol ◄───────┘
                                      │
                                  z00proxy ──► clickhouse ──► APM menu in Zabbix
```

* `envoy` encrypts again on the way to `z00web`. Zabbix marks its login cookie as *secure* only if the request arrives as HTTPS.
* If `envoy` is down, so is the website. Only from inside Ubuntu, you can still test it directly:
  `curl --insecure --head https://10.88.2.80:8443/`
* A trace has two parts, called *spans*: `ingress` is what you waited for, `egress` is what the website needed.

## Where the data is

| Folder in Ubuntu | Content |
|---|---|
| `~/zabbix` | Description of the lab, passwords (`.env`), certificate, modules |
| `~/postgresql/18` | PostgreSQL data and logs |
| `~/clickhouse_data` | ClickHouse data. Logs and traces are deleted after 31 days |
| `~/otelcol` | Waiting room for logs that could not be delivered yet |

The containers themselves hold no data. You can delete and recreate them at any time.

## Memory

| Container | Roughly |
|---|---|
| `pg18ts` | 1 GB, plus a little for each connection |
| `clickhouse` | at most a quarter of the WSL memory, about 2 GB |
| `z00pg` | 0.9 GB |
| the others | up to 0.3 GB each |

## The proxy `otlp`

In Zabbix 8.0, a proxy receives the APM data, not the server. This one does little else, so most of its processes are
switched off in `docker-compose.yml`. Don't assign hosts with agent or SNMP items to it.

`after-run.py` also creates the host `otlp health`, which watches the proxy from the inside. If the proxy dies, the host
*Zabbix server* raises the alarm.

`./after-run.py --envoy-host` adds a host `Envoy` with the official Zabbix templates for it. The APM menu doesn't need it.
