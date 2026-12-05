@testset "Responses dry runs do not construct HTTP requests" begin
    requests = Ref(0)
    intercept(_) = function (req; kwargs...)
        requests[] += 1
        payload = (; id = "dry-run-fixture", status = "completed",
            output = [(; type = "message",
                content = [(; type = "output_text", text = "{\"value\":1}")])])
        HTTP.Response(200, JSON3.write(payload))
    end
    HTTP.pushfirstlayer!(intercept)
    try
        for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int})))
            for return_all in (false, true), api_key in ("", "synthetic")

                result = operation(OpenAIResponseSchema(), "Preview {{topic}}";
                    dry_run = true, return_all, api_key, topic = "fixture",
                    verbose = false, options...)
                @test requests[] == 0
                if return_all
                    @test result.input == "Preview fixture"
                    @test result.instructions == "Act as a helpful AI assistant"
                else
                    @test isnothing(result)
                end
            end
        end
    finally
        HTTP.popfirstlayer!()
    end
end
