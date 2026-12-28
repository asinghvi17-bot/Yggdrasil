using BinaryBuilder, Pkg

include("../common.jl")
const YGGDRASIL_DIR = "../../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "cuda.jl"))

name = "cuFile"
# Independent of cuFile's component version, which differs between CUDA toolkits.
version = v"0.1.0"

redist_script = raw"""
cd ${WORKSPACE}/srcdir/libcufile-*
install_license LICENSE
mkdir -pv ${libdir} ${includedir}
cp -av lib/*.so* ${libdir}/
cp -av include/* ${includedir}/
"""

products = [
    LibraryProduct("libcufile", :libcufile),
    LibraryProduct("libcufile_rdma", :libcufile_rdma),
    FileProduct("include/cufile.h", :cufile_h),
]

dependencies = [
    # Only the selection hook is needed: repackaging does not use the CUDA SDK.
    RuntimeDependency(PackageSpec(name="CUDA_Runtime_jll"); compat=CUDA.runtime_compat),
    # 58.0.1 exports libmlx5 as a product, so the loader can resolve the RDMA plugin.
    Dependency("rdma_core_jll"; compat="58.0.1"),
    # libcufile_rdma links libgcc_s; admit the compiler runtimes shipped by Julia 1.6+.
    Dependency("CompilerSupportLibraries_jll"; compat="0.3.6, 0.5, 1"),
]

# CUDA 12.2 is the first 12.x redist with an SBSA cuFile archive. Use one
# build per major at the oldest common minor; augmentation matches newer minors.
platforms = vcat(CUDA.supported_platforms(; min_version=v"12.2", max_version=v"12.2.999"),
                 CUDA.supported_platforms(; min_version=v"13.0", max_version=v"13.0.999"))

builds = []
for platform in platforms
    should_build_platform(triplet(platform)) || continue
    cuda_version = CUDA.full_version(VersionNumber(platform["cuda"]))
    sources = get_sources("cuda", ["libcufile"]; version=cuda_version, platform)
    push!(builds, (; platform, sources))
end

non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)
for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, build.sources, redist_script, [build.platform], products, dependencies;
                   julia_compat="1.6", lazy_artifacts=true, dont_dlopen=true,
                   augment_platform_block=CUDA.augment)
end
