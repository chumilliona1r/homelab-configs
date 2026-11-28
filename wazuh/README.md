# Wazuh single-node stack

## What this is

A Wazuh single-node Docker stack: one manager, one indexer and one dashboard. All three services use the same image tag, `${WAZUH_VERSION}`, which `.env.example` sets to `4.14.9` (`wazuh/wazuh-manager`, `wazuh/wazuh-indexer`, `wazuh/wazuh-dashboard`). Certificates come from a separate one-shot compose file that uses `wazuh/wazuh-certs-generator:0.0.4`.

This is a sanitized copy of a running homelab stack. Every secret has been replaced with a placeholder, so it will not start as-is. See [What was removed](#what-was-removed-and-must-be-supplied).

The folder mirrors the `single-node/` directory of the upstream `wazuh-docker` repository.

## Layout

```
wazuh/
├── docker-compose.yml              # the three services, 14 named volumes, 2 networks
├── generate-indexer-certs.yml      # one-shot certificate generator (run before first start)
├── .env.example                    # the four variables docker-compose.yml reads
├── README.md                       # this file
└── config/
    ├── certs.yml                   # node list the certificate generator reads
    ├── wazuh_cluster/
    │   └── wazuh_manager.conf      # manager config (ossec.conf), bind-mounted into the manager
    ├── wazuh_dashboard/
    │   ├── opensearch_dashboards.yml   # dashboard server, TLS and session settings
    │   └── wazuh.yml               # dashboard -> Wazuh API connection, enrollment address
    ├── wazuh_indexer/
    │   ├── internal_users.yml      # indexer users and their password hashes
    │   └── wazuh.indexer.yml       # indexer (OpenSearch) settings
    └── wazuh_indexer_ssl_certs/    # NOT in this repo: generated at deploy time, gitignored
```

## Prerequisites

- Docker and Docker Compose v2.
- `vm.max_map_count=262144` on the host. The indexer needs it. This needs root:

  ```bash
  sudo sysctl -w vm.max_map_count=262144                                        # apply now
  echo 'vm.max_map_count=262144' | sudo tee /etc/sysctl.d/99-wazuh-indexer.conf # keep it after a reboot
  ```

- An existing Docker network named `proxy`. The compose file declares it as `external: true` and attaches the dashboard to it, so compose will not create it:

  ```bash
  docker network create proxy    # skip if it already exists
  ```

- Enough memory for the indexer. Its heap is fixed at 4 GB in the compose file (`-Xms4g -Xmx4g`).
- These host ports free:

  | Host port | Service | Container port |
  | --- | --- | --- |
  | 1514 | manager | 1514 |
  | 1515 | manager | 1515 |
  | 514/udp | manager | 514/udp |
  | 55000 | manager | 55000 |
  | 443 | dashboard | 5601 |

  The indexer publishes no host ports.

- TLS certificates are **not** shipped in this repo. You generate them yourself (Setup, step 3). They land in `config/wazuh_indexer_ssl_certs/`, which is gitignored.
- `xmllint`, if you want to validate the manager config after editing it.

## Setup

### 1. Create the env file

Recommended layout: keep the real `.env` **outside** the stack directory, one level above the `wazuh-docker` clone. For example `~/docker/wazuh/.env`.

Two reasons:

- A `git pull` inside the clone, during an upstream stack update, can never overwrite it.
- It can never be caught by a commit or published from the stack directory.

```bash
cd ~/docker/wazuh/wazuh-docker/single-node   # the directory that holds docker-compose.yml
cp .env.example ~/docker/wazuh/.env          # the real env file lives outside the clone
chmod 600 ~/docker/wazuh/.env                # it will hold passwords
```

Then edit it. These four variables are the only `${...}` references in `docker-compose.yml`:

| Variable | What it is |
| --- | --- |
| `WAZUH_VERSION` | Image tag for all three services. Currently `4.14.9`. |
| `INDEXER_PASSWORD` | Password of the indexer `admin` user. Used by the manager and the dashboard. |
| `API_PASSWORD` | Password of the Wazuh API `wazuh-wui` user. Used by the manager and the dashboard. |
| `DASHBOARD_PASSWORD` | Password of the indexer `kibanaserver` service account the dashboard authenticates with. |

### 2. Restore the removed values

Fill in every `CHANGE_ME` listed under [What was removed](#what-was-removed-and-must-be-supplied). The passwords in the env file and the values in the config files must agree, so do both in one sitting.

### 3. Generate the certificates

Run this once, before the first `up`:

```bash
cd ~/docker/wazuh/wazuh-docker/single-node
docker compose -f generate-indexer-certs.yml run --rm generator   # writes into config/wazuh_indexer_ssl_certs/
```

The generator reads `config/certs.yml` and writes the certificates and keys that `docker-compose.yml` bind-mounts into the three services. `generate-indexer-certs.yml` uses no variables, so it needs no `--env-file`.

### 4. Start the stack

With the external env file, every compose command passes `--env-file` explicitly and runs from the stack directory:

```bash
cd ~/docker/wazuh/wazuh-docker/single-node
docker compose --env-file ~/docker/wazuh/.env pull     # fetch the three images
docker compose --env-file ~/docker/wazuh/.env up -d    # start in the background
```

`-f` is the compose-**file** flag. It is not a substitute for `--env-file`. Passing the env file to `-f` fails.

The first start takes longer than later ones, because the indexer has to initialize and create its indexes.

The dashboard listens on host port 443:

```
https://<your-host>/
```

### Plain default, if you do not use the external layout

```bash
cp .env.example .env    # next to docker-compose.yml; .env is gitignored in this repo
# edit .env, then:
docker compose pull
docker compose up -d    # compose reads ./.env by default, no --env-file needed
```

This works, but the external layout above is the recommended one.

### Changing the manager config later

`config/wazuh_cluster/wazuh_manager.conf` is bind-mounted into the manager container. Edit the file on the host, validate it, then restart the manager only:

```bash
# the file has more than one top-level block, so plain xmllint reports a false error.
# wrap it in a single root element first:
( echo '<root>'; cat config/wazuh_cluster/wazuh_manager.conf; echo '</root>' ) | xmllint --noout -

docker compose --env-file ~/docker/wazuh/.env restart wazuh.manager   # apply the change
```

No output and exit code 0 from the `xmllint` line means the file is well-formed.

## What was removed and must be supplied

Every item below is the literal text `CHANGE_ME` in this copy. Restore the real values in your private copy only. Never commit them.

### `config/wazuh_indexer/internal_users.yml`

The bcrypt password hash of all six users: `admin`, `kibanaserver`, `kibanaro`, `logstash`, `readall`, `snapshotrestore`.

- These are hashes, not plaintext passwords. You cannot type a password here. You have to generate a new hash for each user.
- The `admin` hash must be the hash of `INDEXER_PASSWORD` from the env file.
- The `kibanaserver` hash must be the hash of `DASHBOARD_PASSWORD` from the env file.
- If a hash and its plaintext do not match, the indexer rejects the login.

The comment at the top of the file names the tool: the indexer security plugin's `hash.sh`. It ships inside the indexer image, so you can run it in a throwaway container. It prompts for the password and prints the hash:

```bash
# replace <WAZUH_VERSION> with the tag from your env file
docker run --rm -ti wazuh/wazuh-indexer:<WAZUH_VERSION> \
  bash /usr/share/wazuh-indexer/plugins/opensearch-security/tools/hash.sh
```

Run it once per user and paste each result into the matching `hash:` line. The Wazuh documentation covers this under "Changing the default password of Wazuh users" for Docker deployments. It also covers how to apply changed hashes to an indexer that has already been started, which needs one more step than editing this file.

### `config/wazuh_dashboard/wazuh.yml`

- `password`: the Wazuh API password for the `wazuh-wui` user. It must equal `API_PASSWORD` in the env file.
- `enrollment.dns`: the address agents use to reach the manager when they enroll.

### `config/wazuh_cluster/wazuh_manager.conf`

- `<cluster><key>`: the cluster key. `<cluster><disabled>` is `yes`, so the key is inert in this configuration. Supply one if you enable clustering.
- `<integration>` `<api_key>` for `virustotal`: your VirusTotal API key. The integration does nothing until a key is supplied.
- `<email_from>` and `<email_to>`: placeholders. `<email_notification>` is `no`, so they need no value unless you turn email on. If you do, set `<smtp_server>` too. It still holds the upstream example value.

### Files that are not in this repo at all

- `.env`: your real env file. Create it from `.env.example` (Setup, step 1).
- `config/wazuh_indexer_ssl_certs/`: the whole folder. Create it with the certificate generator (Setup, step 3). `docker-compose.yml` mounts these files from it:

  ```
  root-ca.pem             root-ca-manager.pem
  wazuh.manager.pem       wazuh.manager-key.pem
  wazuh.indexer.pem       wazuh.indexer-key.pem
  wazuh.dashboard.pem     wazuh.dashboard-key.pem
  admin.pem               admin-key.pem
  ```

## Notes and gotchas

- **Generate certificates before the first `up`.** Every service bind-mounts files from `config/wazuh_indexer_ssl_certs/`. The folder does not exist until you run the generator.
- **The `proxy` network must exist.** It is `external: true`. See Prerequisites.
- **Bind mounts carry the `:Z` SELinux label.** Every bind mount in `docker-compose.yml` ends in `:Z`. On an SELinux host this relabels the files for the container that mounts them.
- **The dashboard takes host port 443.** Change the left side of `443:5601` if something else already uses it.
- **Three passwords live in two places each.** `INDEXER_PASSWORD` and the `admin` hash, `DASHBOARD_PASSWORD` and the `kibanaserver` hash, `API_PASSWORD` and the password in `wazuh.yml`. Change one side and you must change the other.
- **`wazuh_manager.conf` has two `<ossec_config>` blocks.** That is why plain `xmllint` fails on it. Use the wrapped check shown in Setup.
- **The manager archives every event.** `<logall>` and `<logall_json>` are both `yes`. This is on top of alerts and uses disk in the `wazuh_logs` volume. Set them to `no` if you do not want it.
- **Syslog input is restricted by source range.** The second `<remote>` block accepts syslog on 514/udp only from the private ranges listed in its `<allowed-ips>` lines. Change them to match your own network.
- **Agent enrollment needs no password.** `<auth>` has `<use_password>no</use_password>`, and the enrollment port 1515 is published on the host. Limit who can reach that port.
- **VirusTotal only looks at file integrity alerts.** The integration is scoped to `<group>syscheck</group>`.
- **Indexer disk watermarks are off.** `wazuh.indexer.yml` sets `cluster.routing.allocation.disk.threshold_enabled: false`, so the indexer will not stop allocating shards as the disk fills. Watch disk space yourself.
- **Dashboard sessions expire after 15 minutes.** `opensearch_dashboards.yml` sets the cookie and session TTL to `900000` ms, with keepalive on.
- **Data lives in named volumes.** There are 14 of them, declared at the bottom of `docker-compose.yml`. Removing the containers keeps the data. Removing the volumes does not.
- **All three services use `restart: always`.**
