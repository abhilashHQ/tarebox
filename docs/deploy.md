# Deploying Tarebox

Tarebox runs on one AWS server with Docker Compose: Caddy, web, api, the LLM gateway, worker, Redis
and Postgres ([ADR 0012](decisions/0012-single-vm-deployment.md),
[ADR 0022](decisions/0022-one-server-with-its-own-database.md)). [`infra/server`](../infra/server)
is the Terraform for the server, [`infra/deploy`](../infra/deploy) is the stack that runs on it. This
page is the runbook.

`<domain>` is the hostname Tarebox will serve, for example `app.example.com`. `<ip>` and
`<instance-id>` come from Terraform's output.

## 1. Before you start

- An AWS account with MFA on the root user, an everyday login that isn't root, and a monthly budget
  with email alerts. If the account runs on credits, leave credits out of the budget, or it reads
  zero while they drain.
- Terraform 1.10 or newer, the AWS CLI, and its
  [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html).
- A domain whose DNS you can edit.
- The commit you want to run is on `main` with its CI finished, because the server pulls `main` and
  the images CI published.

## 2. Create the server

This is the step that starts costing money: about $43 a month always on, about $7 stopped, before tax
(prices in ADR 0022).

```bash
terraform -chdir=infra/server init
terraform -chdir=infra/server apply
```

It prints `ip`, `instance_id` and `connect`. Terraform keeps its state in `infra/server`, on your
machine and out of git. Run it from the same checkout every time and keep that file.

The server sets itself up on first boot (`init.sh`): system updates, this repository's `infra/deploy`
folder in `/opt/tarebox`, then `bootstrap.sh` (Docker, gVisor, 4 GB of swap, security updates) and
`init-env.sh`, which writes `.env` with the secrets it can generate. It may restart once at the end.

## 3. Point DNS at it

Add an `A` record for `<domain>` pointing to `<ip>` (TTL 300) before the first start: Caddy asks Let's
Encrypt for a certificate as soon as it starts, and that needs the name to resolve to the server.

```bash
nslookup <domain>    # should print <ip>
```

## 4. Connect

There is no SSH. Run the `connect` command Terraform printed, or use EC2 → Connect → Session Manager in
the console, then become the user that owns the stack:

```bash
sudo su - ubuntu
cloud-init status --wait                  # done, once the first boot has finished
cd /opt/tarebox/infra/deploy
docker info --format '{{json .Runtimes}}' | grep -o runsc | head -1    # runsc
```

If `cloud-init` says `error`, the reason is at the end of `/var/log/cloud-init-output.log`. Both scripts
are safe to run again: `sudo bash bootstrap.sh`, then `bash init-env.sh`.

Check that a container can't get a token for the instance's metadata, which every read of it needs.
This should time out:

```bash
docker run --rm curlimages/curl -sS -m 3 -X PUT http://169.254.169.254/latest/api/token \
  -H 'X-aws-ec2-metadata-token-ttl-seconds: 60'
```

## 5. Configure Tarebox

Make the sign-in password's hash on your own machine. Use a long random password from a password
manager; the server only ever stores the hash.

```bash
corepack pnpm --filter @tarebox/web auth:hash    # prints TAREBOX_PASSWORD_HASH=scrypt:...
```

On the server, `nano .env` and set:

| Variable                       | Value                                               |
| ------------------------------ | --------------------------------------------------- |
| `TAREBOX_DOMAIN`               | `<domain>`                                          |
| `TAREBOX_PASSWORD_HASH`        | from above                                          |
| `GEMINI_API_KEY`               | the key for the default model                       |
| `LLM_PROVIDER`, `LLM_MODEL`    | only to change the default model                    |
| `GATEWAY_LANES`                | one lane per provider key, if you use more than one |
| `GITHUB_APP_ID`                | the GitHub App's id; empty turns publishing off     |
| `GITHUB_APP_CLIENT_SECRET`     | turns on Connect GitHub in Settings                 |
| `TAREBOX_TAG`, `SANDBOX_IMAGE` | only to pin a version: a commit sha, not `latest`   |

`init-env.sh` has already set `DOCKER_GID`, `POSTGRES_PASSWORD`, `SESSION_SECRET`,
`DEFAULT_TENANT_API_KEY`, `GATEWAY_TOKEN` and `KEY_ENCRYPTION_SECRET`. Leave `POSTGRES_PASSWORD` alone
after the first start: Postgres only reads it when it creates the database.

The GitHub App's private key goes in `github-app.pem`, which `init-env.sh` left empty next to `.env`.
Paste it in, then press Enter and Ctrl+D. Without a GitHub App, leave the file empty.

```bash
cat > github-app.pem
```

**Copy `.env` into your password manager.** `KEY_ENCRYPTION_SECRET` opens the provider keys people save
in Settings ([ADR 0021](decisions/0021-workspace-provider-keys.md)); if it is lost or changed, those
keys have to be added again. The daily snapshot has a copy, but only for 7 days.

In the GitHub App's settings, add `https://<domain>/github/callback` as a callback URL and
`https://<domain>/github/setup` as the setup URL, then use **Connect GitHub** in Tarebox's settings.
Organizations can't be connected there yet
([ADR 0020](decisions/0020-connecting-github-accounts.md)), so bind those by hand with the
installation's id. The tenant commands run on the server, once the stack is up. `key` prints the new
key once, so save it right away.

