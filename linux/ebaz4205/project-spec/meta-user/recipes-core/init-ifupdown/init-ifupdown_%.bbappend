FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://ebaz4205-interfaces"

do_install:append() {
    install -m 0644 ${WORKDIR}/ebaz4205-interfaces ${D}${sysconfdir}/network/interfaces
}
