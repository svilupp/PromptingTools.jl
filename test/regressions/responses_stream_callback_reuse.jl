Base.@kwdef mutable struct ResponsesReusableCallback <: PT.AbstractStreamCallback
    out::IOBuffer = IOBuffer()
    flavor::Any = nothing
    chunks::Vector{Any} = Any[]
    verbose::Bool = false
    throw_on_error::Bool = false
    kwargs::NamedTuple = (;)
end

@testset "Responses reconstruction uses only the current callback chunks" begin
    mode = Ref("completed")
    text = Ref("FIRST")
    requests = Ref(0)
    frame(name, data) = "event: $name\ndata: $(JSON3.write(data))\n\n"
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        requests[] += 1
        id = "reuse-$(requests[])"
        output = text[] == "FIRST" ?
                 [(;
            type = "message", content = [(; type = "output_text", text = text[])])] : []
        terminal = (; id, status = mode[], output,
            usage = (; input_tokens = requests[], output_tokens = 1))
        envelope = mode[] == "missing" ? (; type = "response.incomplete") :
                   mode[] == "null" ? (; type = "response.incomplete", response = nothing) :
                   (; type = "response.$(mode[])", response = terminal)
        event = mode[] in ("missing", "null") ? "incomplete" : mode[]
        body = frame("response.created",
                   (; type = "response.created",
                       response = (; id, status = "in_progress", output = []))) *
               frame("response.output_text.delta", (;
                   type = "response.output_text.delta", delta = text[])) *
               frame("response.$event", envelope)
        HTTP.Response(200, ["Content-Type" => "text/event-stream"], body)
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        for terminal in ("completed", "incomplete", "failed", "missing", "null"),
            callback_type in (PT.StreamCallback, ResponsesReusableCallback)

            out = IOBuffer()
            callback = callback_type(; out)
            mode[], text[] = "completed", "FIRST"
            first = aigenerate(OpenAIResponseSchema(), "fixture"; api_key = "synthetic",
                api_kwargs = (; url), streamcallback = callback, verbose = false)
            previous_chunks = copy(callback.chunks)
            mode[], text[] = terminal, "SECOND"
            second = aigenerate(OpenAIResponseSchema(), "fixture"; api_key = "synthetic",
                api_kwargs = (; url), streamcallback = callback, verbose = false)
            @test first.content == "FIRST"
            @test second.content == "SECOND"
            @test second.extras[:response_id] == "reuse-$(requests[])"
            @test second.finish_reason ==
                  (terminal in ("missing", "null") ? "in_progress" : terminal)
            @test second.tokens ==
                  (terminal in ("missing", "null") ? (0, 0) : (requests[], 1))
            @test length(callback.chunks) == 6
            @test callback.chunks[1:3] == previous_chunks
            @test String(take!(out)) == "FIRSTSECOND"
        end
        # An output stream is still configured into a fresh per-request callback.
        out = IOBuffer()
        mode[], text[] = "incomplete", "SECOND"
        result = aigenerate(OpenAIResponseSchema(), "fixture"; api_key = "synthetic",
            api_kwargs = (; url), streamcallback = out, verbose = false)
        @test result.content == String(take!(out)) == "SECOND"
    finally
        close(server)
    end
end

@testset "Overlapping use of a Responses callback fails before dispatch" begin
    entered = Channel{Nothing}(1)
    release = Channel{Nothing}(1)
    requests = Ref(0)
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        requests[] += 1
        if requests[] == 1
            put!(entered, nothing)
            take!(release)
        end
        body = (; type = "response.completed",
            response = (; id = "exclusive",
                status = "completed", output = [(; type = "message",
                    content = [(; type = "output_text", text = "fixture")])]))
        HTTP.Response(200, ["Content-Type" => "text/event-stream"],
            "event: response.completed\ndata: $(JSON3.write(body))\n\n")
    end
    callback = PT.StreamCallback(; out = IOBuffer())
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        run() = aigenerate(OpenAIResponseSchema(), "fixture"; api_key = "synthetic",
            api_kwargs = (; url), streamcallback = callback, verbose = false)
        pending = @async run()
        @test timedwait(() -> isready(entered) || istaskdone(pending), 5) == :ok
        @test isready(entered)
        isready(entered) || error("The first stream did not start")
        @test_throws ArgumentError run()
        @test requests[] == 1
        put!(release, nothing)
        @test fetch(pending).content == "fixture"
        @test run().content == "fixture"
        @test requests[] == 2
        @test length(callback.chunks) == 2
    finally
        isready(release) || put!(release, nothing)
        close(server)
    end
end
