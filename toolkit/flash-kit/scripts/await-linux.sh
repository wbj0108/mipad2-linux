#!/bin/bash
# Wait for the tablet to come back as Linux (pluto@192.168.2.187) and report.
IP=192.168.2.187
SSHOPT="-o ConnectTimeout=6 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PreferredAuthentications=publickey"
for i in $(seq 1 60); do
  ts=$(date '+%H:%M:%S')
  # Windows host is up?
  w=$(nc -z -w2 $IP 22 2>/dev/null && echo open || echo closed)
  # Linux host as pluto?
  l=$(ssh $SSHOPT -i ~/.ssh/id_ed25519 pluto@$IP 'uname -a; hostname' 2>/dev/null | tr '\n' ' ')
  if [ -n "$l" ]; then
    echo "[$ts] LINUX_UP: $l"
    exit 0
  fi
  echo "[$ts] port22=$w linux=no"
  sleep 10
done
echo "TIMEOUT: linux did not come up"
exit 1
