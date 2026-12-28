using BinaryBuilder, Pkg

include("../common.jl")
const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "nvJPEG2000"
version = v"0.12.0"
# NVIDIA redistributable build 0.12.0.58; JLL versions use three components.

script = raw"""
cd ${WORKSPACE}/srcdir
cd libnvjpeg_2k-*-archive
install_license LICENSE
mkdir -vp ${libdir} ${includedir}
# Preserve symlinks and header subdirectories; omit static archives and CMake files.
cp -av include/. ${includedir}/
cp -av lib/libnvjpeg2k.so* ${libdir}/
"""

products = [
    # Loading GPU libraries is deferred until the consumer has a usable CUDA driver.
    LibraryProduct("libnvjpeg2k", :libnvjpeg2k; dont_dlopen=true),
]

dependencies = [
    # CUDA.augment delegates artifact selection to this runtime.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    RuntimeDependency(PackageSpec(name="CompilerSupportLibraries_jll",
                                 uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"); compat="1"),
]

# The redist has one variant per CUDA major, rather than per toolkit minor.
platforms = vcat(CUDA.supported_platforms(; min_version=v"12.0", max_version=v"12.0.999"),
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    cuda_major = VersionNumber(platform["cuda"]).major
    # Repackage NVIDIA binaries; a source build requires upstream to publish the implementation.
    sources = get_sources("nvjpeg2000", ["libnvjpeg_2k"]; version, platform,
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
