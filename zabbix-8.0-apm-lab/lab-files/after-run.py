#!/usr/bin/env python3
"""First-run configuration of Zabbix through its API:

  1. APM data source (Administration -> Data sources -> APM) = ClickHouse
  2. passive proxy "otlp" (container z00proxy) with APM data collection enabled
  3. host "otlp health" with the template "Zabbix proxy health", monitored by the proxy itself
  4. user "Admin": "Rows per page" = 500 in the profile (Zabbix default: 50)
  5. only with --envoy-host: host "Envoy" with the Envoy templates, monitored by that proxy
     (items and triggers; the APM menu works without it)

Run after "docker compose up --detach". Safe to run again: it only writes when something is wrong.

  ./after-run.py            check, then install or overwrite the configuration if needed
  ./after-run.py --check    check only, change nothing
  ./after-run.py --force    overwrite even if the configuration is already correct

The ClickHouse password is CH_PASSWORD from the environment or from .env (next to this script, then ~/zabbix/.env).
Exit codes: 0 = correct, 1 = --check found a wrong configuration, 2 = error.
"""

import argparse
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

# Values from docker-compose.yml
APM_URL = "http://10.88.2.4:8123"           # ClickHouse as seen from the z00web container
CLICKHOUSE_URL = "http://127.0.0.1:8123"    # the same ClickHouse as seen from this host
DATABASE = "zabbix"
DB_USER = "zabbix"
SERVICE = "postgresql"                      # service.name set by otelcol
ENVOY_SERVICE = "envoy-proxy"               # service.name set by Envoy
ENVOY_PROBE = "http://127.0.0.1:10000/index.php"  # login page: answered by PHP through Envoy and NGINX

PROXY = {
    "name": "otlp",                         # ZBX_HOSTNAME of the container z00proxy
    "operating_mode": 1,                    # passive: the server connects to the proxy
    "address": "10.88.2.101",
    "port": "10051",
}
# Hosts monitored by the proxy. The health template uses internal items, so the host needs no interface:
# the proxy must monitor this host itself, otherwise the items would describe the server.
PROXY_HOST = {
    "host": "otlp health",
    "group": "Zabbix servers",
    "templates": ["Zabbix proxy health"],
    "macros": [],
    "triggers": [],
}
ENVOY_HOST = {
    "host": "Envoy",
    "group": "Applications",
    "templates": ["Envoy Proxy by OTLP", "Envoy Proxy by HTTP"],
    "macros": [{"macro": "{$ENVOY.URL}", "value": "http://10.88.2.81:9901"}],
    # The template's own "no data" trigger uses an item that falls back to 0, so it stays silent when spans stop.
    "triggers": [{
        "description": "Envoy: no spans for 5 minutes",
        "expression": "max(/Envoy/envoy.otlp.span.downstream.total,5m)=0",
        "priority": 3,
    }],
}

PROFILE_USER = "Admin"                      # the user whose profile is set, also if --user logs in as someone else
ROWS_PER_PAGE = 500                         # Zabbix default: 50

LOOPBACK = ("127.0.0.1", "localhost", "::1")


class Failure(Exception):
    pass


class ApiError(Failure):
    pass


def read_ch_password(env_file):
    """CH_PASSWORD from the environment, or from the first .env file found."""
    if os.environ.get("CH_PASSWORD"):
        return os.environ["CH_PASSWORD"]
    files = [env_file] if env_file else [Path(__file__).resolve().parent / ".env", Path.home() / "zabbix/.env"]
    for path in files:
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            key, separator, value = line.strip().partition("=")
            if not separator or key.strip() != "CH_PASSWORD":
                continue
            value = value.strip()
            if value[:1] in ("'", '"'):
                value = value[1:].partition(value[0])[0]
            else:
                value = value.partition(" #")[0].rstrip()
            if value:
                return value
        raise Failure(f"CH_PASSWORD is missing or empty in {path}")
    raise Failure("no .env file found: use --env-file, or set CH_PASSWORD in the environment")


