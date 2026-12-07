# Wazuh single-node SIEM

Wazuh 4.14.11 running as a single-node SIEM on Docker Compose: one manager, one indexer and one dashboard. This is a sanitized copy of the stack I run in my homelab. Every secret is replaced with the literal text `CHANGE_ME` or left out, so it will not start until you supply your own values.

## What is set up

The live deployment runs on a Rocky Linux 9 host with SELinux enforcing and firewalld. Its agents run on Linux (including WSL), Windows and macOS. The folder follows the `single-node/` layout of the upstream `wazuh-docker` repository. This is what the files in it configure:

- **Password-protected enrollment.** `<auth>` has `<use_password>` set to `yes`. Agents must present the enrollment password to register on port 1515.
- **Syslog collection.** A second `<remote>` block takes syslog on 514/udp. It accepts only the private LAN ranges listed in `<allowed-ips>`.
- **Full event archiving.** `<logall>` and `<logall_json>` are on, so the manager keeps every event it receives, not only the ones that raise an alert.
- **Detection modules.** The manager config enables file integrity monitoring (12-hour scans, alerts on new files), rootcheck, SCA every 12 hours, hourly system inventory (syscollector) and vulnerability detection with a 60-minute feed update.
- **Suricata noise suppression.** `rules/suricata_noise.xml` holds three level-0 rules (IDs 100200 to 100202). They child rule 86601 and silence three Suricata signatures: unknown Ethertype decoder events, STUN binding requests and responses, and stream-engine anomalies. The raw events still land in the archives.
- **Agent group configs.** `shared-drafts/` holds one `agent.conf` per agent group: `linux`, `windows`, `mac` and `docker`. These are the group configs the live stack uses. The folder name is historical; the files are not drafts. They are described below.
- **Secrets out of the repo.** The compose file reads the three passwords from variables. I keep the env file outside the git clone and pass it with `--env-file`.
- **One version variable.** `WAZUH_VERSION` sets the image tag of all three services.
- **SELinux-labelled bind mounts.** Every bind mount in `docker-compose.yml` carries `:Z`, which relabels the file for the container that mounts it.
- **TLS between all components.** The certificate generator issues a certificate per node. The manager ships alerts to the indexer with full verification, the indexer accepts TLS 1.2 with four ECDHE-GCM ciphers only, and the dashboard serves HTTPS.
- **Dashboard exposure.** The dashboard is published on host port 443 and attached to an external Docker network named `proxy`, for a reverse proxy. The indexer publishes no host ports.
- **15-minute dashboard sessions.** Cookie and session TTL are 900000 ms, with keepalive on.
- **Indexer sizing.** The heap is fixed at 4 GB, with memory lock unlimited.
- **Checked before publishing.** This copy was sanitized and then run through an automated secret scan (`scripts/check-secrets.sh`).

### Agent group configs

| Group | What its `agent.conf` configures |
| --- | --- |
| `linux` | osquery wodle (the wodle runs the daemon), hourly syscollector, SCA every 12 hours, rootcheck trojan check off. Real-time FIM on `/etc`, with content diffs on SSH, sudo, PAM, systemd, cron and package-repo folders, user autostart and shell rc files. Real-time FIM on `.ssh` and `Downloads`. Scheduled FIM on `/usr/local` and `/opt`. No diffs of shadow files or SSH host keys. A short ignore list for files that change all the time. |
| `windows` | Who-data FIM on scheduled tasks, the all-users Startup folder and `drivers\etc`. Real-time FIM on per-user Startup, PowerShell profile folders, `Downloads`, and on executable and script types in the temp folders. Three extra registry persistence keys and four ignored noisy registry paths. Collects the Sysmon, Windows Defender and PowerShell (event 4104, warning and error level only) event channels. |
| `mac` | FIM every hour (no real-time FIM on macOS). Covers launchd folders, sudoers, periodic, cron, PAM and SSH config with diffs, plus `.ssh`, `Downloads`, Homebrew and `/usr/local/bin`, and shell rc files. Ignores resolver rewrites and download temp files. |
| `docker` | `docker-listener` wodle for container events. A `docker stats` command every 120 seconds. Real-time FIM with diffs on `/etc/docker`. |

The `docker` group is new and needs the Python Docker SDK on each agent. Its `docker stats` command needs `logcollector.remote_commands=1` in the agent's local internal options. The `windows` file reads the Sysmon channel, so Sysmon must be installed on those hosts.

