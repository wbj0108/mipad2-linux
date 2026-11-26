# Makefile for out-of-tree build of cht-bsw-rt5659 on the tablet
# Usage (as root on tablet):
#   make -C /usr/src/linux-headers-$(uname -r) M=$(pwd) modules
KVERS ?= $(shell uname -r)
KDIR  ?= /usr/src/linux-headers-$(KVERS)

obj-m += snd-soc-sst-cht-bsw-rt5659.o
snd-soc-sst-cht-bsw-rt5659-objs := cht_bsw_rt5659.o
ccflags-y += -I$(KDIR)/include

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

install:
	cp snd-soc-sst-cht-bsw-rt5659.ko /lib/modules/$(KVERS)/kernel/sound/soc/intel/boards/
	depmod -a

.PHONY: all clean install