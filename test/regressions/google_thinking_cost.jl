@testset "Native Google thinking is priced once as output" begin
    model = "gemini-2.5-flash"
    spec = PT.MODEL_REGISTRY[model]
    for thoughts in (nothing, 0, 1000), total in (nothing, 1234)

        metadata = Dict{Symbol, Any}(:promptTokenCount => 100,
            :candidatesTokenCount => 5, :thoughtsTokenCount => thoughts,
            :totalTokenCount => total)
        schema = PT.TestEchoGoogleSchema(; text = "fixture", response_status = 200,
            usage_metadata = metadata)
        msg = aigenerate(schema, "fixture"; model, verbose = false)
        n = something(thoughts, 0)
        expected = 100spec.cost_of_token_prompt + (5 + n) * spec.cost_of_token_generation
        @test msg.tokens == (100, 5)
        @test msg.usage.reasoning_tokens == n
        @test msg.cost ≈ expected
        @test PT.call_cost(msg.usage) ≈ expected
        @test PT.total_tokens(msg.usage) == something(total, 105 + n)
        @test PT.call_cost(msg.usage + msg.usage) ≈ 2expected
        mktemp() do path, io
            close(io)
            PT.save_conversation(path, [msg])
            restored = only(PT.load_conversation(path))
            @test PT.call_cost(restored.usage) ≈ expected
        end
        # Unpriced normalized usage must retain the same billable output bucket.
        unpriced = PT.TokenUsage(; input_tokens = 100, output_tokens = 5,
            reasoning_tokens = n, model_id = model, extras = msg.usage.extras)
        @test PT.call_cost(unpriced) ≈ expected
    end
    metadata = (; promptTokenCount = 100, candidatesTokenCount = 5)
    usage = PT.extract_usage(PT.GoogleSchema(), (; usage_metadata = metadata); model_id = model)
    @test usage.cost ≈ 100spec.cost_of_token_prompt + 5spec.cost_of_token_generation
    # OpenAI reasoning is already included in its output tokens.
    raw = (;
        usage = (; input_tokens = 100, output_tokens = 5,
        output_tokens_details = (; reasoning_tokens = 3)))
    usage = PT.extract_usage(PT.OpenAIResponseSchema(), (; response = raw); model_id = "gpt-4o")
    @test usage.cost == PT.call_cost_with_cache(100, 5, 0, 0, "gpt-4o")
end
