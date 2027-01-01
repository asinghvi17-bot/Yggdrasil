using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch

const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "C/CUDA/common.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms/cuda.jl"))

name = "nvImageCodec"
version = v"0.9.0"

# Source build: NVIDIA's nvImageCodec binary redistribution license is unsuitable.
# This is a GPU-only distribution; no CPU-only nvImageCodec JLL is being replaced.
sources = [
    GitSource("https://github.com/NVIDIA/nvImageCodec.git",
              "e7a7ef0f5ef4ce6b9f4c37b6287278e8bb5df48f"; tag="v$(version)"),
    # Only the header submodules used outside Python/tests, pinned to upstream's gitlinks.
    GitSource("https://github.com/NVIDIA/NVTX.git", "e170594ac7cf1dac584da473d4ca9301087090c1"),
    GitSource("https://github.com/boostorg/preprocessor.git", "cd1b1bd03900b68505822cfa25cb16851bd6caf1"),
    FileSource("https://www.boost.org/LICENSE_1_0.txt",
               "c9bff75738922193e67fa726fa225535870d2aa1059f91452c411736284ad566"),
]

script = raw"""
cd ${WORKSPACE}/srcdir
if [[ "${target}" == aarch64-* ]]; then
    # Use x86_64 host tools with the target cross-compiler.
    export LD_LIBRARY_PATH="/usr/lib/csl-musl-x86_64:/usr/lib/csl-glibc-x86_64:${LD_LIBRARY_PATH}"
    export NVCC_PREPEND_FLAGS="-ccbin=${CXX}"
    rm -rfv ${prefix}/cuda/bin ${prefix}/cuda/nvvm/bin ${prefix}/cuda/nvvm/lib64
    cp -av cuda_nvcc-linux-x86_64-*-archive/bin ${prefix}/cuda/bin
    if [[ "${bb_full_target}" == *-cuda+13* ]]; then
        cp -av libnvvm-linux-x86_64-*-archive/nvvm/{bin,lib64} ${prefix}/cuda/nvvm/
    else
        cp -av cuda_nvcc-linux-x86_64-*-archive/nvvm/{bin,lib64} ${prefix}/cuda/nvvm/
    fi
fi

cd nvImageCodec
cp -av ../NVTX/. external/NVTX/
cp -av ../preprocessor/. external/boost/preprocessor/
# Direct nvJPEG linkage unconditionally requests culibos, absent from CUDA 13.
# Use upstream's nvJPEG loader with CUDA_nvJPEG_jll providing the shared library.
cmake -B build \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DNVIMGCODEC_INSTALL_LIBDIR=lib \
    -DNVIMGCODEC_INSTALL_EXTENSIONS_DIR=lib/extensions \
    -DNVIMGCODEC_INSTALL_LD_SO_CONF=OFF \
    -DCUDAToolkit_ROOT=${prefix}/cuda \
    -DCMAKE_CUDA_COMPILER=${prefix}/cuda/bin/nvcc \
    -DCMAKE_CUDA_FLAGS="-L${prefix}/cuda/lib" \
    -DCMAKE_EXE_LINKER_FLAGS="-Wl,--allow-shlib-undefined" \
    -DCMAKE_CUDA_ARCHITECTURES="${cuda_archs_cmake}" \
    -DCUDA_TARGET_ARCHS="${cuda_archs}" \
    -DARCH=${target%%-*} \
    -DBUILD_TEST=OFF -DBUILD_SAMPLES=OFF -DBUILD_DOCS=OFF \
    -DBUILD_PYTHON=OFF -DBUILD_WHEEL=OFF \
    -DBUILD_NVJPEG_EXT=ON -DBUILD_NVJPEG2K_EXT=ON -DBUILD_NVTIFF_EXT=ON \
    -DBUILD_NVBMP_EXT=ON -DBUILD_NVPNM_EXT=ON \
    -DBUILD_LIBJPEG_TURBO_EXT=OFF -DBUILD_LIBTIFF_EXT=OFF -DBUILD_OPENCV_EXT=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_JPEG=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_TIFF=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_ZLIB=ON \
    -DWITH_DYNAMIC_LINK=ON -DWITH_DYNAMIC_NVJPEG=ON \
    -DWITH_DYNAMIC_CUDA=OFF -DWITH_DYNAMIC_NVJPEG2K=OFF -DWITH_DYNAMIC_NVTIFF=OFF \
    -DWITH_SHARED_CUDA_LIBS=ON
cmake --build build --parallel ${nproc}
cmake --install build

# cuGeo's NVIMGCODEC_ROOT expects include/ and the core SONAME at the same root.
ln -sv lib/libnvimgcodec.so.0 ${prefix}/libnvimgcodec.so.0
ln -sv lib/extensions ${prefix}/extensions
install_license LICENSE.txt ../LICENSE_1_0.txt
# Keep both Apache license texts, whose upstream basenames coincide.
install -Dvm 644 external/NVTX/LICENSE.txt ${prefix}/share/licenses/nvImageCodec/NVTX-LICENSE.txt

# Modified SDK files must not enter the artifact.
if [[ "${target}" == aarch64-* ]]; then
    rm -rfv ${prefix}/cuda
fi
"""

