FILESEXTRAPATHS:prepend := "${THISDIR}/files:${SYSCONFIG_PATH}:"

SRC_URI:append = " \
    file://system-user.dtsi \
    file://ebaz4205.dtsi \
    "

python () {
    if d.getVar("CONFIG_DISABLE"):
        d.setVarFlag("do_configure", "noexec", "1")
}

do_configure:append () {
	install -m 0644 ${WORKDIR}/system-user.dtsi ${DT_FILES_PATH}/system-user.dtsi
	install -m 0644 ${WORKDIR}/ebaz4205.dtsi ${DT_FILES_PATH}/ebaz4205.dtsi
	sed -i 's/ps7_nand_0/nfc0/g' ${DT_FILES_PATH}/system-conf.dtsi
}
