FILESEXTRAPATHS:prepend := "${THISDIR}/files:${SYSCONFIG_PATH}:"

SRC_URI:append = " file://system-user.dtsi"

python () {
    if d.getVar("CONFIG_DISABLE"):
        d.setVarFlag("do_configure", "noexec", "1")
}
do_configure:append () {
        install -m 0644 ${WORKDIR}/system-user.dtsi ${DT_FILES_PATH}/system-user.dtsi
}
