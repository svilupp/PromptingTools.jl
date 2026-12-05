@testset "Responses resolves the effective package credential" begin
    credentials = String[]
    intercept(_) = function (req; kwargs...)
        push!(credentials, HTTP.header(req, "Authorization"))
        payload = (; id = "credential-fixture", status = "completed",
            output = [(; type = "message",
                content = [(; type = "output_text", text = "{\"value\":1}")])])
        HTTP.Response(200, JSON3.write(payload))
    end
    original = PT.OPENAI_API_KEY
    HTTP.pushfirstlayer!(intercept)
    try
        withenv("OPENAI_API_KEY" => nothing) do
            PT.OPENAI_API_KEY = "synthetic-package-preference"
            for (operation, options) in ((aigenerate, (;)),
                (aiextract, (; return_type = @NamedTuple{value::Int})))
                result = operation(OpenAIResponseSchema(), "Preference fixture";
                    verbose = false, options...)
                @test result.status == 200
                @test last(credentials) == "Bearer synthetic-package-preference"
                result = operation(OpenAIResponseSchema(), "Explicit fixture";
                    api_key = "synthetic-explicit", verbose = false, options...)
                @test result.status == 200
                @test last(credentials) == "Bearer synthetic-explicit"
            end
        end
        @test length(credentials) == 4
    finally
        PT.OPENAI_API_KEY = original
        HTTP.popfirstlayer!()
    end
end