class Zabbix:
    def __init__(self, url, insecure):
        self.url = url
        self.token = None
        self.context = ssl.create_default_context()
        # The lab certificate is never valid for 127.0.0.1, so it is not checked on loopback.
        if insecure or urllib.parse.urlsplit(url).hostname in LOOPBACK:
            self.context.check_hostname = False
            self.context.verify_mode = ssl.CERT_NONE

    def call(self, method, params):
        headers = {"Content-Type": "application/json-rpc"}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        body = json.dumps({"jsonrpc": "2.0", "method": method, "params": params, "id": 1}).encode()
        request = urllib.request.Request(self.url, body, headers)
        with urllib.request.urlopen(request, timeout=30, context=self.context) as response:
            answer = json.load(response)
        if "error" in answer:
            raise ApiError(f"{method}: {answer['error']['message']} {answer['error']['data']}")
        return answer["result"]

    def wait(self, seconds):
        """Wait until the frontend answers. It needs a while after "docker compose up"."""
        deadline = time.monotonic() + seconds
        while True:
            try:
                return self.call("apiinfo.version", [])
            except (OSError, ValueError, ApiError) as error:
                if time.monotonic() >= deadline:
                    raise Failure(f"Zabbix API {self.url} does not answer: {error}") from error
                time.sleep(2)


def check_clickhouse(password):
    """Log in to ClickHouse directly, so that a wrong password is never written to Zabbix."""
    query = f"SELECT count() FROM {DATABASE}.otel_logs WHERE ServiceName = '{SERVICE}'"
    request = urllib.request.Request(
        f"{CLICKHOUSE_URL}/?{urllib.parse.urlencode({'query': query})}",
        headers={"X-ClickHouse-User": DB_USER, "X-ClickHouse-Key": password},
    )
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return int(response.read())
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace").strip().splitlines()
        raise Failure(f"ClickHouse refused the query: {detail[0][:200] if detail else error}") from error
    except OSError as error:
        raise Failure(f"ClickHouse {CLICKHOUSE_URL} does not answer: {error}") from error


def apm_problems(zabbix, wanted):
    """Compare the stored configuration, then use it. The API never returns the stored password."""
    current = zabbix.call("settings.get", {"output": ["apm_global_db"]})["apm_global_db"]
    if str(current["status"]) != "1":
        return ["not configured"]
    problems = [
        f"{key}: is '{current.get(key)}', must be '{value}'"
        for key, value in wanted.items()
        if key != "password" and str(current.get(key)) != str(value)
    ]
    if not problems:
        try:
            latest_log(zabbix)
        except ApiError as error:
            problems.append(f"Zabbix cannot read ClickHouse, the stored password may be wrong ({error})")
    return problems


def latest_log(zabbix, service=SERVICE):
    """Newest log record of a service in the last 24 hours, read through the APM data source."""
    now = int(time.time())
    rows = zabbix.call("apmlog.get", {
        "time_from": now - 86400,
        "time_till": now + 60,
        "filter": {"service_name": service},
        "output": ["timestamp", "severity_text", "body"],
        "sortfield": "timestamp",
        "sortorder": "DESC",
        "limit": 1,
    })
    return rows[0] if rows else None


def get_proxy(zabbix):
    rows = zabbix.call("proxy.get", {
        "output": ["proxyid", "name", "operating_mode", "address", "port", "state"],
        "selectApm": ["data_collection_status"],
        "filter": {"name": PROXY["name"]},
    })
    return rows[0] if rows else None


def proxy_problems(zabbix):
    proxy = get_proxy(zabbix)
    if not proxy:
        return ["not registered"]
    problems = [
        f"{key}: is '{proxy[key]}', must be '{value}'"
        for key, value in PROXY.items() if str(proxy[key]) != str(value)
    ]
    if str(proxy["apm"]["data_collection_status"]) != "1":
        problems.append("APM data collection is disabled")
    return problems


def write_proxy(zabbix):
    # APM collection is off by default. Without it the proxy never opens port 4317.
    params = {**PROXY, "apm": {"data_collection_status": 1}}
    proxy = get_proxy(zabbix)
    if proxy:
        zabbix.call("proxy.update", {"proxyid": proxy["proxyid"], **params})
    else:
        zabbix.call("proxy.create", params)


