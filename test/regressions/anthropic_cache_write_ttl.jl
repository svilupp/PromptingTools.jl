@testset "Anthropic cache write cost follows the reported TTL" begin
    model = "claude-sonnet-4-20250514"
    spec = PT.MODEL_REGISTRY[model]
    for (details, one_hour) in ((nothing, 0),
        ((; ephemeral_5m_input_tokens = 100, ephemeral_1h_input_tokens = 0), 0),
        ((; ephemeral_5m_input_tokens = 0, ephemeral_1h_input_tokens = 100), 100),
        ((; ephemeral_5m_input_tokens = 65, ephemeral_1h_input_tokens = 35), 35),
        ((; ephemeral_1h_input_tokens = 35), 35))
        raw = Dict{Symbol, Any}(:input_tokens => 15, :output_tokens => 7,
            :cache_read_input_tokens => 20, :cache_creation_input_tokens => 100)
        isnothing(details) || (raw[:cache_creation] = details)
        schema = PT.TestEchoAnthropicSchema(; status = 200,
            response = Dict(:usage => raw, :stop_reason => "end_turn",
                :content => [Dict(:type => "text", :text => "fixture")]))
        msg = PT.aigenerate(schema, "fixture"; model, verbose = false)
        expected = (15 + 0.1 * 20 + 1.25 * (100 - one_hour) + 2 * one_hour) *
                   spec.cost_of_token_prompt + 7 * spec.cost_of_token_generation
        @test msg.cost ≈ expected
        @test msg.usage.cache_write_tokens == 100
        @test PT.total_tokens(msg.usage) == 142

        # Repricing a saved usage record must preserve the same TTL split.
        saved_raw = JSON3.read(JSON3.write(raw), Dict{String, Any})
        unpriced = PT.TokenUsage(; input_tokens = 15, output_tokens = 7,
            cache_read_tokens = 20, cache_write_tokens = 100, model_id = model,
            extras = Dict{Symbol, Any}(:raw_usage => saved_raw))
        @test PT.call_cost(unpriced) ≈ expected
        @test PT.call_cost(unpriced + msg.usage) ≈ 2 * expected
    end
end
