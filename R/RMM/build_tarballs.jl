using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms/cuda.jl"))

name = "RMM"
version_string = "26.08.00"
version = VersionNumber(version_string)
ygg_version = v"26.8.1" # New compatibility bounds for the GCC 14 runtime.

sources = [
    GitSource("https://github.com/rapidsai/rmm.git",
              "42d059f127b4a2aef21367930a0491de3a01bfc7"; tag="v$(version_string)"),
    GitSource("https://github.com/rapidsai/rapids-cmake.git",
              "2bd45ec4d0879cadf3a24ca5782777259f42803a"),
    # Match cuGeo's CCCL_VERSION == 3004003 contract, rather than the SDK's CCCL.
    GitSource("https://github.com/NVIDIA/cccl.git",
              "9d65c77f9763cfec20452e4071128d3f0bd2625b"; tag="v3.4.3-rc0"),
    GitSource("https://github.com/NVIDIA/NVTX.git",
              "69c9949150ac1c310758a304082228a36d5e4758"; tag="v3.2.0"),
    FileSource("https://github.com/cpm-cmake/CPM.cmake/releases/download/v0.42.0/CPM.cmake",
               "2020b4fc42dba44817983e06342e682ecfc3d2f484a581f11cc5731fbe4dce8a"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/rmm
# Use the host CMake JLL instead of the older rootfs CMake.
apk del cmake
export CUDA_HOME=${prefix}/cuda
# Tests and benchmarks are the only CUDA-language targets. The library is C++20,
# so no nvcc execution or host-tool replacement is needed even for aarch64.
cmake -S cpp -B build -GNinja \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_BUILD_TYPE=Release \
    -DCUDAToolkit_ROOT=${CUDA_HOME} \
    -DFETCHCONTENT_SOURCE_DIR_RAPIDS-CMAKE=${WORKSPACE}/srcdir/rapids-cmake \
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DCPM_DOWNLOAD_LOCATION=${WORKSPACE}/srcdir/CPM.cmake \
    -DCPM_DOWNLOAD_ALL=OFF -DCPM_USE_LOCAL_PACKAGES=ON -DCPM_LOCAL_PACKAGES_ONLY=ON \
    -DCPM_CCCL_SOURCE=${WORKSPACE}/srcdir/cccl \
    -DCPM_nvtx3_SOURCE=${WORKSPACE}/srcdir/NVTX \
    -DBUILD_TESTS=OFF -DBUILD_BENCHMARKS=OFF -DRMM_NVTX=OFF \
    -DBUILD_SHARED_LIBS=ON
cmake --build build --parallel ${nproc}
cmake --install build
printf '%s\n' 42d059f127b4a2aef21367930a0491de3a01bfc7 > ${prefix}/share/rmm-GIT_COMMIT
install_license LICENSE
# Preserve CCCL's license without overwriting RMM's identically named file.
install -Dvm 644 ${WORKSPACE}/srcdir/cccl/LICENSE ${prefix}/share/licenses/RMM/CCCL-LICENSE
install_license ${WORKSPACE}/srcdir/NVTX/LICENSE.txt
"""

# RMM documents CUDA 12.2+. Build the oldest supported minor in each major;
# CUDA.augment permits newer compatible minors to reuse these artifacts.
platforms = [
    CUDA.supported_platforms(; min_version=v"12.2", max_version=v"12.2.999");
    CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999");
]
platforms = expand_cxxstring_abis(platforms)

# Static cudart uses the system driver, which need not exist when the JLL loads.
products = [LibraryProduct("librmm", :librmm; dont_dlopen=true)]
dependencies = [
    CUDA.required_dependencies(platforms; static_sdk=true);
    # RMM requires CMake 4.0; 4.4.1 is the oldest registered 4.x.
    HostBuildDependency(PackageSpec(name="CMake_jll", version="4.4.1"));
    Dependency("rapids_logger_jll"; compat="0.2.3");
    # GCC 14 emits CXXABI_1.3.15 references; Julia 1.12 ships a sufficient runtime.
    Dependency("CompilerSupportLibraries_jll"; compat="1.3");
]

for platform in platforms
    should_build_platform(triplet(platform)) || continue
    build_tarballs(ARGS, name, ygg_version, sources, script, [platform], products, dependencies;
                   # RMM requires GCC 13.3+; the GCC 13 shard is only 13.2.
                   preferred_gcc_version=v"14", julia_compat="1.12",
                   augment_platform_block=CUDA.augment, lazy_artifacts=true, dont_dlopen=true)
end
