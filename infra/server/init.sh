#!/bin/bash
# User data: runs once on first boot, output in /var/log/cloud-init-output.log. Leaves the deploy
# folder in /opt/tarebox, Docker and gVisor installed, and an .env waiting for the last few values.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get upgrade -y -q
apt-get install -y -q git

install -d -m 750 -o ubuntu -g ubuntu /opt/tarebox
as_ubuntu() { sudo -H -u ubuntu "$@"; }
as_ubuntu git clone -q --filter=blob:none --no-checkout https://github.com/abhilashHQ/vouch.git /opt/tarebox
as_ubuntu git -C /opt/tarebox sparse-checkout set --no-cone '/infra/deploy/'
as_ubuntu git -C /opt/tarebox checkout -q main

bash /opt/tarebox/infra/deploy/bootstrap.sh
as_ubuntu bash /opt/tarebox/infra/deploy/init-env.sh

if [ -f /var/run/reboot-required ]; then reboot; fi
