# Copyright 2027 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

ECM_TEST="false"
KFMIN="6.29.0"
QTMIN="6.11.0"
inherit cmake ecm

DESCRIPTION="Modern GPU-accelerated terminal for KDE Plasma built on libghostty-vt"
HOMEPAGE="https://invent.kde.org/utilities/kwi"
SRC_URI="https://invent.kde.org/utilities/kwi/-/archive/v${PV}/kwi-v${PV}.tar.gz"
S="${WORKDIR}/kwi-v${PV}"

LICENSE="GPL-2.0-only GPL-3.0-only LGPL-2.1-only LGPL-3.0-only"
SLOT="0"
KEYWORDS="~amd64"
IUSE="kparts"

DEPEND="
	>=dev-libs/libghostty-vt-1.1.0
	>=dev-libs/kirigami-app-components-1.1.0
	>=dev-qt/qtbase-\${QTMIN}:6[gui,qml,widgets]
	>=dev-qt/qtdeclarative-\${QTMIN}:6
	>=kde-frameworks/kconfig-${KFMIN}:6 >=kde-frameworks/kcoreaddons-${KFMIN}:6
	>=kde-frameworks/ki18n-${KFMIN}:6 >=kde-frameworks/kirigami-${KFMIN}:6
	>=kde-frameworks/kpty-${KFMIN}:6 >=kde-frameworks/kxmlgui-${KFMIN}:6
	>=kde-plasma/kirigami-addons-1.11.0:6
	kparts? ( >=kde-frameworks/kparts-\${KFMIN}:6 )
"
RDEPEND="\${DEPEND}"
BDEPEND="
	>=dev-build/cmake-3.28
	>=kde-frameworks/extra-cmake-modules-\${KFMIN}:6
"

src_configure() {
	local mycmakeargs=(
		-DBUILD_KPART=\$(usex kparts ON OFF)
	)
	ecm_src_configure
}
