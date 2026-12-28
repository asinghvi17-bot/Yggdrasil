using BinaryBuilder, Pkg

include("../common.jl")
const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "nvImageCodec"
version = v"0.9.0"
# NVIDIA redistributable build 0.9.0.20; JLL versions use three components.

script = raw"""
cd ${WORKSPACE}/srcdir
cd nvimgcodec-*-archive
install_license LICENSE Acknowledgements.txt
mkdir -vp ${libdir} ${includedir}
# Preserve symlinks and header subdirectories; omit static archives and CMake files.
cp -av include/. ${includedir}/
cp -av lib/libnvimgcodec.so* ${libdir}/
# nvImageCodec discovers plugins relative to libnvimgcodec: keep lib/extensions.
mkdir -vp ${libdir}/extensions
cp -av lib/extensions/*.so* ${libdir}/extensions/
"""

products = [
    # Loading GPU libraries is deferred until the consumer has a usable CUDA driver.
    LibraryProduct("libnvimgcodec", :libnvimgcodec; dont_dlopen=true),
    # Plugins are discovered by nvImageCodec, rather than initialized by the JLL.
    LibraryProduct("libnvbmp_ext", :libnvbmp_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvjpeg_ext", :libnvjpeg_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvjpeg2k_ext", :libnvjpeg2k_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvpnm_ext", :libnvpnm_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libnvtiff_ext", :libnvtiff_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libjpeg_turbo_ext", :libjpeg_turbo_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libtiff_ext", :libtiff_ext, ["lib/extensions"]; dont_dlopen=true),
    LibraryProduct("libopencv_ext", :libopencv_ext, ["lib/extensions"]; dont_dlopen=true),
]

dependencies = [
    # CUDA.augment delegates artifact selection to this runtime.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    RuntimeDependency(PackageSpec(name="CompilerSupportLibraries_jll",
                                 uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"); compat="1"),
    # These are dlopened by the extensions, rather than appearing in DT_NEEDED.
    RuntimeDependency(PackageSpec(name="nvTIFF_jll", uuid="c14900bf-e4cd-571c-9d00-920fc58ddb3e"); compat="0.9"),
    RuntimeDependency(PackageSpec(name="nvJPEG2000_jll", uuid="186c3129-86b5-5340-972d-039588160ced"); compat="0.12"),
]

# The redist has one variant per CUDA major, rather than per toolkit minor.
platforms = vcat(CUDA.supported_platforms(; min_version=v"12.1", max_version=v"12.1.999"),
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))

# The transitive nvCOMP dependency has no CUDA 12 Jetson binary.
filter!(p -> get(p, "cuda_platform", "") != "jetson", platforms)

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    cuda_major = VersionNumber(platform["cuda"]).major
    # Use NVIDIA's CUDA-major-specific binary distribution, including bundled codec plugins.
    sources = get_sources("nvimgcodec", ["nvimgcodec"]; version, platform,
                           variant="cuda$(cuda_major)")
    push!(builds, (; platform, sources))
end

# Platform filtering above owns selection; only flags go to build_tarballs.
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)
for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script, [build.platform], products, dependencies;
                   julia_compat="1.10", augment_platform_block=CUDA.augment,
                   dont_dlopen=true, lazy_artifacts=true, compilers=Symbol[])
end
