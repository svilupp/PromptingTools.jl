using PromptingTools: SaverSchema, OpenAISchema, finalize_tracer

@testset "Failed JSON publication preserves named files" begin
    mktempdir() do dir
        good = AbstractMessage[UserMessage("saved"), AIMessage("valid")]
        bad = AbstractMessage[UserMessage("invalid"), DataMessage(; content = NaN)]
        template = [UserMessage("saved template"), AIMessage("valid template")]
        bad_template = [UserMessage("invalid"),
            AIMessage("invalid"; extras = Dict{Symbol, Any}(:bad => NaN))]
        for (name, write_good, write_bad) in (
            ("conversation.json", p -> save_conversation(p, good),
            p -> save_conversation(p, bad)),
            ("template.json", p -> save_template(p, template),
            p -> save_template(p, bad_template)))
            path = joinpath(dir, name)
            @test_throws ErrorException write_bad(path)
            @test !ispath(path)
            @test isempty(readdir(dir))
            @test write_good(path) == path
            before = read(path)
            @test_throws ErrorException write_bad(path)
            @test read(path) == before
            @test readdir(dir) == [name]
            @test write_good(path) == path
            @test name == "template.json" ? first(load_template(path)) == template :
                  load_conversation(path) == good
            rm(path)
        end
        saver = SaverSchema(OpenAISchema())
        automatic = mkpath(joinpath(dir, "automatic"))
        @test_throws ErrorException finalize_tracer(saver, (; log_dir = automatic), bad)
        @test isempty(readdir(automatic))
        explicit = joinpath(dir, "explicit.json")
        save_conversation(explicit, good)
        before = read(explicit)
        @test_throws ErrorException finalize_tracer(saver, (; log_file_path = explicit), bad)
        @test read(explicit) == before
        @test load_conversation(explicit) == good
        @test finalize_tracer(saver, (; log_file_path = explicit), good) == good
        @test load_conversation(explicit) == good
        @test only(first(load_template(begin
            path = joinpath(dir, "final-template.json")
            save_template(path, [UserMessage("replacement")])
            path
        end))).content == "replacement"
        # Caller-owned streams retain their byte-count return and open lifetime.
        io = IOBuffer()
        @test save_conversation(io, good) isa Integer
        @test isopen(io)
    end
end

mutable struct TranscriptCloseFailure <: IO
    io::IO
end
Base.isopen(io::TranscriptCloseFailure) = isopen(io.io)
Base.write(io::TranscriptCloseFailure, data::String) = write(io.io, data)
function Base.close(io::TranscriptCloseFailure)
    close(io.io)
    error("close fixture")
end

@testset "Write, close and publish failures clean staging" begin
    mktempdir() do dir
        target = joinpath(dir, "saved.json")
        for present in (false, true), failure in (:write, :close)

            present ? write(target, "previous complete file") : rm(target; force = true)
            before = readdir(dir)
            stage = function (parent; mode)
                path, io = PT._transcript_stage(parent; mode)
                return path, failure == :close ? TranscriptCloseFailure(io) : io
            end
            @test_throws ErrorException PT._write_transcript_file(target; open_stage = stage) do io
                write(io, "partial candidate")
                @test present ? read(target, String) == "previous complete file" :
                      !ispath(target)
                failure == :write && error("write fixture")
            end
            @test readdir(dir) == before
            @test present ? read(target, String) == "previous complete file" :
                  !ispath(target)
        end
        # Exclusive publication never replaces a pre-existing automatic name.
        write(target, "previous complete file")
        @test_throws Base.IOError PT._write_transcript_file(target; replace = false) do io
            write(io, "completed candidate")
        end
        @test read(target, String) == "previous complete file"
        @test readdir(dir) == ["saved.json"]
        rm(target)
        result = PT._write_transcript_file(target; replace = false) do io
            write(io, "{\"turn\":")
            @test !ispath(target)
            write(io, "1}")
        end
        @test result == target
        @test JSON3.read(read(target, String), Dict{String, Any}) == Dict("turn" => 1)
        # JSONL uses the same publisher and keeps its public return value.
        conversation = AbstractMessage[UserMessage("jsonl"), AIMessage("answer")]
        dataset = joinpath(dir, "dataset.jsonl")
        @test save_conversations(dataset, [conversation]) === nothing
        @test length(readlines(dataset)) == 1
    end
end

