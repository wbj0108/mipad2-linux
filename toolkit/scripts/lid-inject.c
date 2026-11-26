/*
 * lid-inject - inject a real SW_LID (lid switch) event into the kernel
 * input layer via uinput.
 *
 * Purpose: test the Mi Pad 2 "close the lid -> screen off" chain without
 * physically moving the cover. The injected event travels exactly the same
 * path as the hall sensor does:
 *
 *   uinput -> kernel input core -> /dev/input/eventN
 *          -> acpid (button/lid rule) -> mipad2-lid-handler.sh -> xset dpms
 *          -> upowerd (LidIsClosed)    -> xfce4-power-manager
 *
 * Usage:
 *   ./lid-inject close   # emit SW_LID=1  (lid closed)
 *   ./lid-inject open    # emit SW_LID=0  (lid opened)
 *   ./lid-inject cycle   # close, wait 3 s, open - same device instance
 *
 * Build (on the tablet, kernel headers are installed):
 *   gcc -O2 -o lid-inject lid-inject.c
 */

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <linux/input.h>
#include <linux/uinput.h>

static int emit(int fd, int closed)
{
	struct input_event ev[2];

	memset(&ev, 0, sizeof(ev));
	ev[0].type = EV_SW;
	ev[0].code = SW_LID;
	ev[0].value = closed;
	ev[1].type = EV_SYN;
	ev[1].code = SYN_REPORT;
	ev[1].value = 0;

	if (write(fd, ev, sizeof(ev)) != sizeof(ev)) {
		fprintf(stderr, "write: %s\n", strerror(errno));
		return 1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	int fd, closed, cycle;
	struct uinput_setup setup;

	if (argc != 2 || (strcmp(argv[1], "close") && strcmp(argv[1], "open") &&
			 strcmp(argv[1], "cycle"))) {
		fprintf(stderr, "usage: %s close|open|cycle\n", argv[0]);
		return 2;
	}
	closed = (strcmp(argv[1], "open") != 0);	/* cycle starts with close */
	cycle = (strcmp(argv[1], "cycle") == 0);

	fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
	if (fd < 0) {
		fprintf(stderr, "open /dev/uinput: %s\n", strerror(errno));
		return 1;
	}

	memset(&setup, 0, sizeof(setup));
	setup.id.bustype = BUS_VIRTUAL;
	setup.id.vendor = 0x1d6b;
	setup.id.product = 0x0100;
	setup.id.version = 1;
	snprintf(setup.name, sizeof(setup.name), "mipad2-lid-inject");

	if (ioctl(fd, UI_SET_EVBIT, EV_SYN) < 0)
		fprintf(stderr, "UI_SET_EVBIT EV_SYN: %s\n", strerror(errno));
	if (ioctl(fd, UI_SET_EVBIT, EV_SW) < 0)
		fprintf(stderr, "UI_SET_EVBIT EV_SW: %s\n", strerror(errno));
	if (ioctl(fd, UI_SET_SWBIT, SW_LID) < 0)
		fprintf(stderr, "UI_SET_SWBIT SW_LID: %s\n", strerror(errno));
#ifdef INPUT_PROP_SWITCH
	if (ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_SWITCH) < 0)
		fprintf(stderr, "UI_SET_PROPBIT: %s\n", strerror(errno));
#endif
	if (ioctl(fd, UI_DEV_SETUP, &setup) < 0) {
		fprintf(stderr, "UI_DEV_SETUP: %s\n", strerror(errno));
		close(fd);
		return 1;
	}
	if (ioctl(fd, UI_DEV_CREATE) < 0) {
		fprintf(stderr, "UI_DEV_CREATE: %s\n", strerror(errno));
		close(fd);
		return 1;
	}

	/* let udev settle so the device is fully registered */
	sleep(1);

	if (emit(fd, closed ? 1 : 0))
		return 1;

	if (cycle) {
		sleep(3);
		emit(fd, 0);
	}

	sleep(1);

	ioctl(fd, UI_DEV_DESTROY);
	close(fd);
	return 0;
}