def get_host(zabbix, name):
    rows = zabbix.call("host.get", {
        "output": ["hostid", "host", "monitored_by", "proxyid"],
        "selectParentTemplates": ["templateid", "host"],
        "selectMacros": ["hostmacroid", "macro", "value"],
        "filter": {"host": name},
    })
    return rows[0] if rows else None


def missing_triggers(zabbix, spec):
    return [trigger for trigger in spec["triggers"] if not zabbix.call("trigger.get", {
        "output": ["triggerid"], "host": spec["host"], "filter": {"description": trigger["description"]},
    })]


def host_problems(zabbix, spec):
    host = get_host(zabbix, spec["host"])
    if not host:
        return ["not created"]
    proxy = get_proxy(zabbix)
    problems = []
    if not proxy or host["monitored_by"] != "1" or host["proxyid"] != proxy["proxyid"]:
        problems.append(f"not monitored by proxy {PROXY['name']}")
    linked = {template["host"] for template in host["parentTemplates"]}
    problems += [f"template '{name}' is not linked" for name in spec["templates"] if name not in linked]
    current = {macro["macro"]: macro.get("value") for macro in host["macros"]}
    problems += [f"macro {macro['macro']} must be '{macro['value']}'"
                 for macro in spec["macros"] if current.get(macro["macro"]) != macro["value"]]
    problems += [f"trigger '{trigger['description']}' is missing" for trigger in missing_triggers(zabbix, spec)]
    return problems


def write_host(zabbix, spec):
    """Create the host, or repair it. Extra templates and macros added by hand are kept."""
    proxy = get_proxy(zabbix)
    templates = zabbix.call("template.get", {"output": ["templateid", "host"], "filter": {"host": spec["templates"]}})
    missing = set(spec["templates"]) - {template["host"] for template in templates}
    if missing:
        raise Failure(f"templates not found in Zabbix: {', '.join(sorted(missing))}")
    template_ids = [{"templateid": template["templateid"]} for template in templates]
    monitoring = {"monitored_by": 1, "proxyid": proxy["proxyid"]}

    host = get_host(zabbix, spec["host"])
    if not host:
        groups = zabbix.call("hostgroup.get", {"output": ["groupid"], "filter": {"name": spec["group"]}})
        if not groups:
            raise Failure(f"host group '{spec['group']}' not found in Zabbix")
        zabbix.call("host.create", {
            "host": spec["host"], "groups": [{"groupid": groups[0]["groupid"]}],
            "templates": template_ids, "macros": spec["macros"], **monitoring,
        })
    else:
        zabbix.call("host.update", {"hostid": host["hostid"], **monitoring})
        zabbix.call("host.massadd", {"hosts": [{"hostid": host["hostid"]}], "templates": template_ids})
        current = {macro["macro"]: macro["hostmacroid"] for macro in host["macros"]}
        for macro in spec["macros"]:
            if macro["macro"] in current:
                zabbix.call("usermacro.update", {"hostmacroid": current[macro["macro"]], **macro})
            else:
                zabbix.call("usermacro.create", {"hostid": host["hostid"], **macro})
    for trigger in missing_triggers(zabbix, spec):
        zabbix.call("trigger.create", trigger)


def get_profile_user(zabbix):
    rows = zabbix.call("user.get", {
        "output": ["userid", "rows_per_page"], "filter": {"username": PROFILE_USER},
    })
    if not rows:
        raise Failure(f"user '{PROFILE_USER}' not found in Zabbix")
    return rows[0]


def profile_problems(zabbix):
    rows = get_profile_user(zabbix)["rows_per_page"]
    return [] if str(rows) == str(ROWS_PER_PAGE) else [f"rows per page: is '{rows}', must be '{ROWS_PER_PAGE}'"]


def write_profile(zabbix):
    zabbix.call("user.update", {"userid": get_profile_user(zabbix)["userid"], "rows_per_page": ROWS_PER_PAGE})


