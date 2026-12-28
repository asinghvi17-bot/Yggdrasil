using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "C/CUDA/common.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms/cuda.jl"))

name = "cuGeoProj"
version = v"0.1.0"

sources = [
    GitSource("https://github.com/NVIDIA/cugeo.git", "d0a34a048af674127f75e24915722771f4b40e98"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/cugeo/cugeo-proj
# Use BinaryBuilder's Rust compiler instead of rustup's pinned toolchain.
rm -v rust-toolchain.toml
export PROJ_LIB_DIR=${libdir} PROJ_LIB_NAME=proj TIFF_LIB_DIR=${libdir}
export CARGO_BUILD_JOBS=${nproc}
if [[ "${target}" == *-musl* ]]; then
    # Rust's default static musl runtime cannot produce a cdylib.
    export RUSTFLAGS="${RUSTFLAGS} -C target-feature=-crt-static"
fi

features=()
if [[ "${bb_full_target}" == *-cuda+[0-9]* ]]; then
    export CUDA_HOME=${prefix}/cuda
    export CUDACXX=${CUDA_HOME}/bin/nvcc
    export NVCC_PREPEND_FLAGS="-ccbin=${CXX}"
    export TMPDIR=${WORKSPACE}/tmpdir
    mkdir -pv ${TMPDIR}
    # Upstream searches lib64, whereas CUDA_SDK_jll installs lib.
    ln -s lib ${CUDA_HOME}/lib64
    export RUSTFLAGS="${RUSTFLAGS} -L native=${CUDA_HOME}/lib/stubs"
    if [[ "${target}" == aarch64-* ]]; then
        # The build host is x86_64; nvcc must use host tools and the target C++ compiler.
        export LD_LIBRARY_PATH="/usr/lib/csl-musl-x86_64:/usr/lib/csl-glibc-x86_64:${LD_LIBRARY_PATH}"
        rm -rfv ${CUDA_HOME}/bin ${CUDA_HOME}/nvvm/bin ${CUDA_HOME}/nvvm/lib64
        cp -av ${WORKSPACE}/srcdir/cuda_nvcc-linux-x86_64-*-archive/bin ${CUDA_HOME}/bin
        if [[ "${bb_full_target}" == *-cuda+13.* ]]; then
            cp -av ${WORKSPACE}/srcdir/libnvvm-linux-x86_64-*-archive/nvvm/{bin,lib64} ${CUDA_HOME}/nvvm/
        else
            cp -av ${WORKSPACE}/srcdir/cuda_nvcc-linux-x86_64-*-archive/nvvm/{bin,lib64} ${CUDA_HOME}/nvvm/
        fi
    fi
    features=(--features cuda)
fi

cargo build --release --locked --lib --target=${rust_target} "${features[@]}"
install -Dvm 755 target/${rust_target}/release/libcugeo_proj.${dlext} ${libdir}/libcugeo_proj.${dlext}
# CMake only installs this prebuilt library and headers; install them directly instead.
mkdir -pv ${includedir}
cp -av include/cugeo ${includedir}/
install_license LICENSE NOTICE

if [[ "${bb_full_target}" == *-cuda+[0-9]* ]]; then
    # Modified build dependencies must not become part of the artifact.
    rm -rfv ${CUDA_HOME}
fi
"""

cpu_platforms = supported_platforms()
# Upstream uses Linux ELF loading and the LP64 C ABI.
filter!(p -> Sys.islinux(p), cpu_platforms)
filter!(p -> nbits(p) == 64, cpu_platforms)
# CUDA 12.8 is the first toolkit supporting upstream's default sm_100 target.
# One build per major also matches later minor releases via CUDA.augment.
cuda_platforms = [CUDA.supported_platforms(; min_version=v"12.8", max_version=v"12.8.999");
                  CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999")]
platforms = [CUDA.cpu_platforms(cpu_platforms); cuda_platforms]

dependencies = [
    # PROJ 9.4's JLL is yanked; 902.500.0 packages PROJ 9.5 (upstream needs >= 9.4).
    Dependency("PROJ_jll"; compat="902.500.0"),
    Dependency("Libtiff_jll"; compat="4.5.1"),
    # CUDA objects link libstdc++; Rust also uses the GCC unwinder.
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5"),
    CUDA.required_dependencies(platforms)...,
]

for platform in platforms
    should_build_platform(triplet(platform)) || continue
    is_cuda = platform in cuda_platforms
    # CUDA builds link the driver, which may be absent when importing the JLL.
    products = [LibraryProduct("libcugeo_proj", :libcugeo_proj; dont_dlopen=is_cuda)]
    platform_sources = BinaryBuilder.AbstractSource[sources...]
    if arch(platform) == "aarch64" && platform in cuda_platforms
        x86_platform = deepcopy(platform)
        x86_platform["arch"] = "x86_64"
        sdk = CUDA.full_version(VersionNumber(platform["cuda"]))
        append!(platform_sources, get_sources("cuda", sdk >= v"13" ? ["cuda_nvcc", "libnvvm"] : ["cuda_nvcc"];
                                             version=sdk, platform=x86_platform))
    end
    platform_script = if platform in cuda_platforms
        # Upstream emits PTX for the first entry; put the newest architecture first.
        gpu_archs = reverse(CUDA.cuda_gpu_archs(platform))
        "export CUGEO_PROJ_CUDA_ARCHS=$(join(gpu_archs, ','))\n" * script
    else
        script
    end
    build_tarballs(ARGS, name, version, platform_sources, platform_script, [platform], products, dependencies;
                   compilers=[:c, :rust], julia_compat="1.10",
                   # CUDA sources require C++17; PROJ 9.5 also uses GCC 8.
                   preferred_gcc_version=v"8",
                   augment_platform_block=CUDA.augment, lazy_artifacts=true, dont_dlopen=is_cuda)
end
