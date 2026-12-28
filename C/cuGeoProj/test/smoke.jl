# Run in an environment containing PROJ_jll and Libtiff_jll:
# julia --project=<environment> test/smoke.jl <unpacked artifact>/lib/libcugeo_proj.so
using Libdl, PROJ_jll, Libtiff_jll

const lib = abspath(only(ARGS))
# Both libraries must use the database shipped with this PROJ artifact.
ENV["PROJ_DATA"] = joinpath(PROJ_jll.artifact_dir, "share", "proj")
Libdl.dlopen(lib)
@assert ccall((:cugeo_proj_abi_version, lib), UInt32, ()) == 12
@assert unsafe_string(ccall((:cugeo_proj_version, lib), Cstring, ())) == "0.1.0"
@assert ccall((:cugeo_proj_built_with_cuda, lib), UInt32, ()) == 0

struct PlanOptions
    abi_size::UInt32
    source_epsg::UInt32
    target_epsg::UInt32
    dimensions::UInt32
    always_xy::UInt32
    allow_ballpark::UInt32
    allow_network::UInt32
    reserved::UInt32
end

struct Buffer
    abi_size::UInt32
    reserved::UInt32
    data::Ptr{Cvoid}
    extent_bytes::Csize_t
    offset_bytes::Csize_t
    stride_bytes::Csize_t
    count::Csize_t
end
Buffer(a) = Buffer(sizeof(Buffer), 0, pointer(a), sizeof(a), 0, sizeof(eltype(a)), length(a))

struct TransformIO
    abi_size::UInt32
    reserved::UInt32
    x::Buffer
    y::Buffer
    out_x::Buffer
    out_y::Buffer
    input_validity::Ptr{Cvoid}
    output_validity::Ptr{Cvoid}
    status::Buffer
    failure_causes::Ptr{Cvoid}
end

options = PlanOptions(sizeof(PlanOptions), 4326, 3857, 2, 1, 0, 0, 0)
plan = Ref{Ptr{Cvoid}}(C_NULL)
err = zeros(UInt8, 520) # two uint32_t fields and the 512-byte error message
unsafe_store!(Ptr{UInt32}(pointer(err)), UInt32(length(err)))
code = ccall((:cugeo_proj_plan_create, lib), Cint,
             (Ref{PlanOptions}, Csize_t, Csize_t, Ptr{Cvoid}, Ref{Ptr{Cvoid}}, Ptr{UInt8}),
             options, 0, 0, C_NULL, plan, err)
@assert code == 0 (code, String(err[9:end]))
try
    x, y, ox, oy, status = [1.0], [1.0], [NaN], [NaN], zeros(UInt8, 1)
    GC.@preserve x y ox oy status begin
        io = TransformIO(sizeof(TransformIO), 0, Buffer(x), Buffer(y), Buffer(ox), Buffer(oy),
                         C_NULL, C_NULL, Buffer(status), C_NULL)
        code = ccall((:cugeo_proj_transform_host, lib), Cint,
                     (Ptr{Cvoid}, Ref{TransformIO}, Csize_t, Csize_t, Ptr{Cvoid}, Ptr{UInt8}),
                     plan[], io, 0, 0, C_NULL, err)
        @assert code == 0 (code, String(err[9:end]))
    end
    ctx = ccall((:proj_context_create, PROJ_jll.libproj), Ptr{Cvoid}, ())
    @assert ctx != C_NULL
    pj = C_NULL
    normalized = C_NULL
    try
        pj = ccall((:proj_create_crs_to_crs, PROJ_jll.libproj), Ptr{Cvoid},
                   (Ptr{Cvoid}, Cstring, Cstring, Ptr{Cvoid}),
                   ctx, "EPSG:4326", "EPSG:3857", C_NULL)
        @assert pj != C_NULL
        normalized = ccall((:proj_normalize_for_visualization, PROJ_jll.libproj),
                           Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}), ctx, pj)
        @assert normalized != C_NULL
        reference = ccall((:proj_trans, PROJ_jll.libproj), NTuple{4, Cdouble},
                          (Ptr{Cvoid}, Cint, NTuple{4, Cdouble}),
                          normalized, 1, (x[], y[], 0.0, 0.0))
        @assert isapprox(ox[], reference[1]; atol=1e-6, rtol=0)
        @assert isapprox(oy[], reference[2]; atol=1e-6, rtol=0)
        @assert isapprox(ox[], 111319.49079327357; atol=1e-6, rtol=0)
        @assert isapprox(oy[], 111325.1428663851; atol=1e-6, rtol=0)
        println("PROJ_jll reference: ", reference[1:2])
    finally
        ccall((:proj_destroy, PROJ_jll.libproj), Ptr{Cvoid}, (Ptr{Cvoid},), normalized)
        ccall((:proj_destroy, PROJ_jll.libproj), Ptr{Cvoid}, (Ptr{Cvoid},), pj)
        ccall((:proj_context_destroy, PROJ_jll.libproj), Cvoid, (Ptr{Cvoid},), ctx)
    end
    @assert status[] == 0
    println("EPSG:4326 (1, 1) -> EPSG:3857 ", (ox[], oy[]), "; status=", status[])
finally
    ccall((:cugeo_proj_plan_release, lib), Cvoid, (Ptr{Cvoid},), plan[])
end