## Layout

```
wazuh/
├── docker-compose.yml              # three services, 14 named volumes, 2 networks
├── generate-indexer-certs.yml      # one-shot certificate generator (wazuh-certs-generator 0.0.4)
├── .env.example                    # the four variables docker-compose.yml reads
└── config/
    ├── certs.yml                   # node list the certificate generator reads
    ├── wazuh_cluster/
    │   ├── wazuh_manager.conf      # manager config (ossec.conf), bind-mounted
    │   ├── rules/
    │   │   └── suricata_noise.xml  # level-0 Suricata suppression rules; NOT mounted, installed via the API
    │   └── shared-drafts/          # live group configs (name is historical); NOT mounted, pushed via the API
    │       ├── linux/agent.conf
    │       ├── windows/agent.conf
    │       ├── mac/agent.conf
    │       └── docker/agent.conf
    ├── wazuh_dashboard/
    │   ├── opensearch_dashboards.yml   # dashboard server, TLS and session settings
    │   └── wazuh.yml               # dashboard -> Wazuh API connection, enrollment address
    ├── wazuh_indexer/
    │   ├── internal_users.yml      # indexer users and their password hashes
    │   └── wazuh.indexer.yml       # indexer (OpenSearch) settings
    └── wazuh_indexer_ssl_certs/    # not in this repo: generated at deploy time
```

## Run it

### Prerequisites

Docker with Compose v2, enough memory for the 4 GB indexer heap, `xmllint` to validate the XML files, and `curl` for the Wazuh API steps. Then, once per host:

```bash
sudo sysctl -w vm.max_map_count=262144                                        # the indexer needs it; apply now
echo 'vm.max_map_count=262144' | sudo tee /etc/sysctl.d/99-wazuh-indexer.conf # keep it after a reboot
docker network create proxy                                                   # external network; compose will not create it
```

These host ports must be free:

| Host port | Service | Container port | Used for |
| --- | --- | --- | --- |
| 1514 | manager | 1514 | agent connections |
| 1515 | manager | 1515 | agent enrollment |
| 514/udp | manager | 514/udp | syslog input |
| 55000 | manager | 55000 | Wazuh API |
| 443 | dashboard | 5601 | web UI |

### Setup

I keep the env file outside the clone, one level above it, because a `git pull` during an upstream update cannot overwrite it there and it cannot be committed.

```bash
cd ~/docker/wazuh/wazuh-docker/single-node   # the directory that holds docker-compose.yml
cp .env.example ~/docker/wazuh/.env          # the real env file lives outside the clone
chmod 600 ~/docker/wazuh/.env                # it will hold passwords
```

Set `WAZUH_VERSION`, `INDEXER_PASSWORD`, `API_PASSWORD` and `DASHBOARD_PASSWORD` in it. Then fill in every `CHANGE_ME` from the table in the next section. Do both in one sitting, because the two sides must agree.

Generate the certificates once, before the first `up`:

```bash
docker compose -f generate-indexer-certs.yml run --rm generator   # writes config/wazuh_indexer_ssl_certs/; needs no env file
```

Start the stack. Every compose command passes the env file and runs from the stack directory:

```bash
cd ~/docker/wazuh/wazuh-docker/single-node
docker compose --env-file ~/docker/wazuh/.env pull
docker compose --env-file ~/docker/wazuh/.env up -d
```

`-f` is the compose-file flag, not a substitute for `--env-file`. The dashboard is then on host port 443, for example `https://siem.example.com/`.

If you do not want the external layout, the plain default also works. Compose reads `./.env` on its own:

```bash
cp .env.example .env                           # next to docker-compose.yml; edit it before starting
docker compose pull && docker compose up -d    # no --env-file needed
```

Then create the enrollment password file inside the manager (see the next section). Agents cannot enroll until it exists and they use the same password.

To change the manager config later, edit the file on the host, validate it, and restart the manager only:

```bash
( echo '<root>'; cat config/wazuh_cluster/wazuh_manager.conf; echo '</root>' ) | xmllint --noout -   # no output = well-formed
docker compose --env-file ~/docker/wazuh/.env restart wazuh.manager                                 # apply the change
```

### Install the rules and group configs

