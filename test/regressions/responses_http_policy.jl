@testset "Responses honors HTTP retry and timeout options" begin
    requests = Ref(0)
    fail_request = Ref(false)
    payload = (; id = "transport-fixture", status = "completed",
        output = [(; type = "message",
            content = [(; type = "output_text", text = "{\"value\":1}")])])
    policy = (; retry = false, retries = 0, readtimeout = 3)
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        requests[] += 1
        if fail_request[]
            fail_request[] = false
            return HTTP.Response(503, "temporary failure after operation")
        end
        HTTP.Response(200, JSON3.write(payload))
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int})))
            echo = TestEchoOpenAIResponseSchema(;
                response = JSON3.read(JSON3.write(payload)))
            operation(
                echo, "Inspect options"; http_kwargs = policy, verbose = false, options...)
            @test echo.inputs.http_kwargs == policy
            before = requests[]
            result = operation(OpenAIResponseSchema(), "Success fixture";
                api_key = "synthetic", api_kwargs = (; url), http_kwargs = policy,
                verbose = false, options...)
            @test result.status == 200
            @test requests[] == before + 1
            before = requests[]
            fail_request[] = true
            @test_throws HTTP.Exceptions.StatusError operation(
                OpenAIResponseSchema(), "Fail once fixture";
                api_key = "synthetic", api_kwargs = (; url), http_kwargs = policy,
                verbose = false, options...)
            @test requests[] == before + 1
        end
    finally
        close(server)
    end
end
