#!/bin/sh
# acpid action for the Mi Pad 2 lid switch (hall sensor / cover switch).
#
# IMPORTANT: acpid executes an action for an *input layer* event without
# passing any event text - argv holds only what the rule's action line
# contains and stdin is a closed fd.  The open/close distinction therefore
# has to come from the rule itself (see mipad2-lid.acpi: one rule per
# state), not from the event string.
#
# usage: mipad2-lid-handler.sh close|open
set -u

state="${1:-${*:-}}"

if [ -z "$state" ]; then
	# last resort: ask the kernel what the lid is doing
	raw="$(cat /proc/acpi/button/lid/state 2>/dev/null || true)"
	case "$raw" in
	*closed*) state=close ;;
	*open*) state=open ;;
	esac
fi

session_user=pluto
session_display=:0
session_xauthority=/home/pluto/.Xauthority

dpms() {
	logger -t mipad2-lid "$1: DPMS $2"
	if ! sudo -u "$session_user" env \
		DISPLAY="$session_display" \
		XAUTHORITY="$session_xauthority" \
		xset dpms force "$2"; then
		logger -t mipad2-lid "ERROR: xset dpms force $2 failed"
		return 1
	fi
}

case "$state" in
close) dpms close off ;;
open) dpms open on ;;
*) logger -t mipad2-lid "ignored state: ${state:-<empty>}" ;;
esac