`docker-compose.yml` does not mount `rules/` or `shared-drafts/`. I install them through the Wazuh API on port 55000. Validate each file with the wrapped `xmllint` check first, as above.

```bash
API=https://siem.example.com:55000   # your manager address
# get a token; curl prompts for the API user's password, so it stays out of shell history
JWT=$(curl -sk -u wazuh-wui -X POST "$API/security/user/authenticate?raw=true")

# rule file: upload, then restart the manager so it loads
curl -sk -X PUT "$API/rules/files/suricata_noise.xml?overwrite=true" \
  -H "Authorization: Bearer $JWT" -H 'Content-Type: application/octet-stream' \
  --data-binary @config/wazuh_cluster/rules/suricata_noise.xml
docker compose --env-file ~/docker/wazuh/.env restart wazuh.manager

# group config: create the group if it is new (docker is), then push its agent.conf
curl -sk -X POST "$API/groups" -H "Authorization: Bearer $JWT" \
  -H 'Content-Type: application/json' -d '{"group_id":"docker"}'
curl -sk -X PUT "$API/groups/docker/configuration" \
  -H "Authorization: Bearer $JWT" -H 'Content-Type: application/xml' \
  --data-binary @config/wazuh_cluster/shared-drafts/docker/agent.conf   # repeat for linux, windows, mac
```

Before each push I check the file with `/var/ossec/bin/verify-agent-conf` inside the manager container. Agents pick up a new group config on their next sync.

## What was removed and must be supplied

Each value below is `CHANGE_ME` in this copy, or the file is absent. Restore real values in your private copy only.

| File | Value | Note |
| --- | --- | --- |
| `.env` | whole file | Create it from `.env.example`. |
| `config/wazuh_indexer_ssl_certs/` | whole folder | Created by the certificate generator. |
| `/var/ossec/etc/authd.pass` in the manager | whole file | Enrollment password. Not in this repo and not bind-mounted. It lives in the `wazuh_etc` volume. Agents need the same password to enroll. |
| `config/wazuh_indexer/internal_users.yml` | `hash` of all six users | bcrypt hashes, not plaintext. Generate a new one per user. |
| same | `admin` hash | Must be the hash of `INDEXER_PASSWORD`. |
| same | `kibanaserver` hash | Must be the hash of `DASHBOARD_PASSWORD`. |
| `config/wazuh_dashboard/wazuh.yml` | `password` | Must equal `API_PASSWORD`. |
| same | `enrollment.dns` | Address agents use to reach the manager, such as `siem.example.com` or `192.0.2.10`. |
| `config/wazuh_cluster/wazuh_manager.conf` | `<cluster><key>` | Inert while `<cluster><disabled>` is `yes`. Supply one if you enable clustering. |
| same | `<email_from>`, `<email_to>` | Only needed if you turn `<email_notification>` on. Set `<smtp_server>` too. |

The six users are `admin`, `kibanaserver`, `kibanaro`, `logstash`, `readall` and `snapshotrestore`. The hash tool ships in the indexer image. It prompts for a password and prints the hash:

```bash
docker run --rm -ti wazuh/wazuh-indexer:4.14.11 \
  bash /usr/share/wazuh-indexer/plugins/opensearch-security/tools/hash.sh   # run once per user
```

## Notes

- **Passwords live in two places.** `INDEXER_PASSWORD` and the `admin` hash, `DASHBOARD_PASSWORD` and the `kibanaserver` hash, `API_PASSWORD` and `wazuh.yml`. Change one side and the login fails until you change the other.
- **Certificates come before the first `up`.** All three services bind-mount files from `config/wazuh_indexer_ssl_certs/`, which does not exist until the generator has run.
- **Plain `xmllint` fails on the manager config.** The file has two `<ossec_config>` blocks. Use the wrapped check above. The rule file and the `agent.conf` files pass the same wrapped check.
- **Rules and group configs live outside the compose mounts.** Editing them here changes nothing on a running manager. Push them through the API again.
- **The suppressed Suricata events are not dropped.** Level 0 means no alert. With full archiving on, the raw events stay in the archives.
- **Indexer disk watermarks are off.** `cluster.routing.allocation.disk.threshold_enabled` is `false`, and full archiving is on. Watch disk space yourself.
- **Data lives in named volumes.** Removing the containers keeps it. Removing the volumes does not.
- **No active response is enabled.** The commands are defined, but the `<active-response>` block is commented out.
