#!/bin/bash -eu

petalinux-package boot \
     --force \
     --fsbl build/images/linux/zynq_fsbl.elf \
     --fpga project-spec/hw-description/ebaz4205_wrapper.bit \
     --u-boot build/images/linux/u-boot.elf \
     --dtb build/images/linux/system.dtb

