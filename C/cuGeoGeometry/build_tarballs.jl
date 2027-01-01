using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "C/CUDA/common.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms/cuda.jl"))

name = "cuGeoGeometry"
version = v"0.1.0"

sources = [
    # Upstream has no release tags; the backend declares version 0.1.0.
    GitSource("https://github.com/NVIDIA/cugeo.git", "d0a34a048af674127f75e24915722771f4b40e98"),
    # CUDA 13.0 bundles older CCCL headers than the backend's >=3.3,<4 requirement.
    GitSource("https://github.com/NVIDIA/cccl.git", "09094af138841ef521de1adbbdd18ab8b3dad47b"; tag="v3.3.0"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/cugeo/cugeo-geometry/backends/cuda
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/aggregate-constexpr.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/kernel-pointer-array.patch
# The rootfs CMake predates upstream's 3.28 minimum.
apk del cmake
export CUDA_HOME=${prefix}/cuda
export CUDACXX=${CUDA_HOME}/bin/nvcc
export NVCC_PREPEND_FLAGS="-ccbin=${CXX}"
export TMPDIR=${WORKSPACE}/tmpdir
mkdir -pv ${TMPDIR}
# Upstream runs a C11 ABI layout probe even in cross builds.
emulator=/usr/bin/env
if [[ "${target}" == aarch64-* ]]; then
    emulator=$(command -v qemu-aarch64)
    export QEMU_LD_PREFIX=$(${CC} -print-sysroot)
    # nvcc runs on the x86_64 build host, using the target C++ compiler.
    export LD_LIBRARY_PATH="/usr/lib/csl-musl-x86_64:/usr/lib/csl-glibc-x86_64:${LD_LIBRARY_PATH}"
    rm -rfv ${CUDA_HOME}/bin ${CUDA_HOME}/nvvm/bin ${CUDA_HOME}/nvvm/lib64
    cp -av ${WORKSPACE}/srcdir/cuda_nvcc-linux-x86_64-*-archive/bin ${CUDA_HOME}/bin
    cp -av ${WORKSPACE}/srcdir/libnvvm-linux-x86_64-*-archive/nvvm/{bin,lib64} ${CUDA_HOME}/nvvm/
fi

# GCC 8's C++ float.h omits the C11 DBL_TRUE_MIN macro used by proximity.cuh.
# Define its exact binary64 value without changing upstream's numerical behavior.
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CROSSCOMPILING_EMULATOR=${emulator} \
    -DCUDAToolkit_ROOT=${CUDA_HOME} \
    -DCMAKE_CUDA_FLAGS="-L${CUDA_HOME}/lib -DDBL_TRUE_MIN=0x1p-1074" \
    -DCMAKE_EXE_LINKER_FLAGS="-Wl,--allow-shlib-undefined" \
    -DCUGEO_GEOMETRY_CUDA_ARCHITECTURES="${GPU_ARCHS}" \
    -DCUGEO_GEOMETRY_CUDA_CCCL_ROOT=${WORKSPACE}/srcdir/cccl \
    -DCUGEO_GEOMETRY_CUDA_FETCH_DEPS=OFF \
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DBUILD_TESTING=OFF \
    -DCUGEO_GEOMETRY_CUDA_BUILD_EXAMPLES=OFF
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE NOTICE
install_license third_party/ryu/LICENSE-Apache2 third_party/ryu/LICENSE-Boost
install -Dvm 644 ${WORKSPACE}/srcdir/cccl/LICENSE ${prefix}/share/licenses/cuGeoGeometry/CCCL-LICENSE
# The SDK was modified for cross-compilation and is only a build dependency.
rm -rfv ${CUDA_HOME}
"""

# The backend supports only CUDA 13.x and has no CPU implementation.
platforms = CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999")
# Record the GCC string ABI used by the C++ implementation.
platforms = expand_cxxstring_abis(platforms)
# Direct driver linking must not prevent importing the JLL on hosts without a GPU.
products = [LibraryProduct("libcugeo_geometry_cuda", :libcugeo_geometry_cuda; dont_dlopen=true)]
dependencies = [
    CUDA.required_dependencies(platforms; static_sdk=true);
    HostBuildDependency(PackageSpec(name="CMake_jll", version="3.31.9"));
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5");
]

for platform in platforms
    should_build_platform(triplet(platform)) || continue
    platform_sources = BinaryBuilder.AbstractSource[sources...]
    platform_dependencies = copy(dependencies)
    if arch(platform) == "aarch64"
        # Host dependencies match the build host, so select QEMU by target here.
        push!(platform_dependencies, HostBuildDependency("Qemu_jll"))
        x86_platform = deepcopy(platform)
        x86_platform["arch"] = "x86_64"
        append!(platform_sources, get_sources("cuda", ["cuda_nvcc", "libnvvm"];
                                             version=CUDA.full_version(VersionNumber(platform["cuda"])),
                                             platform=x86_platform))
    end
    # Warp reductions in the backend require SM 80 or newer.
    gpu_archs = filter(a -> parse(Int, a) >= 80, CUDA.cuda_gpu_archs(platform))
    platform_script = "export GPU_ARCHS='$(CUDA.cuda_gpu_archs_cmake(gpu_archs))'\n" * script
    build_tarballs(ARGS, name, version, platform_sources, platform_script, [platform], products, platform_dependencies;
                   # GCC 7 fails nvcc's aggregate structured bindings.
                   preferred_gcc_version=v"8", julia_compat="1.10",
                   augment_platform_block=CUDA.augment, lazy_artifacts=true, dont_dlopen=true)
end
