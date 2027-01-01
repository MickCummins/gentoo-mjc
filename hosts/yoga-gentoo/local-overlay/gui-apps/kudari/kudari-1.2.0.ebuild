# Copyright 2027 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

RUST_MIN_VER="1.100.0"
inherit cargo cmake

DESCRIPTION="Drop-down terminal for KDE Plasma on Wayland built in Rust and QML"
HOMEPAGE="https://github.com/MarcJose/kudari"
SRC_URI="https://github.com/MarcJose/kudari/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
S="${WORKDIR}/${P}"

# Populate CRATES / CARGO_CRATE_URIS from Cargo.lock or vendor tarball for offline/sandboxed builds
LICENSE="GPL-3.0-or-later"
SLOT="0"
KEYWORDS="~amd64"

DEPEND="
	dev-libs/qtbase:6[gui,qml,widgets]
	dev-libs/qtdeclarative:6
	kde-frameworks/kconfig:6
	kde-frameworks/kcoreaddons:6
	kde-frameworks/ki18n:6
	kde-frameworks/kirigami:6
	kde-plasma/layer-shell-qt:6
"
RDEPEND="${DEPEND}"
BDEPEND="
	dev-build/cmake
	llvm-core/lld
"

src_configure() {
	cargo_src_configure
	cmake_src_configure
}

src_compile() {
	cargo_src_compile
	cmake_src_compile
}

src_install() {
	cmake_src_install
	dobin "$(cargo_target_dir)/release/kudari" 2>/dev/null || true
}
