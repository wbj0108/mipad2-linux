#!/usr/bin/env bash
# Watch for the tablet coming up in Linux (SSH) or emitting netconsole output.
LOG=/tmp/mipad2/work/watch-boot.log
IP=192.168.2.187
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o BatchMode=yes -o LogLevel=ERROR"
: > "$LOG"
for i in $(seq 1 720); do
  ts=$(date +%H:%M:%S)
  if out=$(ssh $SSHOPT pluto@$IP 'echo LINUX_UP; hostname; uname -r; ip -br addr; ls /lib/modules' 2>/dev/null); then
    echo "[$ts] $out" >> "$LOG"
    echo "[$ts] LINUX IS UP" >> "$LOG"
    break
  fi
  if timeout 8 ssh $SSHOPT Administrator@$IP 'cmd /c echo WINDOWS_UP' >/dev/null 2>&1; then
    echo "[$ts] windows" >> "$LOG"
  else
    echo "[$ts] offline" >> "$LOG"
  fi
  n=$(wc -c < /tmp/mipad2/work/netconsole.log 2>/dev/null || echo 0)
  echo "[$ts] netconsole_bytes=$n" >> "$LOG"
  sleep 15
done
