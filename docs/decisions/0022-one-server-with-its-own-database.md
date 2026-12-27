# 0022. One server with its own database, gVisor sandboxes and no SSH

- Status: Accepted
- Date: 2026-12-27
- Supersedes: [0012](0012-single-vm-deployment.md) on where Postgres runs,
  [0013](0013-hosting-on-aws-ec2.md) on the instance type, the region, SSH and how the server is
  created

## Context

[0012](0012-single-vm-deployment.md) put Postgres on Neon so the VM would hold nothing that needs a
backup. Two things changed since:

- The run queue moved into Postgres ([0018](0018-tenancy-and-fair-queueing.md)). The worker holds a
  `LISTEN` connection open and polls every 2 seconds, and Neon bills for the time its compute is
  awake. At the smallest size, 0.25 CU, a month awake is about 182 CU-hours. The free plan includes
  100, and the paid plan's $0.106 per CU-hour makes it about $19 a month, close to half the price of
  the server.
- The fleet work ([0017](0017-sandbox-fleet.md)) measured gVisor at about 4% of a turn. The single
  server still ran repo code on plain Docker, next to the provider keys.

[0013](0013-hosting-on-aws-ec2.md) also had the server set up by hand in the console, with SSH open to
the operator's address, which changes on a home connection.

## Decision

- **Postgres runs in the Compose stack**, on the server's disk, reachable only on the Compose network.
  A one-shot `migrate` service applies migrations before the API, gateway and worker start.
- **The backup is a daily snapshot of the whole disk**, kept for 7 days. The database, its write-ahead
  log and `.env` are on that one disk, so a snapshot is a single moment that Postgres recovers from as
  it would from a power cut.
- **Sandboxes run on gVisor by default** (`SANDBOX_RUNTIME=runsc`), the same pinned release as the
  fleet. CI runs the sandbox, agent and worker integration tests on it.
- **Containers can't read instance metadata.** Every read needs a token, and with a hop limit of 1 the
  token never gets past Docker's bridge. The server's role can open a Session Manager shell and is
  denied every Parameter Store read.
- **Terraform creates the server** (`infra/server`), separately from the fleet in `infra/aws`: a
  `t3a.large` (2 vCPU, 8 GiB, x86) in `ap-south-1` with a 40 GiB gp3 disk, a fixed IP and its own VPC.
  Terraform refuses to destroy it, because the disk is the database.
- **Session Manager is the only shell.** No SSH port and no key pair. The GitHub App key, the one file
  that has to get there, is pasted into the session.

Prices in `ap-south-1`, before tax: $0.0493 an hour for the instance, $0.005 an hour for the IP and
$0.0912 per GB-month for the disk. Always on, that is about $43 a month. Stopped, about $7. Snapshots
are $0.05 per GB-month of changed data.

## Alternatives considered

**Staying on Neon.** Point-in-time restore and no database to look after, for about $19 a month more,
plus a network round trip on every query.

**RDS.** Managed backups too, but a second instance that is billed around the clock.

**`m7i-flex.large`, from 0013.** Faster cores and no CPU credits at about twice the hourly price. Turns
mostly wait on the model, so the cheaper type fits. The type is a Terraform variable.

**A nightly `pg_dump` to S3.** Restores one table without a whole disk, but leaves out `.env`, and
without `KEY_ENCRYPTION_SECRET` the saved provider keys can't be opened. Worth adding once there is
data that a day-old snapshot isn't good enough for.

## Consequences

- Up to a day of chats can be lost if the disk fails. A restore means a new volume from a snapshot,
  and the site is down while that happens.
- `t3a` runs on CPU credits. Beyond its 30% baseline a long busy stretch costs $0.05 per vCPU-hour, at
  most about $0.07 an hour on top of the instance.
- If the instance can't reach AWS there is no way in except a reboot, or attaching the disk elsewhere.
- gVisor doesn't notice when Docker takes a sandbox's network away after an install. The network is cut
  (the integration tests check it by name and by address), but a repo's tests that call out hang until
  they time out instead of failing at once. The next turn starts from the cached dependency image with no
  network at all and fails fast. The Codex engine needs to rejoin the network after an install, so it
  can't be used with gVisor on a repository that installs dependencies. It isn't part of this deployment.
- A sandbox's disk limit works in whole GiB on gVisor. The limits in use, 1 and 2 GiB, already are.
- Postgres shares 8 GiB with the sandboxes, so it is capped at 512 MB.
