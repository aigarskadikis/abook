# 2. Install Docker

[Start](README.md) · back: [1. Install Ubuntu](1-install-ubuntu.md) · next: [3. Prepare the lab](3-prepare-the-lab.md)

This installs Docker **inside Ubuntu**. You don't need Docker Desktop. If you have it, quit it while you use this lab, and
turn off *Settings → Resources → WSL integration* for this Ubuntu.

## Install

In **Ubuntu**. `apt` is the package manager, like `winget`. It asks for your Linux password:

```bash
sudo apt update --error-on=any &&
sudo apt install --yes docker.io docker-compose docker-buildx curl python3 openssl nano iproute2 &&
sudo systemctl enable --now docker &&
sudo usermod --append --groups docker "$USER" &&
dpkg --compare-versions "$(docker compose version --short)" ge 2.23 &&
echo "OK: Docker is installed. Now restart Ubuntu" ||
echo "FAILED: stopped at the error above" >&2
```

## Restart Ubuntu

You were just added to the group that may use Docker. As in Windows, this takes effect at the next sign-in. Switch this
Linux off, still in **Ubuntu**. The window closes or shows that the process has ended:

```bash
sudo poweroff
```

Wait a few seconds, then open Ubuntu from the Start menu and check:

```bash
docker ps &&
echo "OK: Docker works" ||
echo "FAILED: Docker does not answer, see the error above" >&2
```

An empty table is correct: no containers run yet.

## Create the lab network

The containers talk to each other over a private network with fixed addresses. In **Ubuntu**:

```bash
{ docker network inspect DockerInternalNet >/dev/null 2>&1 ||
  { [ -z "$(ip -4 route show 10.88.0.0/16)" ] &&
    docker network create \
      --driver bridge \
      --subnet 10.88.0.0/16 \
      --gateway 10.88.0.1 \
      DockerInternalNet; }; } &&
docker network inspect DockerInternalNet --format '{{range .IPAM.Config}}{{.Subnet}} gw {{.Gateway}}{{end}}' |
  grep --line-regexp --fixed-strings '10.88.0.0/16 gw 10.88.0.1' &&
[ "$(ip -4 route show 10.88.0.0/16 | wc --lines)" -eq 1 ] &&
echo "OK: the network is ready" ||
{ echo "FAILED: see the error above, or the address range is already used by:" >&2; ip -4 route show 10.88.0.0/16; }
```

If it lists another network, see [Troubleshooting](troubleshooting.md#the-address-range-is-already-used).

Next: [3. Prepare the lab](3-prepare-the-lab.md)
