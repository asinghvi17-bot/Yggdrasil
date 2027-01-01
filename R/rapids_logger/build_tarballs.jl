using BinaryBuilder, Pkg

name = "rapids_logger"
version = v"0.2.3"

sources = [
    GitSource("https://github.com/rapidsai/rapids-logger.git",
              "4c72b598f99c8aa06af49468b3fc82f3931c6bf6"; tag="v$(version)"),
    GitSource("https://github.com/rapidsai/rapids-cmake.git",
              "2bd45ec4d0879cadf3a24ca5782777259f42803a"),
    FileSource("https://github.com/cpm-cmake/CPM.cmake/releases/download/v0.42.0/CPM.cmake",
               "2020b4fc42dba44817983e06342e682ecfc3d2f484a581f11cc5731fbe4dce8a"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/rapids-logger
# Use the host CMake JLL instead of the older rootfs CMake.
apk del cmake
cmake -B build -GNinja \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_BUILD_TYPE=Release \
    -DFETCHCONTENT_SOURCE_DIR_RAPIDS-CMAKE=${WORKSPACE}/srcdir/rapids-cmake \
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DCPM_DOWNLOAD_LOCATION=${WORKSPACE}/srcdir/CPM.cmake \
    -DCPM_DOWNLOAD_ALL=OFF -DCPM_USE_LOCAL_PACKAGES=ON -DCPM_LOCAL_PACKAGES_ONLY=ON \
    -DBUILD_TESTS=OFF -DBUILD_SHARED_LIBS=ON \
    -DRAPIDS_LOGGER_HIDE_ALL_SPDLOG_SYMBOLS=OFF \
    -DRAPIDS_LOGGER_FMT_OPTION=EXTERNAL_FMT
cmake --build build --parallel ${nproc}
cmake --install build
install -Dvm 644 VERSION ${prefix}/share/rapids_logger/VERSION
install_license LICENSE
"""

# rapids-logger is C++ only and needs no CUDA toolkit or platform tag.
platforms = expand_cxxstring_abis(supported_platforms())

products = [LibraryProduct("librapids_logger", :librapids_logger)]
dependencies = [
    # The pinned rapids-cmake requires CMake 4.0; 4.4.1 is the oldest registered 4.x.
    HostBuildDependency(PackageSpec(name="CMake_jll", version="4.4.1")),
    # Disable spdlog symbol hiding above to use the shared JLL and its external fmt.
    Dependency("spdlog_jll"; compat="1.15"),
    Dependency("Fmt_jll"; compat="11.1.1"),
    # libgcc_s is linked directly; admit the stdlib shipped with Julia 1.6 and later.
    Dependency("CompilerSupportLibraries_jll"; compat=">=0.3.6"),
]

# Upstream requires C++17; GCC 7 rejects fmt 11's constexpr bigint methods in this mode.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               preferred_gcc_version=v"8", julia_compat="1.6")