```bash
docker compose exec api node scripts/tenant.ts bind default 123456
docker compose exec api node scripts/tenant.ts create acme --weight 2
docker compose exec api node scripts/tenant.ts key acme --name ci
docker compose exec api node scripts/tenant.ts list
```

## 6. Start it

CI builds the images on every push to `main` once the checks pass, and publishes them as
`ghcr.io/abhilashhq/tarebox-{web,api,gateway,worker,sandbox}`, tagged `latest` and with the full commit
sha. They are public, so the server needs no login.

```bash
docker compose --profile image pull
docker compose up -d
docker compose ps -a
```

`migrate` should be `Exited (0)` and everything else running, with web, api and the gateway healthy.
Then open `https://<domain>`, sign in, and send a question about a public repository to check the whole
path.

```bash
curl -s https://<domain>/healthz           # {"ok":true}
curl -sI http://<domain>/ | head -1        # 308, redirect to https
docker compose logs -f worker              # each turn's steps and timings
```

## Operating

| Task                | Command                                                                                    |
| ------------------- | ------------------------------------------------------------------------------------------ |
| Logs                | `docker compose logs -f --tail 100 <service>`                                              |
| Deploy the latest   | `git pull && docker compose --profile image pull && docker compose up -d`                  |
| Pin or roll back    | set `TAREBOX_TAG` and the sandbox image's tag to a commit sha, then the same two commands  |
| Restart one service | `docker compose restart <service>`                                                         |
| Resource use        | `docker stats`, `free -h`, `docker system df`                                              |
| Database shell      | `docker compose exec postgres psql -U tarebox`                                             |
| Sign out everywhere | change `SESSION_SECRET`, then `docker compose up -d web`                                   |
| Change the password | new `TAREBOX_PASSWORD_HASH`, then `docker compose up -d web`                               |
| Pause to save cost  | `aws ec2 stop-instances --instance-ids <instance-id>`, later `aws ec2 start-instances ...` |
| Resize              | `terraform apply -var instance_type=...`, which stops and starts the server                |

The `docker compose` and `git` commands run in `/opt/tarebox/infra/deploy`. `git pull` updates only that
folder; the images bring everything else. `up -d` applies new migrations before it replaces the
services. A rollback doesn't undo a migration. Run `docker image prune -f` now and then to drop old
image layers.

A redeploy waits up to 10 minutes for active turns to finish (`stop_grace_period`). The stack starts
again by itself when the server does (`restart: unless-stopped`). A stopped server keeps its disk and IP,
so DNS stays valid.

## Backups

A snapshot of the whole disk is taken every day around 02:00 IST and kept for 7 days, also while the
server is stopped.

```bash
aws ec2 describe-snapshots --owner-ids self --filters Name=tag:backup,Values=tarebox-daily \
  --query 'sort_by(Snapshots,&StartTime)[].[SnapshotId,StartTime,State]' --output table
```

To go back to one, replace the server's disk with it. The server has to be running and restarts by itself.
Everything written since the snapshot is gone from it. The old disk is kept, detached and still billed,
until you delete it. Only snapshots of this server's own disk work, not copies of them.

```bash
aws ec2 create-replace-root-volume-task --instance-id <instance-id> --snapshot-id <snapshot-id>
```

Afterwards, check that the new disk has the tag `backup=tarebox-daily`, or it won't be backed up.

## Troubleshooting

- **Session Manager can't connect:** the first boot hasn't finished, the server is stopped, or it has
  no way out to the internet. EC2 → Monitor and troubleshoot → Get system log shows the boot output.
- **No certificate / browser warning:** DNS doesn't resolve to the Elastic IP yet, or port 80 is
  closed in the security group; `docker compose logs caddy` shows the ACME error. Caddy retries on
  its own.
- **502 from Caddy:** web isn't healthy; `docker compose ps` and `docker compose logs web`.
- **Sign-in says it isn't configured:** `TAREBOX_PASSWORD_HASH` or `SESSION_SECRET` is empty, or the
  secret is shorter than 32 characters.
- **The api, gateway and worker don't start:** a migration failed; `docker compose logs migrate`.
- **Every repository turn fails with an unknown runtime `runsc`:** gVisor isn't registered with Docker;
  run `sudo bash bootstrap.sh` again.
- **Turns fail with `setup_failed` or are killed:** memory or disk; `docker stats` while a turn
  runs, `df -h`. Lower `WORKER_CONCURRENCY` and `SESSION_SANDBOXES_MAX` to 1 if memory is tight.
- **Worker can't reach Docker** (`EACCES /var/run/docker.sock`): `DOCKER_GID` doesn't match
  `getent group docker`.
- **Publishing fails:** the account that owns the repository isn't connected in Settings, the GitHub
  App can't see that repository, or the key file isn't
  readable by uid 1000 (`ls -ln github-app.pem` should show 1000; `sudo chown 1000:1000` if not).
- **The instance type isn't offered:** some accounts and regions restrict instance types; any x86
  type with 2 vCPU and 8 GiB (`t3.large`, `m7i-flex.large`) runs the same stack.
