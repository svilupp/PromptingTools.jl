# Only this test-owned path chooses deterministic names; ordinary String paths
# and the real exclusive file creation/publication operations are unchanged.
struct SaverFailureDirectory <: AbstractString
    path::String
    collide::Bool
    attempts::Base.RefValue{Int}
    occupied::Vector{String}
    original::String
end
Base.String(dir::SaverFailureDirectory) = dir.path
Base.ncodeunits(dir::SaverFailureDirectory) = ncodeunits(dir.path)
Base.codeunit(dir::SaverFailureDirectory) = codeunit(dir.path)
Base.codeunit(::Type{SaverFailureDirectory}) = UInt8
Base.isvalid(dir::SaverFailureDirectory, i::Integer) = isvalid(dir.path, i)
Base.getindex(dir::SaverFailureDirectory, i::Int) = getindex(dir.path, i)
Base.iterate(dir::SaverFailureDirectory) = iterate(dir.path)
Base.iterate(dir::SaverFailureDirectory, state::Int) = iterate(dir.path, state)
Base.cconvert(::Type{Cstring}, dir::SaverFailureDirectory) = dir.path

function Base.tempname(dir::SaverFailureDirectory; cleanup::Bool = true)
    dir.attempts[] += 1
    # Bound a broken retry loop so its regression fails instead of hanging.
    dir.attempts[] <= (dir.collide ? 2 : 1) || error("Unexpected Saver filename retry")
    suffix = dir.collide ? (dir.attempts[] == 1 ? "occupied" : "fresh") : repeat("x", 300)
    return joinpath(dir.path, suffix)
end

function Base.joinpath(dir::SaverFailureDirectory, filename::AbstractString)
    path = joinpath(dir.path, filename)
    if dir.collide && dir.attempts[] == 1
        # Model another writer creating the exact selected name. The timestamp
        # comes from Saver itself, so there is no clock window or racing task.
        write(path, dir.original)
        push!(dir.occupied, path)
    end
    return path
end

@testset "SaverSchema filename allocation failures" begin
    mktempdir() do root
        schema = SaverSchema(TestEchoOpenAISchema(;
            response = Dict(:choices => [Dict(:message => Dict(:content => "reply"))])))
        original = JSON3.write(AbstractMessage[UserMessage("earlier"), AIMessage("saved")])
        dir = SaverFailureDirectory(root, true, Ref(0), String[], original)
        result = aigenerate(schema, "replacement";
            tracer_kwargs = (; log_dir = dir), verbose = false)
        @test result.content == "reply"
        @test dir.attempts[] == 2
        @test length(dir.occupied) == 1
        @test read(only(dir.occupied), String) == original
        @test PT.load_conversation(only(dir.occupied)) ==
              AbstractMessage[UserMessage("earlier"), AIMessage("saved")]
        created = setdiff(readdir(root; join = true), dir.occupied)
        @test length(created) == 1
        @test endswith(only(created), "__fresh.json")
        stored = PT.load_conversation(only(created))
        @test only(filter(PT.isusermessage, stored)).content == "replacement"
        @test last(stored).content == "reply"

        # A real non-collision open error must propagate without retry or changes
        # to either valid transcript. This does not depend on user permissions.
        failing_dir = SaverFailureDirectory(root, false, Ref(0), String[], original)
        before = Dict(file => read(joinpath(root, file)) for file in readdir(root))
        caught = try
            aigenerate(schema, "cannot save";
                tracer_kwargs = (; log_dir = failing_dir), verbose = false)
        catch err
            err
        end
        @test caught isa Base.IOError
        @test caught.code == Base.UV_ENAMETOOLONG
        @test failing_dir.attempts[] == 1
        @test Dict(file => read(joinpath(root, file)) for file in readdir(root)) == before

        # Explicit paths still deliberately replace the caller's chosen file.
        explicit = only(dir.occupied)
        aigenerate(schema, "explicit replacement";
            tracer_kwargs = (; log_file_path = explicit), verbose = false)
        @test only(filter(PT.isusermessage, PT.load_conversation(explicit))).content ==
              "explicit replacement"
        @test failing_dir.attempts[] == 1
    end
end
