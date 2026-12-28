using BinaryBuilder, Pkg

include("../common.jl")
const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "CUDA_NPP"
# Independent of the component versions: each CUDA variant has its own NPP release.
version = v"0.1.0"

script = raw"""
cd ${WORKSPACE}/srcdir/libnpp-*
install_license LICENSE
mkdir -pv ${libdir} ${includedir}
cp -av lib/*.so* ${libdir}/
cp -av include/* ${includedir}/
"""

products = [
    LibraryProduct("lib$(lib)", Symbol("lib", lib)) for lib in
    ["nppc", "nppial", "nppicc", "nppidei", "nppif", "nppig", "nppim",
     "nppist", "nppisu", "nppitc", "npps"]
]

dependencies = [
    # Only the selection hook is needed: repackaging does not use the CUDA SDK.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    # libgcc_s is a compiler runtime; 0.3.6 also admits the original Julia 1.6 release.
    Dependency("CompilerSupportLibraries_jll"; compat="0.3.6, 0.5, 1"),
]

# Use the oldest toolkit in each major: augmentation also matches newer minors.
platforms = vcat(CUDA.supported_platforms(; min_version=v"12.0", max_version=v"12.0.999"),
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    cuda_version = CUDA.full_version(VersionNumber(platform["cuda"]))
    sources = get_sources("cuda", ["libnpp"]; version=cuda_version, platform)
    push!(builds, (; platform, sources))
end

# Selection is handled above; only the final invocation may register the JLL.
non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)
for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, script, [build.platform], products, dependencies;
                   julia_compat="1.6", lazy_artifacts=true, dont_dlopen=true,
                   augment_platform_block=CUDA.augment)
end
