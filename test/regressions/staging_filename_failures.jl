# The allocator accepts this test-owned directory to choose names while retaining
# its real O_CREAT|O_EXCL open and native filesystem error handling.
struct StagingFailureDirectory
    path::String
    names::Vector{String}
    attempts::Base.RefValue{Int}
end

function Base.tempname(dir::StagingFailureDirectory; cleanup::Bool = true)
    dir.attempts[] += 1
    # A broken retry must fail promptly instead of spinning indefinitely.
    dir.attempts[] <= length(dir.names) || error("Unexpected staging filename retry")
    return joinpath(dir.path, dir.names[dir.attempts[]])
end

@testset "Atomic transcript staging allocation failures" begin
    for present in (false, true)
        mktempdir() do directory
            target = joinpath(directory, "conversation.json")
            original = AbstractMessage[UserMessage("old"), AIMessage("complete")]
            replacement = AbstractMessage[UserMessage("new"), AIMessage("replacement")]
            present && PT.save_conversation(target, original)
            occupied = joinpath(directory, "occupied.tmp")
            write(occupied, "another writer's staging file")
            dir = StagingFailureDirectory(directory, ["occupied", "fresh"], Ref(0))
            stage = (parent; mode) -> PT._transcript_stage(dir; mode)
            result = PT._write_transcript_file(target; open_stage = stage) do io
                PT.save_conversation(io, replacement)
            end
            @test result == target
            @test dir.attempts[] == 2
            @test read(occupied, String) == "another writer's staging file"
            @test PT.load_conversation(target) == replacement
            @test Set(readdir(directory)) == Set(["conversation.json", "occupied.tmp"])
        end

        mktempdir() do directory
            target = joinpath(directory, "conversation.json")
            original = AbstractMessage[UserMessage("old"), AIMessage("complete")]
            present && PT.save_conversation(target, original)
            before = Dict(file => read(joinpath(directory, file))
            for file in readdir(directory))
            # Overlong components cause a real allocation error without relying
            # on permission bits (which differ when the test process is root).
            dir = StagingFailureDirectory(directory, [repeat("x", 300)], Ref(0))
            stage = (parent; mode) -> PT._transcript_stage(dir; mode)
            writes = Ref(0)
            caught = try
                PT._write_transcript_file(target; open_stage = stage) do io
                    writes[] += 1
                    PT.save_conversation(io, AbstractMessage[AIMessage("not reached")])
                end
            catch err
                err
            end
            @test caught isa Base.IOError
            @test caught.code == Base.UV_ENAMETOOLONG
            @test dir.attempts[] == 1
            @test writes[] == 0
            @test Dict(file => read(joinpath(directory, file))
            for file in readdir(directory)) == before
            @test present ? PT.load_conversation(target) == original : !ispath(target)
        end
    end
end
