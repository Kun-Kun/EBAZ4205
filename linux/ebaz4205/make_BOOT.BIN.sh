#!/bin/bash -eu

if [ -f ./build/images/linux/zynq_fsbl.elf ]; then
    mkdir -p ./images/linux
    petalinux-package boot \
        --force \
        --fsbl ./build/images/linux/zynq_fsbl.elf \
        --fpga ./project-spec/hw-description/ebaz4205_wrapper.bit \
        --u-boot ./build/images/linux/u-boot.elf \
        --dtb ./build/images/linux/system.dtb \
        --output ./BOOT.BIN
else
    petalinux-package \
        --boot \
        --force \
        --fsbl ./images/linux/zynq_fsbl.elf \
        --fpga ./project-spec/hw-description/ebaz4205_wrapper.bit \
        --u-boot
fi

