# Wazuh single-node SIEM

Wazuh 4.14.9 running as a single-node SIEM on Docker Compose: one manager, one indexer and one dashboard. This is a sanitized copy of the stack I run in my homelab. Every secret is replaced with the literal text `CHANGE_ME`, so it will not start until you supply your own values.

## What is set up

The live deployment runs on a Rocky Linux 9 host with SELinux enforcing and firewalld. It has 8 Wazuh agents enrolled, across Ubuntu, Windows 11 and WSL environments. The folder follows the `single-node/` layout of the upstream `wazuh-docker` repository. This is what the files in it configure:

- **VirusTotal integration.** File-integrity (syscheck) alerts are passed to the `virustotal` integration as JSON, with a 30-second timeout and 5 retries.
- **Syslog collection.** A second `<remote>` block takes syslog on 514/udp. It accepts only the private LAN ranges listed in `<allowed-ips>`.
- **Full event archiving.** `<logall>` and `<logall_json>` are on, so the manager keeps every event it receives, not only the ones that raise an alert.
- **Detection modules.** The manager config enables file integrity monitoring (12-hour scans, alerts on new files), rootcheck, SCA every 12 hours, hourly system inventory (syscollector) and vulnerability detection with a 60-minute feed update.
- **Secrets out of the repo.** The compose file reads the three passwords from variables. I keep the env file outside the git clone and pass it with `--env-file`.
- **One version variable.** `WAZUH_VERSION` sets the image tag of all three services.
- **SELinux-labelled bind mounts.** Every bind mount in `docker-compose.yml` carries `:Z`, which relabels the file for the container that mounts it.
- **TLS between all components.** The certificate generator issues a certificate per node. The manager ships alerts to the indexer with full verification, the indexer accepts TLS 1.2 with four ECDHE-GCM ciphers only, and the dashboard serves HTTPS.
- **Dashboard exposure.** The dashboard is published on host port 443 and attached to an external Docker network named `proxy`, for a reverse proxy. The indexer publishes no host ports.
- **15-minute dashboard sessions.** Cookie and session TTL are 900000 ms, with keepalive on.
- **Indexer sizing.** The heap is fixed at 4 GB, with memory lock unlimited.
- **Checked before publishing.** This copy was sanitized and then run through an automated secret scan (`scripts/check-secrets.sh` plus gitleaks).

## Layout

```
wazuh/
├── docker-compose.yml              # three services, 14 named volumes, 2 networks
├── generate-indexer-certs.yml      # one-shot certificate generator (wazuh-certs-generator 0.0.4)
├── .env.example                    # the four variables docker-compose.yml reads
└── config/
    ├── certs.yml                   # node list the certificate generator reads
    ├── wazuh_cluster/
    │   └── wazuh_manager.conf      # manager config (ossec.conf), bind-mounted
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

Docker with Compose v2, enough memory for the 4 GB indexer heap, and `xmllint` if you want to validate the manager config. Then, once per host:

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

To change the manager config later, edit the file on the host, validate it, and restart the manager only:

```bash
( echo '<root>'; cat config/wazuh_cluster/wazuh_manager.conf; echo '</root>' ) | xmllint --noout -   # no output = well-formed
docker compose --env-file ~/docker/wazuh/.env restart wazuh.manager                                 # apply the change
```

## What was removed and must be supplied

Each value below is `CHANGE_ME` in this copy, or the file is absent. Restore real values in your private copy only.

| File | Value | Note |
| --- | --- | --- |
| `.env` | whole file | Create it from `.env.example`. |
| `config/wazuh_indexer_ssl_certs/` | whole folder | Created by the certificate generator. |
| `config/wazuh_indexer/internal_users.yml` | `hash` of all six users | bcrypt hashes, not plaintext. Generate a new one per user. |
| same | `admin` hash | Must be the hash of `INDEXER_PASSWORD`. |
| same | `kibanaserver` hash | Must be the hash of `DASHBOARD_PASSWORD`. |
| `config/wazuh_dashboard/wazuh.yml` | `password` | Must equal `API_PASSWORD`. |
| same | `enrollment.dns` | Address agents use to reach the manager, such as `siem.example.com` or `192.0.2.10`. |
| `config/wazuh_cluster/wazuh_manager.conf` | VirusTotal `<api_key>` | The integration does nothing without a key. |
| same | `<cluster><key>` | Inert while `<cluster><disabled>` is `yes`. Supply one if you enable clustering. |
| same | `<email_from>`, `<email_to>` | Only needed if you turn `<email_notification>` on. Set `<smtp_server>` too. |

The six users are `admin`, `kibanaserver`, `kibanaro`, `logstash`, `readall` and `snapshotrestore`. The hash tool ships in the indexer image. It prompts for a password and prints the hash:

```bash
docker run --rm -ti wazuh/wazuh-indexer:4.14.9 \
  bash /usr/share/wazuh-indexer/plugins/opensearch-security/tools/hash.sh   # run once per user
```

## Notes

- **Passwords live in two places.** `INDEXER_PASSWORD` and the `admin` hash, `DASHBOARD_PASSWORD` and the `kibanaserver` hash, `API_PASSWORD` and `wazuh.yml`. Change one side and the login fails until you change the other.
- **Certificates come before the first `up`.** All three services bind-mount files from `config/wazuh_indexer_ssl_certs/`, which does not exist until the generator has run.
- **Plain `xmllint` fails on the manager config.** The file has two `<ossec_config>` blocks. Use the wrapped check above.
- **Indexer disk watermarks are off.** `cluster.routing.allocation.disk.threshold_enabled` is `false`, and full archiving is on. Watch disk space yourself.
- **Data lives in named volumes.** Removing the containers keeps it. Removing the volumes does not.
- **Enrollment has no password.** `<use_password>` is `no` and port 1515 is published, so restrict who can reach that port. No `<active-response>` block is enabled; only the commands are defined.
