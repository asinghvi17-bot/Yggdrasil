using BinaryBuilder2

include("../common.jl")

build_tarballs(;
    src_name = "Libiconv",
    src_version = version,
    sources,
    script = script(gpl=true),
    platforms,
    products,
    julia_compat,
)

# build trigger: 1
