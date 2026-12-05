@testset "OpenAI-compatible operations stay within the selected provider" begin
    requests = Any[]
    intercept(_) = function (req; kwargs...)
        push!(requests,
            (; host = HTTP.URI(req.url).host,
                credential = HTTP.header(req, "Authorization", HTTP.header(req, "api-key", "")),
                payload = JSON3.read(req.body)))
        payload = occursin("embeddings", req.target) ||
                  occursin("invocations", req.target) ?
                  (;
            data = [(; embedding = [0.2], index = 0)], usage = (; prompt_tokens = 1)) :
                  (; data = [(; url = "fixture-image")])
        HTTP.Response(200, JSON3.write(payload))
    end
    supported = [
        (PT.OpenAISchema(), "api.openai.com", :OPENAI_API_KEY),
        (PT.CustomOpenAISchema(), "localhost", :OPENAI_API_KEY),
        (PT.LocalServerOpenAISchema(), "local.fixture.invalid", :OPENAI_API_KEY),
        (PT.MistralOpenAISchema(), "api.mistral.ai", :MISTRAL_API_KEY),
        (PT.DatabricksOpenAISchema(), "databricks.fixture.invalid", :DATABRICKS_API_KEY),
        (PT.AzureOpenAISchema(), "azure.fixture.invalid", :AZURE_OPENAI_API_KEY),
        (PT.FireworksOpenAISchema(), "api.fireworks.ai", :FIREWORKS_API_KEY),
        (PT.TogetherOpenAISchema(), "api.together.xyz", :TOGETHER_API_KEY),
        (PT.XAIOpenAISchema(), "api.x.ai", :XAI_API_KEY),
        (PT.GoogleOpenAISchema(), "generativelanguage.googleapis.com", :GOOGLE_API_KEY)
    ]
    unsupported = [PT.GroqOpenAISchema(), PT.DeepSeekOpenAISchema(),
        PT.OpenRouterOpenAISchema(), PT.CerebrasOpenAISchema(), PT.SambaNovaOpenAISchema(),
        PT.MiniMaxOpenAISchema(), PT.MoonshotOpenAISchema()]
    settings = unique(vcat(last.(supported), [
        :LOCAL_SERVER, :DATABRICKS_HOST, :AZURE_OPENAI_HOST]))
    original = Dict(key => getproperty(PT, key) for key in settings)
    HTTP.pushfirstlayer!(intercept)
    try
        for key in settings
            value = key == :LOCAL_SERVER ? "https://local.fixture.invalid/v1" :
                    key == :DATABRICKS_HOST ? "https://databricks.fixture.invalid" :
                    key == :AZURE_OPENAI_HOST ? "https://azure.fixture.invalid" :
                    "synthetic-$(key)"
            Core.eval(PT, Expr(:(=), key, value))
        end
        for (schema, host, key) in supported, explicit in (false, true)

            credential = explicit ? "synthetic-explicit" : "synthetic-$(key)"
            result = aiembed(schema, "fixture"; api_key = explicit ? credential : "",
                model = "fixture", verbose = false)
            @test result.status == 200
            request = last(requests)
            @test request.host == host
            @test request.credential ==
                  (schema isa PT.AzureOpenAISchema ? credential : "Bearer $credential")
            @test request.payload.input == "fixture"
        end
        for schema in unsupported
            before = length(requests)
            @test_throws ArgumentError aiembed(schema, "fixture";
                api_key = "synthetic-explicit", model = "fixture", verbose = false)
            @test length(requests) == before
        end
        for schema in vcat(first.(supported[2:end]), unsupported)
            before = length(requests)
            @test_throws ArgumentError PT.aiimage(schema, "fixture";
                api_key = "synthetic-explicit", model = "fixture", verbose = false)
            @test length(requests) == before
        end
        for explicit in (false, true)
            result = PT.aiimage(PT.OpenAISchema(), "fixture";
                api_key = explicit ? "synthetic-explicit" : "", model = "fixture", verbose = false)
            @test result.status == 200
            @test last(requests).host == "api.openai.com"
            @test last(requests).credential ==
                  "Bearer $(explicit ? "synthetic-explicit" : "synthetic-OPENAI_API_KEY")"
            @test last(requests).payload.prompt == "fixture"
        end
        echo = PT.TestEchoOpenAISchema(;
            response = Dict(:data => [Dict(:embedding => [0.2])]))
        before = length(requests)
        @test aiembed(echo, "fixture"; verbose = false).content == [0.2]
        echo.response = Dict(:data => [Dict(:url => "fixture-image")])
        @test PT.aiimage(echo, "fixture"; verbose = false).status == 200
        @test length(requests) == before
    finally
        for (key, value) in original
            Core.eval(PT, Expr(:(=), key, value))
        end
        HTTP.popfirstlayer!()
    end
end