@testset "Named publication preserves regular-file semantics" begin
    mktempdir() do dir
        target = joinpath(dir, "target.json")
        first = AbstractMessage[UserMessage("first")]
        replacement = AbstractMessage[UserMessage("replacement")]
        save_conversation(target, first)
        if Sys.isunix()
            chmod(target, 0o640)
            @test save_conversation(target, replacement) == target
            @test filemode(target) & 0o777 == 0o640
            chmod(target, 0o600)
            stage_path = Ref("")
            stage_mode = Ref(0)
            stage = function (parent; mode)
                stage_mode[] = mode
                path, io = PT._transcript_stage(parent; mode)
                stage_path[] = path
                return path, io
            end
            PT._write_transcript_file(target; open_stage = stage) do io
                @test stage_mode[] == 0o600
                @test filemode(stage_path[]) & 0o077 == 0
                write(io, JSON3.write(replacement))
            end
            @test filemode(target) & 0o777 == 0o600
            link = joinpath(dir, "link.json")
            symlink("target.json", link)
            @test save_conversation(link, first) == link
            @test islink(link)
            @test load_conversation(target) == first
            @test readlink(link) == "target.json"
            if ccall(:geteuid, Cuint, ()) != 0
                chmod(target, 0o440)
                before = read(target)
                @test_throws Base.IOError save_conversation(target, replacement)
                @test read(target) == before
                @test filemode(target) & 0o777 == 0o440
                chmod(target, 0o640)
            end
            # A nonregular target must remain the same stream, not a replacement inode.
            fifo = joinpath(dir, "stream")
            output = joinpath(dir, "stream-output.json")
            run(`mkfifo $fifo`)
            reader = run(pipeline(`cat $fifo`; stdout = output); wait = false)
            try
                @test save_conversation(fifo, first) == fifo
                @test isfifo(fifo)
                @test timedwait(() -> process_exited(reader), 10) == :ok
                @test load_conversation(output) == first
            finally
                process_running(reader) && kill(reader)
                wait(reader)
            end
        end
    end
end

@testset "Transcript paths preserve filesystem traversal" begin
    mktempdir() do dir
        original = AbstractMessage[AIMessage("original")]
        updated = AbstractMessage[AIMessage("updated")]
        sibling = joinpath(dir, "history.json")
        save_conversation(sibling, original)
        missing = joinpath(dir, "missing", "..", "history.json")
        @test_throws Base.IOError save_conversation(missing, updated)
        @test load_conversation(sibling) == original
        if Sys.isunix()
            archive = mkpath(joinpath(dir, "archive", "nested"))
            symlink(archive, joinpath(dir, "current"))
            path = joinpath(dir, "current", "..", "history.json")
            save_conversation(path, updated)
            @test load_conversation(path) == updated
            @test load_conversation(joinpath(dir, "archive", "history.json")) == updated
            @test load_conversation(sibling) == original
            alias = joinpath(dir, "alias.json")
            symlink(joinpath("current", "..", "history.json"), alias)
            save_conversation(alias, original)
            @test islink(alias)
            @test load_conversation(path) == original
            @test load_conversation(sibling) == original
        end
    end
end

@testset "Unsupported link fallback retains no-clobber publication" begin
    mktempdir() do dir
        target = joinpath(dir, "automatic.json")
        unsupported = (src, dst) -> throw(Base.IOError("unsupported fixture", Base.UV_ENOTSUP))
        for code in (Base.UV_ENOTSUP, Base.UV_ENOSYS, Base.UV_EPERM)
            link_file = (src, dst) -> throw(Base.IOError("link fixture", code))
            @test PT._write_transcript_file(target; replace = false, link_file) do io
                write(io, "complete")
            end == target
            @test read(target, String) == "complete"
            @test readdir(dir) == ["automatic.json"]
            @test_throws Base.IOError PT._write_transcript_file(target; replace = false, link_file) do io
                write(io, "must not replace")
            end
            @test read(target, String) == "complete"
            @test readdir(dir) == ["automatic.json"]
            rm(target)
        end
        for code in (Base.UV_EACCES, Base.UV_ENOSPC)
            link_file = (src, dst) -> throw(Base.IOError("real failure fixture", code))
            err = try
                PT._write_transcript_file(target; replace = false, link_file) do io
                    write(io, "unpublished")
                end
            catch caught
                caught
            end
            @test err isa Base.IOError
            @test err.code == code
            @test isempty(readdir(dir))
        end
        if Sys.isunix()
            symlink("missing.json", target)
            @test_throws Base.IOError PT._write_transcript_file(target;
                replace = false, link_file = unsupported) do io
                write(io, "must not replace dangling link")
            end
            @test islink(target)
            @test readlink(target) == "missing.json"
            @test readdir(dir) == ["automatic.json"]
        end
    end
end

@testset "Replacing transcripts preserves file attributes" begin
    if Sys.islinux() || Sys.isapple()
        mktempdir() do dir
            path = joinpath(dir, "attributes.json")
            original = AbstractMessage[AIMessage("original")]
            updated = AbstractMessage[AIMessage("updated")]
            save_conversation(path, original)
            chmod(path, 0o640)
            name = Sys.islinux() ? "user.promptingtools_test" :
                   "com.example.promptingtools-test"
            value = UInt8[0x61, 0x00, 0x62]
            result = if Sys.isapple()
                ccall(
                    :setxattr, Cint, (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cuint, Cint),
                    path, name, value, length(value), 0, 0)
            else
                ccall(:setxattr, Cint, (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cint),
                    path, name, value, length(value), 0)
            end
            @test result == 0
            save_conversation(path, updated)
            actual = similar(value)
            count = if Sys.isapple()
                ccall(:getxattr, Cssize_t,
                    (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cuint, Cint),
                    path, name, actual, length(actual), 0, 0)
            else
                ccall(:getxattr, Cssize_t, (Cstring, Cstring, Ptr{UInt8}, Csize_t),
                    path, name, actual, length(actual))
            end
            @test count == length(value)
            @test actual == value
            @test filemode(path) & 0o777 == 0o640
            @test load_conversation(path) == updated
            chmod(path, 0o200)
            try
                @test save_conversation(path, original) == path
                @test filemode(path) & 0o777 == 0o200
            finally
                chmod(path, 0o600)
            end
            @test load_conversation(path) == original
        end
    end
end
