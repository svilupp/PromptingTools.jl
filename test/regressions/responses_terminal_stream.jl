@testset "Responses streaming preserves every terminal envelope" begin
    terminal_status = Ref("completed")
    include_output = Ref(true)
    event(name, value) = "event: $name\ndata: $(JSON3.write(value))\n\n"
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        status = terminal_status[]
        output = include_output[] ?
                 [(; type = "message",
            content = [(; type = "output_text", text = "partial fixture")])] : []
        usage = status == "failed" ? nothing :
                (; input_tokens = 11, output_tokens = 1,
            input_tokens_details = status == "incomplete" ? nothing : (; cached_tokens = 0),
            output_tokens_details = status == "incomplete" ? nothing :
                                    (; reasoning_tokens = 0))
        terminal = (; id = "terminal-fixture", status, output, usage,
            incomplete_details = (; reason = "max_output_tokens"),
            error = (; code = "fixture_error"))
        frames = event("response.created",
                     (; type = "response.created",
                         response = (;
                             id = "terminal-fixture", status = "in_progress", output = []))) *
                 event("response.output_text.delta",
                     (; type = "response.output_text.delta", delta = "partial fixture")) *
                 event("response.$status", (;
                     type = "response.$status", response = terminal))
        HTTP.Response(200, ["Content-Type" => "text/event-stream"], frames)
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        for status in ("completed", "incomplete", "failed"), full_output in (false, true)

            terminal_status[] = status
            include_output[] = full_output
            result = aigenerate(OpenAIResponseSchema(), "Stream fixture";
                api_key = "synthetic", api_kwargs = (; url),
                streamcallback = PT.StreamCallback(; out = IOBuffer()), verbose = false)
            @test result.content == "partial fixture"
            @test result.finish_reason == status
            @test result.tokens == (status == "failed" ? (0, 0) : (11, 1))
            @test result.extras[:response_id] == "terminal-fixture"
            response = result.extras[:full_response]
            @test response[:incomplete_details][:reason] == "max_output_tokens"
            @test response[:error][:code] == "fixture_error"
        end
    finally
        close(server)
    end
end

@testset "Responses retains text when the terminal envelope is absent" begin
    mode = Ref(:missing)
    requests = Ref(0)
    event(name, value) = "event: $name\ndata: $(JSON3.write(value))\n\n"
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        requests[] += 1
        # Exercise the defensive fallback for both missing and null response objects.
        terminal = mode[] == :missing ? (; type = "response.incomplete") :
                   (; type = "response.incomplete", response = nothing)
        frames = event("response.created",
                     (; type = "response.created",
                         response = (;
                             id = "created-fixture", status = "in_progress", output = []))) *
                 event("response.output_text.delta",
                     (; type = "response.output_text.delta", delta = "fallback fixture")) *
                 event("response.incomplete", terminal)
        HTTP.Response(200, ["Content-Type" => "text/event-stream"], frames)
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        for variant in (:missing, :null)
            mode[] = variant
            before = requests[]
            callback = PT.StreamCallback(; out = IOBuffer())
            result = aigenerate(OpenAIResponseSchema(), "fixture";
                api_key = "synthetic", api_kwargs = (; url), streamcallback = callback,
                http_kwargs = (; retry = false, retries = 0, readtimeout = 3), verbose = false)
            @test requests[] == before + 1
            @test result.content == "fallback fixture"
            @test result.finish_reason == "in_progress"
            @test result.tokens == (0, 0)
            @test result.extras[:response_id] == "created-fixture"
            @test length(callback.chunks) == 3
            @test last(callback.chunks).event == Symbol("response.incomplete")
            @test isnothing(get(last(callback.chunks).json, :response, nothing))
        end
    finally
        close(server)
    end
end