def check_envoy(zabbix, seconds):
    """Send one request through Envoy and wait until its access log is readable in Zabbix."""
    started = time.time()
    try:
        with urllib.request.urlopen(ENVOY_PROBE, timeout=10) as response:
            response.read()
    except OSError as error:
        raise Failure(f"no answer from {ENVOY_PROBE}: {error}") from error
    while True:
        row = latest_log(zabbix, ENVOY_SERVICE)
        if row and int(row["timestamp"]) / 1e9 >= started - 1:
            print(f"Request through Envoy seen by Zabbix: {row['severity_text']} {row['body'][:80]!r}")
            return
        if time.time() - started > seconds:
            raise Failure(f"a request through Envoy did not reach ClickHouse within {seconds} s. "
                          "Check 'docker logs z00proxy' and 'docker logs otelcol'")
        time.sleep(3)


def run(args):
    password = read_ch_password(args.env_file)
    wanted = {
        "status": 1,                # configured
        "url": args.apm_url,
        "db": DATABASE,
        "authentication_type": 0,   # user name and password
        "username": DB_USER,
        "password": password,
        "ssl_verify_peer": 0,       # plain HTTP inside the Docker network
        "ssl_verify_host": 0,
    }
    # Order matters: the hosts need the proxy
    steps = [
        ("APM data source", lambda: apm_problems(zabbix, wanted),
         lambda: zabbix.call("settings.update", {"apm_global_db": wanted})),
        (f"Proxy {PROXY['name']}", lambda: proxy_problems(zabbix), lambda: write_proxy(zabbix)),
        (f"Profile {PROFILE_USER}", lambda: profile_problems(zabbix), lambda: write_profile(zabbix)),
    ]
    for spec in [PROXY_HOST] + ([ENVOY_HOST] if args.envoy_host else []):
        steps.append((f"Host {spec['host']}", lambda spec=spec: host_problems(zabbix, spec),
                      lambda spec=spec: write_host(zabbix, spec)))

    zabbix = Zabbix(args.url, args.insecure)
    print(f"Zabbix API {zabbix.wait(args.wait)} at {args.url}")
    print(f"ClickHouse login OK, {check_clickhouse(password)} '{SERVICE}' log records")

    zabbix.token = zabbix.call("user.login", {"username": args.user, "password": args.password})
    try:
        wrong = False
        for name, find_problems, write in steps:
            problems = find_problems()
            for problem in problems:
                print(f"{name}: {problem}")
            if args.check and problems:
                wrong = True
                continue
            if problems or args.force:
                write()
                print(f"{name}: written")
                problems = find_problems()
                if problems:
                    raise Failure(f"{name} is still wrong after the update: " + "; ".join(problems))
            print(f"{name}: OK")
        if wrong:
            print("Check only, nothing changed")
            return 1

        row = latest_log(zabbix)
        if row:
            print(f"Newest PostgreSQL log seen by Zabbix: {row['severity_text']} {row['body'][:80]!r}")
        else:
            print("Warning: no PostgreSQL logs in the last 24 hours. Check 'docker logs otelcol' and 'docker logs z00proxy'")
        check_envoy(zabbix, args.wait)
        return 0
    finally:
        try:
            zabbix.call("user.logout", [])
        except (OSError, ValueError, ApiError):
            pass


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="check only, change nothing")
    mode.add_argument("--force", action="store_true", help="overwrite even if the configuration is correct")
    parser.add_argument("--envoy-host", action="store_true", help="also create or check the host with the Envoy templates")
    parser.add_argument("--url", default="https://127.0.0.1/api_jsonrpc.php", help="Zabbix API (default: %(default)s)")
    parser.add_argument("--user", default=os.environ.get("ZBX_API_USER", "Admin"),
                        help="Zabbix Super admin (default: ZBX_API_USER, or Admin)")
    parser.add_argument("--password", default=os.environ.get("ZBX_API_PASSWORD", "zabbix"),
                        help="its password (default: ZBX_API_PASSWORD, or the Zabbix default)")
    parser.add_argument("--apm-url", default=APM_URL, help="ClickHouse URL stored in Zabbix (default: %(default)s)")
    parser.add_argument("--env-file", type=Path, help="file with CH_PASSWORD")
    parser.add_argument("--wait", type=int, default=120, metavar="SECONDS",
                        help="how long to wait for the frontend, and for Envoy data (default: %(default)s)")
    parser.add_argument("--insecure", action="store_true", help="skip the TLS check for a non-local --url")
    try:
        return run(parser.parse_args())
    except (Failure, OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
