using BinaryBuilder, Pkg

include("../common.jl")
const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "CUDA_nvJPEG"
# Independent of the component versions: each CUDA variant has its own nvJPEG release.
version = v"0.1.0"

script = raw"""
cd ${WORKSPACE}/srcdir/libnvjpeg-*
install_license LICENSE
mkdir -pv ${libdir} ${includedir}
cp -av lib/*.so* ${libdir}/
install -Dvm 644 include/nvjpeg.h ${includedir}/nvjpeg.h
"""

products = [
    LibraryProduct("libnvjpeg", :libnvjpeg),
]

dependencies = [
    # Only the selection hook is needed: repackaging does not use the CUDA SDK.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    # The vendor libraries use GCC runtimes; include the version shipped by Julia 1.6.
    Dependency("CompilerSupportLibraries_jll"; compat="0.3.6, 0.5, 1"),
]

# CUDA augmentation matches newer minors within each major; use the oldest available
# nvJPEG redistributable for each target (Jetson binaries first ship in CUDA 12.2).
platforms = CUDA.supported_platforms(; min_version=v"12.0", max_version=v"12.0.999")
filter!(p -> !haskey(p, "cuda_platform") || p["cuda_platform"] != "jetson", platforms)
jetson_platforms = CUDA.supported_platforms(; min_version=v"12.2", max_version=v"12.2.999")
filter!(p -> haskey(p, "cuda_platform") && p["cuda_platform"] == "jetson", jetson_platforms)
platforms = vcat(platforms, jetson_platforms,
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    cuda_version = CUDA.full_version(VersionNumber(platform["cuda"]))
    # nvJPEG is closed source; NVIDIA's redistributables provide the shared libraries.
    sources = get_sources("cuda", ["libnvjpeg"]; version=cuda_version, platform)
    push!(builds, (; platform, sources))
end

# Selection is handled above; only the final invocation may register the JLL.
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)
for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script, [build.platform], products, dependencies;
                   julia_compat="1.6", lazy_artifacts=true,
                   # The build host need not have a usable CUDA driver.
                   dont_dlopen=true, augment_platform_block=CUDA.augment)
end
