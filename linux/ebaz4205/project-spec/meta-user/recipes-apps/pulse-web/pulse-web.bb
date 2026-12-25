SUMMARY = "Local web controls for the EBAZ4205 pulse generator"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://pulse-web file://pulse-ws.py file://registers file://index.html file://60pulse-web"
S = "${WORKDIR}"
RDEPENDS:${PN} = "busybox python3-json python3-netclient python3-websockets"

do_install() {
    install -d ${D}${sbindir} ${D}${libexecdir}/pulse-web ${D}${datadir}/pulse-web/cgi-bin ${D}${sysconfdir}/udhcpc.d
    install -m 0755 ${WORKDIR}/pulse-web ${D}${sbindir}/pulse-web
    install -m 0644 ${WORKDIR}/pulse-ws.py ${D}${libexecdir}/pulse-web/pulse-ws.py
    install -m 0755 ${WORKDIR}/registers ${D}${datadir}/pulse-web/cgi-bin/registers
    install -m 0644 ${WORKDIR}/index.html ${D}${datadir}/pulse-web/index.html
    install -m 0755 ${WORKDIR}/60pulse-web ${D}${sysconfdir}/udhcpc.d/60pulse-web
}

FILES:${PN} += "${datadir}/pulse-web"
