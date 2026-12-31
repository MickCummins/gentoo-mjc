# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit cmake git-r3

DESCRIPTION="Intel Neural Processing Unit (NPU) user-mode driver"
HOMEPAGE="https://github.com/intel/linux-npu-driver"
EGIT_REPO_URI="https://github.com/intel/linux-npu-driver.git"
EGIT_COMMIT="v${PV}"

LICENSE="MIT BSD"
SLOT="0"
KEYWORDS="~amd64"
IUSE="validation tools"

DEPEND="
	dev-libs/level-zero:=
"
RDEPEND="${DEPEND}"
BDEPEND="
	virtual/pkgconfig
"

src_prepare() {
	if [[ -f cmake/compiler_flags.cmake ]]; then
		sed -i -E 's/-Werror(=[^" ]+)?//g' cmake/compiler_flags.cmake || die
	fi
	cmake_src_prepare
}

src_configure() {
	local mycmakeargs=(
		-DENABLE_NPU_COMPILER_BUILD=OFF
		-DENABLE_NPU_PERFETTO_BUILD=OFF
		-DENABLE_VALIDATION_BUILD=$(usex validation ON OFF)
		-DENABLE_TOOLS_BUILD=$(usex tools ON OFF)
		-DENABLE_OFFLINE_COMPILATION_SUPPORT=OFF
	)
	cmake_src_configure
}

src_install() {
	cmake_src_install

	# Do not install unexpanded Git LFS firmware stubs over sys-kernel/linux-firmware
	rm -rf "${ED}/lib/firmware" "${ED}/usr/lib/firmware"
}
