# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit multilib unpacker

MY_BUILD="20261119-44517102376"

DESCRIPTION="Prebuilt Intel NPU compiler library for dev-libs/intel-npu-driver"
HOMEPAGE="https://github.com/intel/linux-npu-driver"
SRC_URI="https://github.com/intel/linux-npu-driver/releases/download/v${PV}/linux-npu-driver-v${PV}.${MY_BUILD}-ubuntu2404.tar.gz"
S="${WORKDIR}"

LICENSE="Apache-2.0 MIT"
SLOT="0"
KEYWORDS="~amd64"
RESTRICT="strip"

RDEPEND="
	~dev-libs/intel-npu-driver-${PV}
	dev-cpp/tbb:=
"
BDEPEND="
	app-arch/xz-utils
	app-arch/zstd
"

QA_PREBUILT="usr/lib*/lib*.so*"

src_unpack() {
	default

	local debs=( "${WORKDIR}"/intel-driver-compiler-npu_*.deb )
	[[ ${#debs[@]} -eq 1 && -f ${debs[0]} ]] || die "Could not locate unique intel-driver-compiler-npu .deb"

	mkdir -p "${WORKDIR}/compiler" || die
	pushd "${WORKDIR}/compiler" >/dev/null || die
	unpack_deb "${debs[0]}"
	popd >/dev/null || die
}

src_install() {
	local libdir="${WORKDIR}/compiler/usr/lib/x86_64-linux-gnu"
	[[ -d ${libdir} ]] || libdir="${WORKDIR}/compiler/usr/lib"

	dodir "/usr/$(get_libdir)"
	cp -a "${libdir}"/lib*.so* "${ED}/usr/$(get_libdir)/" || die
	find "${ED}/usr/$(get_libdir)" -type f -name '*.so*' -exec chmod 0755 {} + || die
}
