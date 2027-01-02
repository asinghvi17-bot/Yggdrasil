using BinaryBuilder2

include("../common.jl")

# Library-only libiconv omits the GPL program, documentation and translations.
build_tarballs(;
    src_name = "iconv_nogpl",
    src_version = version,
    sources,
    script = script(gpl=false),
    platforms,
    products,
    julia_compat,
)
