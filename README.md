# homelab-configs

Sanitized configuration for the self-hosted stacks in my homelab. Secrets, keys and certificates are removed; each stack ships a `.env.example` listing what you must supply.

| Stack | What it is |
| --- | --- |
| [`wazuh/`](wazuh/) | Wazuh SIEM, single-node Docker deployment |

Every stack here passed an automated secret scan (`scripts/check-secrets.sh`) and an independent review before it was published.