# Upstream requires CUDA >= 12.1; 13.0 covers all newer CUDA 13 toolkits.
platforms = vcat(CUDA.supported_platforms(; min_version=v"12.1", max_version=v"12.1.999"),
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))
# nvTIFF's transitive nvCOMP dependency has no CUDA 12 Jetson binary.
filter!(p -> !haskey(p, "cuda_platform") || p["cuda_platform"] != "jetson", platforms)

products = [
    # Direct CUDA driver linkage: defer loading until the consumer has a driver.
    LibraryProduct("libnvimgcodec", :libnvimgcodec; dont_dlopen=true),
    # cuGeo validates this module's exact 0.9.0 filename and nvtiff_extension descriptor.
    LibraryProduct("libnvtiff_ext", :libnvtiff_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvjpeg2k_ext", :libnvjpeg2k_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvjpeg_ext", :libnvjpeg_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvbmp_ext", :libnvbmp_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvpnm_ext", :libnvpnm_ext, ["lib/extensions"]; dont_dlopen=true),
]

dependencies = [
    CUDA.required_dependencies(platforms; static_sdk=true)...,
    Dependency("nvTIFF_jll"; compat="0.9"),
    Dependency("nvJPEG2000_jll"; compat="0.12"),
    # The SDK supplies nvJPEG at link time; CUDA_Runtime_jll does not ship it.
    RuntimeDependency(PackageSpec(name="CUDA_nvJPEG_jll", uuid="cf17bf72-6008-5f00-8813-21661acc38b8"); compat="0.1.0"),
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5"),
    RuntimeDependency("CUDA_Driver_jll"; compat="13.3.6 - 13"),
    # Dependencies.cmake requires zstd even with its CPU TIFF extension disabled.
    BuildDependency("Zstd_jll"),
]

# nvCOMP is supplied transitively by nvTIFF_jll. CPU BMP/PNM cost no extra dependencies;
# CPU JPEG/TIFF and OpenCV fallbacks are omitted from this cuGeo GPU distribution.
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    platform_sources = copy(sources)
    if arch(platform) == "aarch64"
        host = deepcopy(platform)
        host["arch"] = "x86_64"
        components = VersionNumber(platform["cuda"]) >= v"13" ? ["cuda_nvcc", "libnvvm"] : ["cuda_nvcc"]
        append!(platform_sources, get_sources("cuda", components;
            version=CUDA.full_version(VersionNumber(platform["cuda"])), platform=host))
    end
    # Upstream regenerates CMAKE_CUDA_ARCHITECTURES from CUDA_TARGET_ARCHS,
    # including PTX for the newest architecture. Supply the full toolkit list to both.
    platform_script = "export cuda_archs_cmake='$(CUDA.cuda_gpu_archs_cmake(platform))'\n" *
                      "export cuda_archs='$(join(CUDA.cuda_gpu_archs(platform), ';'))'\n" * script
    # Upstream uses C++20 std::barrier, first provided by GCC 11's libstdc++.
    build_tarballs(ARGS, name, version, platform_sources, platform_script, [platform], products, dependencies;
                   julia_compat="1.10", preferred_gcc_version=v"11",
                   augment_platform_block=CUDA.augment, lazy_artifacts=true, dont_dlopen=true)
end
