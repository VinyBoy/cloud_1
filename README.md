# Cloud-1 — Automated Deployment of Inception

Cloud-1 is a 42 project focused on the automated deployment of an Inception-like infrastructure on a remote cloud server. Ansible provisions the VPS and deploys a custom Docker Compose stack running Nginx, WordPress (PHP-FPM) and MariaDB.

The project aims to provide a secure, portable, reproducible and idempotent deployment, without requiring Ansible or Docker to be installed globally on the evaluator's computer.

**Deployment endpoint:** [cloudone-vnieto-j-cgerner.duckdns.org](https://cloudone-vnieto-j-cgerner.duckdns.org) (expected after successful deployment).

## Table of contents

- [1. Quick start — evaluation](#1-quick-start--evaluation)
- [2. Architecture](#2-architecture)
- [3. Repository structure](#3-repository-structure)
- [4. Configuration](#4-configuration)
- [5. SSH access and bootstrap](#5-ssh-access-and-bootstrap)
- [6. Local dependencies and Makefile](#6-local-dependencies-and-makefile)
- [7. Ansible provisioning](#7-ansible-provisioning)
- [8. Docker services](#8-docker-services)
- [9. Secrets management](#9-secrets-management)
- [10. HTTPS and certificate renewal](#10-https-and-certificate-renewal)
- [11. Deployment verification](#11-deployment-verification)
- [12. Idempotence and reproducibility](#12-idempotence-and-reproducibility)
- [13. Data persistence](#13-data-persistence)
- [14. Security](#14-security)
- [15. Maintenance and cleanup](#15-maintenance-and-cleanup)
- [16. Troubleshooting](#16-troubleshooting)
- [17. Evaluation checklist](#17-evaluation-checklist)

## 1. Quick start — evaluation

### Prerequisites

On the local computer (Ansible control node):

- Git, GNU Make and an SSH client.
- Python 3 with virtual environment (`venv`) support and a version compatible with the project's pinned Ansible release.
- Internet access to install the dependencies listed in `requirements.txt` on the first run.
- An SSH private key whose corresponding public key is authorized on the target VPS.
- The Ansible Vault password, provided separately from the repository.

On the remote server (Ansible managed node):

- An accessible Ubuntu 22.04 LTS VPS, with Python 3 compatible with the selected Ansible release.
- An SSH account with administrative privileges (the supplied Scaleway instance uses `root`).
- TCP port 22 reachable from the control node; ports 80 and 443 reachable publicly for HTTP, HTTPS and the certificate challenge.
- A domain name resolving to the public IP of the VPS and outbound connectivity for package and image downloads.

No global Ansible installation or manual virtual environment activation is required. Docker is installed on the VPS by Ansible.

### Clone and deploy

Run the following commands from the evaluator's computer:

```bash
git clone <repository-url> cloud_1
cd cloud_1
make ping
make deploy
make ps
```

`make ping` installs the local dependencies if needed and tests the Ansible connection. `make deploy` executes the complete playbook. Enter the Vault password whenever prompted. If SSH reports a new host key, verify the fingerprint through a trusted channel before accepting it.

After deployment, the expected website is:

```text
https://cloudone-vnieto-j-cgerner.duckdns.org
```

Run the same command a second time to check that the infrastructure converges without unnecessary changes:

```bash
make deploy
```

For a non-default SSH identity:

```bash
make deploy SSH_ARGS="--private-key $HOME/.ssh/id_ed25519"
```

If the evaluator's public key is not already authorized, complete the SSH bootstrap in [section 5](#5-ssh-access-and-bootstrap) first. A Git clone does not grant access to the VPS.

## 2. Architecture

```text
LOCAL COMPUTER / CONTROL NODE
  Git repository + Makefile + Python virtual environment
                           |
                           | Ansible over SSH (TCP 22)
                           v
 SCALEWAY VPS / MANAGED NODE
  Ubuntu 22.04 LTS
  Docker Engine + Docker Compose + UFW

  Internet user
       |
       | HTTP :80 / HTTPS :443
       v
  +----------------------------+
  | Nginx                      |
  | TLS termination / FastCGI  |
  +----------------------------+
       | FastCGI :9000
       v
  +----------------------------+
  | WordPress / PHP-FPM        |---- WordPress data volume
  +----------------------------+
       | TCP :3306
       v
  +----------------------------+
  | MariaDB                    |---- MariaDB data volume
  +----------------------------+

  Certbot -> TLS certificates and ACME challenge files
  Ansible Vault -> protected secret files -> Docker Compose secrets
```

The application containers communicate over an internal Docker network. Only Nginx publishes application ports on the host. SSH is used for administrative access to the VPS, not for serving the website.

| Layer | Technology | Responsibility |
| --- | --- | --- |
| Cloud | Scaleway | VPS and public IP |
| DNS | DuckDNS | Public hostname |
| Automation | Make, Python, Ansible | Local bootstrap and remote provisioning |
| Operating system | Ubuntu 22.04 LTS | Remote host |
| Network security | UFW | Host firewall |
| Runtime | Docker Engine, Docker Compose | Container lifecycle and networking |
| Web server | Nginx | Public HTTP/HTTPS entry point |
| Application | WordPress / PHP-FPM | Content management |
| Database | MariaDB | Persistent application data |
| TLS | Let's Encrypt, Certbot | Certificate issuance and renewal |
| Secrets | Ansible Vault, Docker Compose secrets | Protected configuration |

## 3. Repository structure

```text
cloud_1/
├── ansible/
│   ├── group_vars/
│   │   └── cloud/
│   │       ├── main.yml                  # Non-secret configuration
│   │       └── vault.yml                 # Encrypted secrets
│   ├── inventory.ini                    # Target VPS
│   ├── playbook.yml                     # Main orchestration
│   └── roles/
│       ├── common/
│       │   └── tasks/main.yml
│       ├── docker/
│       │   └── tasks/main.yml
│       ├── firewall/
│       │   └── tasks/main.yml
│       └── deploy/
│           ├── tasks/main.yml
│           └── templates/
│               ├── docker-compose.yml.j2
│               ├── .env.j2
│               ├── nginx-http.conf.j2
│               └── nginx-https.conf.j2
├── docker/
│   ├── mariadb/
│   │   ├── Dockerfile
│   │   ├── conf/50-server.cnf
│   │   └── tools/entrypoint.sh
│   ├── nginx/
│   │   ├── Dockerfile
│   │   ├── conf/nginx.conf
│   │   └── tools/entrypoint.sh
│   └── wordpress/
│       ├── Dockerfile
│       ├── conf/www.conf
│       └── tools/entrypoint.sh
├── .venv/                                # Generated locally; not committed
├── .gitignore
├── Makefile
├── requirements.txt                     # Python dependencies
└── README.md
```

## 4. Configuration

### 4.1 Cloud environment

| Parameter | Default target |
| --- | --- |
| Cloud provider | Scaleway |
| Operating system | Ubuntu 22.04 LTS |
| Public IPv4 | `51.159.142.102` |
| SSH user | `root` |
| SSH port | `22` |
| Domain | `cloudone-vnieto-j-cgerner.duckdns.org` |
| Remote deployment directory | `/opt/cloud-1` |

These are the configured deployment values, not a live availability check. If the VPS IP changes, update the inventory, DuckDNS record and the Makefile's `VPS` default (or override it at runtime).

### 4.2 Ansible inventory

`ansible/inventory.ini`:

```ini
[cloud]
cloud1 ansible_host=51.159.142.102

[cloud:vars]
ansible_user=root
ansible_port=22
```

The inventory identifies the managed node. No absolute path to a personal SSH key is required. OpenSSH can use its default identity files, local SSH configuration or an SSH agent.

### 4.3 Group variables

`ansible/group_vars/cloud/main.yml`:

```yaml
---
project_dir: /opt/cloud-1

domain_name: "cloudone-vnieto-j-cgerner.duckdns.org"
letsencrypt_email: "victornieto-juan@live.fr"

mysql_database: "wordpress"
mysql_user: "wp_user"
mysql_password: "{{ vault_mysql_password }}"
mysql_root_password: "{{ vault_mysql_root_password }}"

wp_title: "cloud_1"
wp_admin_user: "admin"
wp_admin_email: "victornieto-juan@live.fr"
wp_admin_password: "{{ vault_wp_admin_password }}"

wp_user: "victor"
wp_user_email: "victornieto-juan+wpuser@live.fr"
wp_user_password: "{{ vault_wp_user_password }}"

wordpress_db_host: "mariadb:3306"
```

`project_dir` is a path on the remote VPS, not a path on the evaluator's computer. Passwords are references to encrypted Vault variables rather than plaintext values.

### 4.4 Deploying to a different VPS

To change only the control node, do not edit the inventory or application settings: authorize its SSH key and use the same Vault password.

To deploy on another VPS:

1. Provision an appropriate Ubuntu instance and authorize your SSH key.
2. Copy or update the inventory with the new IP and SSH account.
3. Point a domain to the new IP and update `domain_name` and the certificate contact email if needed.
4. Prepare the correct encrypted Vault variables. Use a separate environment and separate credentials when appropriate.
5. Deploy with the selected inventory and explicitly target the correct VPS for maintenance.

```bash
cp ansible/inventory.ini ansible/inventory-test.ini
# Edit the copied inventory and configure DNS before deploying.
make deploy INVENTORY=ansible/inventory-test.ini
make ps VPS=root@<new-vps-ip>
```

The `VPS` variable used by direct SSH maintenance commands is independent of `INVENTORY` in the Makefile. If `project_dir` is changed, also override `PROJECT_DIR` for maintenance.

## 5. SSH access and bootstrap

Ansible requires an already reachable SSH account. Initial VPS creation, DNS configuration and SSH authorization are prerequisites to the playbook; the playbook cannot configure access before it can connect.

### 5.1 Check the evaluator's public key

On the local computer:

```bash
ls -la ~/.ssh/
cat ~/.ssh/id_ed25519.pub
```

Use the evaluator's actual public key file (which may have another name, such as `id_rsa.pub`). If no key exists, generate one:

```bash
ssh-keygen -t ed25519
```

Only the public key should be shared. The private key remains on its owner's computer.

### 5.2 Authorize the public key on Scaleway

The supplied Scaleway image manages `/root/.ssh/authorized_keys` using `scw-fetch-ssh-keys`. Direct edits to that generated file may be lost at reboot.

An authorized administrator can add the evaluator's public key through the Scaleway project configuration or use the instance-specific file indicated by the image:

```bash
# On the VPS, from an existing authorized session:
nano /root/.ssh/instance_keys
scw-fetch-ssh-keys --upgrade
```

Append the evaluator's complete public key on its own line. Preserve existing administrative and school-provided keys. Root access should only be granted with the appropriate authorization, and temporary access should be revoked after evaluation.

### 5.3 Test access

On the local computer:

```bash
ssh root@51.159.142.102
```

Check a new server's host key fingerprint independently before trusting it. `known_hosts` identifies servers; `authorized_keys` identifies clients allowed to log in. Do not disable SSH host key verification to avoid the prompt.

If using an encrypted private key and an SSH agent is available:

```bash
ssh-add ~/.ssh/id_ed25519
```

Ansible can then use the agent without requiring the private key passphrase for each connection.

## 6. Local dependencies and Makefile

### 6.1 Python dependencies

`requirements.txt` declares the local Python dependencies. Pin `ansible-core` to the exact version tested with the project, using `ansible-core==<tested-version>` (replace the placeholder with a real version).

The version must support the Python versions on both the control node and the managed node. To identify the installed version in an existing working environment:

```bash
.venv/bin/python -m pip show ansible-core
```

For stronger dependency reproducibility, a clean, tested environment can also be used to generate a complete dependency snapshot:

```bash
.venv/bin/python -m pip freeze > requirements.txt
```

`ansible-core` does not install all external Galaxy collections. If any role uses external modules such as `community.general` or `community.docker`, declare their tested versions in a separate `requirements.yml` and include collection installation in the bootstrap. Verify this against the actual roles.

### 6.2 Automatic local bootstrap

```text
make deploy
    |
    +-- setup
    |   +-- Create .venv if installation is required
    |   +-- Install requirements.txt
    |   +-- Write .venv/.installed after successful installation
    |
    +-- .venv/bin/ansible-playbook
        +-- Load inventory and encrypted variables
        +-- Connect to the VPS over SSH
        +-- Execute the provisioning roles
```

The Makefile uses relative repository paths and calls the executables inside `.venv/bin/` directly. No `source .venv/bin/activate` is necessary.

Make checks the installation marker against the requirements file. On an unchanged local environment, subsequent invocations skip dependency installation. If the virtual environment is damaged, moved, or must be rebuilt with a different Python version, use `make clean-local` followed by `make setup`.

### 6.3 Available commands

Run from the root of the repository.

| Command | Description |
| --- | --- |
| `make` / `make help` | Show available targets |
| `make setup` | Prepare the local Ansible environment |
| `make ping` | Test Ansible connectivity |
| `make deploy` | Deploy the complete infrastructure with Vault |
| `make deploy-vault` | Alias for `make deploy` |
| `make syntax` | Check playbook syntax |
| `make inventory` | Display the inventory graph without listing secret values |
| `make ssh` | Open an SSH session on the configured VPS |
| `make ps` | Show Docker Compose services on the VPS |
| `make logs` | Display recent container logs |
| `make restart` | Explicitly restart the remote application stack |
| `make clean-local` | Remove the local Python virtual environment only |

Supported overrides include `PYTHON`, `INVENTORY`, `PLAYBOOK`, `HOST`, `SSH_ARGS`, `VAULT_ARGS`, `VPS`, `PROJECT_DIR` and `SSH_OPTIONS`.

```bash
make setup PYTHON=python3
make deploy SSH_ARGS="--private-key $HOME/.ssh/id_ed25519"
make ssh SSH_OPTIONS="-i $HOME/.ssh/id_ed25519"
```

The Makefile passes `--ask-vault-pass` by default to Ansible commands that load the encrypted group variables. SSH key authentication does not require `--ask-pass`, which is intended for SSH password authentication.

### 6.4 Manual equivalent (for debugging)

If needed, the following commands perform the local setup and deployment without Make:

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/ansible -i ansible/inventory.ini cloud -m ping --ask-vault-pass
.venv/bin/ansible-playbook -i ansible/inventory.ini ansible/playbook.yml --ask-vault-pass
```

## 7. Ansible provisioning

`ansible/playbook.yml` orchestrates the infrastructure:

```yaml
---
- name: Deploy Cloud-1 infrastructure
  hosts: cloud
  become: true
  gather_facts: true

  roles:
    - common
    - docker
    - firewall
    - deploy
```

- `hosts: cloud`: targets the inventory group.
- `become: true`: enables privilege escalation when needed.
- `gather_facts: true`: gathers information about the managed host before executing the roles (OS, architecture, network and other system facts).

| Role | Responsibilities |
| --- | --- |
| `common` | Update the APT cache, install base packages, create project and secret directories, and write secret files with restrictive permissions. |
| `docker` | Remove conflicting packages, configure the Docker GPG key and APT repository, install Docker Engine and Compose, enable the Docker service, and verify versions. |
| `firewall` | Install UFW, configure default policies, allow SSH/HTTP/HTTPS, and enable the firewall. |
| `deploy` | Generate Compose and environment files, copy custom Docker build contexts, create Certbot directories, configure Nginx, start containers, obtain TLS certificates when required, install the renewal cron job and check running services. |

### Inspect host facts

```bash
.venv/bin/ansible -i ansible/inventory.ini cloud \
  -m setup -a 'filter=ansible_distribution*' --ask-vault-pass
```

Host facts allow tasks to adapt to the target, for example when selecting the correct distribution release for an APT repository. This does not imply support for arbitrary operating systems; Ubuntu 22.04 LTS is the documented target.

## 8. Docker services

The stack uses custom Dockerfiles adapted from the Inception project, rather than deploying the official application images directly.

| Service | Expected container | Image | Network port |
| --- | --- | --- | --- |
| Nginx | `cloud1_nginx` | `cloud1_nginx:local` | `80`, `443` (published) |
| WordPress | `cloud1_wordpress` | `cloud1_wordpress:local` | `9000` (internal) |
| MariaDB | `cloud1_mariadb` | `cloud1_mariadb:local` | `3306` (internal) |

### Nginx

Public entry point. Serves HTTP and HTTPS, redirects normal HTTP traffic to HTTPS after certificate setup, terminates TLS, forwards PHP requests to WordPress PHP-FPM and serves ACME challenge files for Certbot.

### WordPress / PHP-FPM

Runs the WordPress application, connects to MariaDB, initializes the site and creates the administrator and secondary user on first installation. Persistent storage keeps the application files across container recreations.

### MariaDB

Stores the WordPress database, including posts, comments, users and settings. Its data is kept in a persistent Docker volume. It must not publish port 3306 on the host. WordPress similarly must not publish port 9000 on the host.

## 9. Secrets management

### 9.1 Ansible Vault

```text
Encrypted vault.yml in the Git repository
             |
             | Decrypted by Ansible at runtime
             v
Protected secret files on the VPS
             |
             | Docker Compose secrets
             v
/run/secrets/ inside the relevant containers
```

Encrypted file: `ansible/group_vars/cloud/vault.yml`.

Expected variables (illustrative values only, never commit this plaintext example):

```yaml
---
vault_mysql_password: "<database-user-password>"
vault_mysql_root_password: "<database-root-password>"
vault_wp_admin_password: "<wordpress-admin-password>"
vault_wp_user_password: "<wordpress-user-password>"
```

The encrypted file begins with an Ansible Vault header, for example `$ANSIBLE_VAULT;1.1;AES256`.

### 9.2 Vault commands

Run `make setup` first. Use the existing encrypted file for evaluation; do not generate or change the passwords of a running environment merely to redeploy it.

```bash
# Create a new encrypted file if it does not exist
.venv/bin/ansible-vault create ansible/group_vars/cloud/vault.yml

# View or edit an existing encrypted file
.venv/bin/ansible-vault view ansible/group_vars/cloud/vault.yml
.venv/bin/ansible-vault edit ansible/group_vars/cloud/vault.yml

# Encrypt an existing plaintext file
.venv/bin/ansible-vault encrypt ansible/group_vars/cloud/vault.yml

# Change the Vault encryption password (not the application passwords)
.venv/bin/ansible-vault rekey ansible/group_vars/cloud/vault.yml
```

Do not commit the Vault password, plaintext secrets, SSH private keys or `.venv/`. Do not display decrypted Vault content during a public evaluation. Changing an application password requires coordinating the change with the existing database and application credentials.

### 9.3 Docker Compose secrets

The `common` role creates the following files on the VPS:

| Remote file under `/opt/cloud-1/secrets/` | Path inside the relevant container |
| --- | --- |
| `db_root_password.txt` | `/run/secrets/db_root_password` |
| `db_password.txt` | `/run/secrets/db_password` |
| `wp_admin_password.txt` | `/run/secrets/wp_admin_password` |
| `wp_user_password.txt` | `/run/secrets/wp_user_password` |

Expected host permissions: `0700` for the secrets directory and `0600` for individual files. An example Ansible task:

```yaml
- name: Create db password secret
  ansible.builtin.copy:
    content: "{{ mysql_password }}"
    dest: "{{ project_dir }}/secrets/db_password.txt"
    owner: root
    group: root
    mode: "0600"
  no_log: true
```

Compose secrets provide scoped file-based access to containers; they do not encrypt the host-side files at rest. The host permissions and access control remain important.

## 10. HTTPS and certificate renewal

### 10.1 DNS and initial issuance

The DuckDNS hostname must resolve to `51.159.142.102` for the default deployment. Verify before running Certbot:

```bash
dig +short A cloudone-vnieto-j-cgerner.duckdns.org
```

Expected result: `51.159.142.102`. If an AAAA record exists, ensure IPv6 also leads to the correct server or remove the incorrect record. Port 80 must be reachable for the HTTP-01 challenge.

The deployment role is designed to:

1. Check for an existing certificate.
2. Use a temporary HTTP Nginx configuration when initial issuance is needed.
3. Serve Certbot's ACME challenge files.
4. Obtain the Let's Encrypt certificate.
5. Switch to the HTTPS configuration and reload or restart Nginx as needed.

| Remote path | Purpose |
| --- | --- |
| `/opt/cloud-1/certbot/conf/` | Certificate and renewal configuration |
| `/opt/cloud-1/certbot/www/` | HTTP challenge webroot |

### 10.2 Renewal

The deployment installs a daily cron job scheduled for 03:00 in the cron environment's timezone. It checks certificate renewal using Certbot and reloads Nginx after a successful command.

The documented renewal task uses the following pattern:

```yaml
- name: Add cron job for Let's Encrypt renewal
  ansible.builtin.cron:
    name: "Renew Cloud-1 Let's Encrypt certificate"
    minute: "0"
    hour: "3"
    job: >-
      cd {{ project_dir }} &&
      docker run --rm
      -v {{ project_dir }}/certbot/www:/var/www/certbot
      -v {{ project_dir }}/certbot/conf:/etc/letsencrypt
      certbot/certbot renew --quiet &&
      docker compose exec -T nginx nginx -s reload
```

On the VPS, inspect the root crontab:

```bash
crontab -l
```

An optional renewal test (run on the VPS):

```bash
cd /opt/cloud-1
docker run --rm \
  -v /opt/cloud-1/certbot/www:/var/www/certbot \
  -v /opt/cloud-1/certbot/conf:/etc/letsencrypt \
  certbot/certbot renew --dry-run
```

Use the existing image/configuration if the role pins Certbot differently. Avoid repeated production issuance to prevent hitting CA rate limits.

## 11. Deployment verification

### 11.1 Ansible checks

```bash
make inventory
make syntax
make ping
make deploy
```

Expected connection output:

```text
cloud1 | SUCCESS => {
    "changed": false,
    "ping": "pong"
}
```

Expected play recap after successful provisioning (task counts vary):

```text
PLAY RECAP
cloud1 : ... unreachable=0 failed=0 ...
```

### 11.2 Services and images

From the control node:

```bash
make ps
make logs
```

Or on the VPS:

```bash
make ssh
cd /opt/cloud-1
docker compose ps
docker image ls | grep cloud1
docker compose logs nginx --tail=80
docker compose logs wordpress --tail=80
docker compose logs mariadb --tail=80
```

Expected services and representative port output:

```text
NAME               IMAGE                    PORTS
cloud1_nginx       cloud1_nginx:local       0.0.0.0:80->80/tcp, 0.0.0.0:443->443/tcp
cloud1_wordpress   cloud1_wordpress:local   9000/tcp
cloud1_mariadb     cloud1_mariadb:local     3306/tcp
```

Actual formatting and IPv6 bindings may differ. The database and PHP-FPM must not have public host port mappings.

### 11.3 Public access

```bash
dig +short A cloudone-vnieto-j-cgerner.duckdns.org
curl -I http://cloudone-vnieto-j-cgerner.duckdns.org
curl -I https://cloudone-vnieto-j-cgerner.duckdns.org
```

Expected behavior:

- DNS returns the configured VPS address.
- HTTP redirects to HTTPS (typically `301` or `308`).
- HTTPS presents a valid certificate and serves the site (typically `200`, possibly following an application redirect).

To inspect the presented certificate:

```bash
openssl s_client -connect cloudone-vnieto-j-cgerner.duckdns.org:443 \
  -servername cloudone-vnieto-j-cgerner.duckdns.org </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

### 11.4 Firewall

On the VPS:

```bash
ufw status verbose
ss -lntp
docker compose -f /opt/cloud-1/docker-compose.yml ps
```

Expected UFW policy: deny incoming by default, allow outgoing, with inbound TCP rules for `22`, `80` and `443`. Verify the exposed ports from a separate authorized client as well. Docker-published ports can bypass some UFW filtering paths, so the Compose port mappings must also be checked.

## 12. Idempotence and reproducibility

Portability, reproducibility and idempotence are separate properties:

| Property | Goal |
| --- | --- |
| Portability | Deploy from another compatible computer without editing personal paths. |
| Reproducibility | Obtain an equivalent environment from the same configuration and controlled dependencies. |
| Idempotence | Reapply the same configuration without unnecessary changes or data loss. |

The Makefile makes local bootstrap repeatable. Remote idempotence depends on how each Ansible role and container entrypoint is implemented.

### 12.1 Run the playbook twice

```bash
make deploy
make ps
make deploy
make ps
```

The first run may install packages, create directories, build images and initialize the application. The second run should converge on the existing state. Ideally, if nothing changed, the second recap reports `changed=0` with `failed=0` and `unreachable=0`. Cache refreshes or other legitimate operations may still report changes; investigate unexpected changes rather than suppressing them.

Verify that:

- Existing Docker containers are not unnecessarily restarted or recreated.
- Existing valid TLS certificates are reused.
- Firewall and cron entries are not duplicated.
- Secrets are not regenerated on every run.
- WordPress and MariaDB are not reinitialized.
- Data remains intact and the application continues to work.

Compare container IDs and start times before and after the second deployment:

```bash
# On the VPS:
cd /opt/cloud-1
docker compose ps -q | xargs -r docker inspect \
  --format '{{.Name}} {{.Id}} {{.State.StartedAt}}'
```

A successful play recap alone does not prove idempotence. The tests in the next section verify persistence independently. Strict reproducibility also requires controlling Docker base images, system packages and any external collections; pinning Python dependencies alone is not sufficient.

## 13. Data persistence

The project uses two persistent Docker volumes, declared as `mariadb_data` and `wordpress_data` in Compose. Docker may prefix the actual volume names with the Compose project name.

- MariaDB stores the WordPress database, including comments, posts and users.
- WordPress stores persistent application files.

### 13.1 Create a test comment

Open the website, create or open a WordPress post, and add a comment such as `Cloud-1 persistence test`. Approve the comment if moderation is enabled.

### 13.2 Check the database

On the VPS:

```bash
cd /opt/cloud-1
docker compose exec mariadb mariadb -u wp_user -p wordpress \
  -e 'SELECT comment_ID, comment_author, comment_content FROM wp_comments ORDER BY comment_ID DESC LIMIT 5;'
```

Enter the database user password at the prompt. Adapt the table name if a non-default WordPress table prefix is configured. The test comment should appear. Using `-p` without supplying the password on the command line avoids exposing it in process arguments.

### 13.3 Restart containers

```bash
docker compose restart
```

Repeat the SQL query and check the website. The comment should still exist.

### 13.4 Recreate containers without removing volumes

```bash
docker compose down
docker compose up -d
docker compose ps
```

Once the services are ready, repeat the query and check the website. The same comment should be available. Also repeat the test after another `make deploy` from the control node.

**Warning:** `docker compose down -v` removes the Compose-managed volumes. It is not part of a routine restart, redeployment or persistence test.

## 14. Security

The deployment is designed around the following controls:

- SSH public-key authentication and server host-key verification.
- Existing school/provider administrative access preserved.
- Restrictive UFW rules; only the required application ports are published.
- WordPress PHP-FPM and MariaDB are reachable internally, not published publicly.
- HTTPS with Let's Encrypt and automatic renewal checks.
- Vault-encrypted application credentials in the repository.
- File-based Compose secrets and restrictive host permissions.
- `no_log: true` for sensitive Ansible tasks.

Recommended `.gitignore` entries:

```gitignore
.venv/
__pycache__/
*.pyc
*.retry
.env
.env.local
.vault_pass
.vault_password
vault_password.txt
id_rsa
id_ed25519
*.pem
```

Keep the encrypted `vault.yml` tracked if required for deployment, but never commit its decryption password or private keys. Avoid `ansible-inventory --list` with decrypted secrets in a shared terminal; prefer `make inventory`.

The default instance uses root access as supplied by the school. A production environment would normally use a dedicated, appropriately authorized deployment account and audited privilege escalation. Do not change access policies or remove 42 administrative keys without authorization.

## 15. Maintenance and cleanup

### 15.1 Routine maintenance

From the local computer:

```bash
make ssh
make ps
make logs
make restart
```

`make restart` explicitly restarts the stack and can briefly interrupt the application. It is a maintenance operation, not a requirement for an idempotent deployment.

On the VPS, from `/opt/cloud-1`:

```bash
# Inspect services
docker compose ps
docker compose logs --tail=100

# Stop and start without deleting persistent volumes
docker compose down
docker compose up -d

# Force a rebuild only when required
docker compose build --no-cache
docker compose up -d
```

For configuration changes, prefer updating the repository and running `make deploy` rather than editing generated files on the VPS.

### 15.2 Local cleanup (safe for remote data)

```bash
make clean-local
make setup
```

This removes and recreates the local `.venv/` only; it does not reset the VPS or the database.

### 15.3 Destructive reset (optional, authorized test environment only)

**WARNING: the following operations can permanently delete WordPress data, credentials, application files and TLS certificates.** Back up the data first. Confirm the VPS and project directory, and obtain authorization before running these commands. Do not use them during a routine redeployment or on an environment containing data that must be preserved.

On the correct VPS:

```bash
cd /opt/cloud-1
pwd
docker compose ps
docker compose down -v --remove-orphans
docker image rm cloud1_nginx:local cloud1_wordpress:local cloud1_mariadb:local
```

For a complete application-directory reset only, also remove the project's renewal cron entry from the root crontab and then remove `/opt/cloud-1` after confirming backups. Do not delete other cron entries, Docker projects, administrative SSH keys or system files. A clean application reset does not uninstall Docker or restore the original firewall and system package state.

## 16. Troubleshooting

### Ansible is not found

Do not install Ansible globally. Run:

```bash
make setup
.venv/bin/ansible --version
```

If Python cannot create a virtual environment, check that the control node has the appropriate `venv` support. On Ubuntu/Debian this may require the matching `python3-venv` package, installed by a local administrator.

If dependencies are incompatible with the local Python version, select a compatible interpreter using `PYTHON` and rebuild:

```bash
make clean-local
make setup PYTHON=python3
```

Use the actual compatible interpreter name or path instead of `python3` if needed.

### SSH permission denied / unreachable

```bash
ssh -v root@51.159.142.102
make ping
```

Check the inventory, the remote user's authorized public keys, SSH agent, host-key verification, private key selection and network/firewall access. On Scaleway, avoid directly editing the automatically generated `authorized_keys`. If necessary, specify an identity with `SSH_ARGS` as in section 1.

### Host key verification failed

Verify the target's current host key fingerprint through the provider console or another trusted channel. A changed key may indicate a rebuilt instance or an unexpected server identity. Only after independently verifying the change should you update the corresponding local `known_hosts` entry. Do not disable verification globally.

### Vault password error

Check that you have the correct Vault password and encrypted file. The Vault password is distinct from SSH authentication and application passwords. Ensure the command includes `--ask-vault-pass` (the default `make deploy` does).

### No configuration file provided

Docker Compose was likely executed outside the deployment directory. On the VPS:

```bash
cd /opt/cloud-1
docker compose ps
# Or:
docker compose -f /opt/cloud-1/docker-compose.yml ps
```

### 502 Bad Gateway

Nginx may be unable to reach PHP-FPM, WordPress may not be ready, or MariaDB may be unavailable.

```bash
cd /opt/cloud-1
docker compose ps
docker compose logs wordpress --tail=100
docker compose logs mariadb --tail=100
docker compose logs nginx --tail=100
```

Check service names, the internal Docker network and `wordpress:9000` connectivity before making configuration changes.

### MariaDB permission error

Example: `Can't create/write to file './ddl_recovery.log' (Permission denied)`.

Inspect ownership of the data directory and runtime directory. The original implementation documents the following initialization steps in the MariaDB entrypoint:

```bash
mkdir -p /run/mysqld /var/lib/mysql
chown -R mysql:mysql /run/mysqld /var/lib/mysql
chmod 750 /var/lib/mysql
cd /var/lib/mysql
```

These commands belong in the MariaDB container context, not on the host. Check the actual volume configuration and user ownership before applying a fix; do not remove the data volume to fix permissions.

### WordPress email already used

The administrator and secondary WordPress account must have distinct email addresses. Verify `wp_admin_email` and `wp_user_email` in `ansible/group_vars/cloud/main.yml`. If WordPress is already initialized, inspect existing accounts rather than reinitializing the database.

### DNS or Let's Encrypt certificate error

```bash
dig +short A cloudone-vnieto-j-cgerner.duckdns.org
dig +short AAAA cloudone-vnieto-j-cgerner.duckdns.org
curl -I http://cloudone-vnieto-j-cgerner.duckdns.org
```

Check that DNS resolves to the correct VPS, ports 80/443 are reachable, the ACME challenge webroot is served by Nginx, and the certificate configuration matches the selected domain. Review Certbot output and Nginx logs. Avoid repeated production issuance attempts. If command-line DNS and browser behavior differ, check the browser's DNS cache and DNS-over-HTTPS configuration.

### Ansible reports changes on every deployment

Identify which tasks report changes during the second run. Inspect command/shell tasks, unconditional container restarts, forced image rebuilds, template writes, secret generation and certificate issuance. Prefer state-aware modules, explicit conditions and handlers. Only set `changed_when` according to actual task behavior, not to hide changes.

## 17. Evaluation checklist

Use this checklist to validate the documented Cloud-1 goals against the actual project subject and deployment:

- [ ] Clone the repository on a different compatible computer.
- [ ] Confirm SSH authorization and host identity.
- [ ] Confirm that `make ping` automatically prepares local Ansible dependencies.
- [ ] Run `make syntax` and `make deploy` with the correct Vault password.
- [ ] Verify Ansible reports `failed=0` and `unreachable=0`.
- [ ] Verify custom images and the three dedicated application containers.
- [ ] Verify Docker Engine and Compose were provisioned automatically.
- [ ] Confirm DNS and public HTTPS access, including HTTP redirection.
- [ ] Verify that MariaDB and PHP-FPM have no public port mappings.
- [ ] Inspect UFW policy, Docker port mappings and the renewal cron job.
- [ ] Confirm encrypted Vault and protected secret files are used.
- [ ] Run the deployment a second time and investigate unnecessary changes.
- [ ] Test persistence after a restart and container recreation without volume deletion.
- [ ] Revoke temporary evaluator SSH access if it was added for evaluation.

The expected final command remains:

```bash
make deploy
```

The goal is to automate the full server setup and deployment, while keeping initial cloud access, DNS and credentials explicit, and preserving existing application data on repeated runs.
