#!/bin/sh
# Install the Mi Pad 2 lid-switch handling on the tablet.
#
#   lid close -> screen off (DPMS), lid open -> screen on
#
# Two acpid rules are needed because acpid executes an action for an
# input-layer event *without* passing any event text: the open/close
# distinction has to come from the rule, not from the event.
set -eu

SRC_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
HANDLER=/usr/local/sbin/mipad2-lid-handler.sh

install -d -m 0755 /usr/local/sbin /etc/acpi/events
install -m 0755 "$SRC_DIR/mipad2-lid-handler.sh" "$HANDLER"
install -m 0644 "$SRC_DIR/mipad2-lid-close.acpi" /etc/acpi/events/mipad2-lid-close
install -m 0644 "$SRC_DIR/mipad2-lid-open.acpi"  /etc/acpi/events/mipad2-lid-open

# acpid must be able to log events for debugging
if grep -q '^#OPTIONS=""' /etc/default/acpid 2>/dev/null; then
	sed -i 's/^#OPTIONS=""/OPTIONS="-l"/' /etc/default/acpid
fi

systemctl enable acpid >/dev/null 2>&1 || true
systemctl restart acpid

echo "installed:"
echo "  $HANDLER"
echo "  /etc/acpi/events/mipad2-lid-close"
echo "  /etc/acpi/events/mipad2-lid-open"
echo
echo "test with:  /usr/local/sbin/lid-inject cycle"
echo "check with: journalctl -t mipad2-lid -f"
