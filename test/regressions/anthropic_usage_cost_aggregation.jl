@testset "Unpriced usage and mixed usage sums retain provider cache accounting" begin
    model = "claude-sonnet-4-20250514"
    raw = (; input_tokens = 100, output_tokens = 0, cache_read_input_tokens = 80)
    extracted = extract_usage(AnthropicSchema(), (; response = (; usage = raw)); model_id = model)
    unpriced = TokenUsage(; input_tokens = 100, cache_read_tokens = 80, model_id = model)
    @test call_cost(unpriced) ≈ 0.000324
    @test call_cost(unpriced) ≈ extracted.cost
    @test call_cost(unpriced + unpriced) ≈ 0.000648
    priced = TokenUsage(; input_tokens = 100, cache_read_tokens = 80,
        model_id = model, cost = 0.7)
    @test call_cost(priced) == 0.7
    @test call_cost(priced + unpriced) ≈ 0.700324
    @test call_cost(unpriced + priced) ≈ 0.700324
    @test call_cost(extracted + extracted) ≈ 0.000648
    unknown = TokenUsage(; input_tokens = 100, model_id = "unknown-provider-model")
    empty_known = TokenUsage(; model_id = "gpt-4o")
    @test call_cost(empty_known + unknown) == 0.0
    @test call_cost(unknown + empty_known) == 0.0
    @test call_cost((empty_known + unknown) + unpriced) ≈ 0.000324
    @test call_cost(empty_known + (unknown + unpriced)) ≈ 0.000324
    for other_model in ("gpt-4o", "gemini-2.5-flash")
        usage = TokenUsage(; input_tokens = 100, cache_read_tokens = 80, model_id = other_model)
        expected = call_cost_with_cache(100, 0, 80, 0, other_model)
        @test call_cost(usage) == expected
        @test call_cost(usage + unpriced) ≈ expected + 0.000324
        @test call_cost(unpriced + usage) ≈ expected + 0.000324
        @test call_cost((usage + unpriced) + priced) ≈ expected + 0.700324
        @test call_cost(usage + (unpriced + priced)) ≈ expected + 0.700324
    end
    # Saved raw usage can use string keys, and explicit provider counters take
    # precedence over a model name shared by an OpenAI-compatible route.
    raw_usage = Dict("input_tokens" => 100, "cache_read_input_tokens" => 80)
    legacy = TokenUsage(; input_tokens = 100, cache_read_tokens = 80,
        model_id = model, extras = Dict(:raw_usage => raw_usage))
    @test call_cost(legacy) ≈ 0.000324
    named_raw = TokenUsage(; input_tokens = 100, cache_read_tokens = 80,
        model_id = model, extras = Dict(:raw_usage => raw))
    @test call_cost(named_raw) ≈ 0.000324
    inclusive = TokenUsage(; input_tokens = 100, cache_read_tokens = 80,
        model_id = model, extras = Dict(:raw_usage => (; prompt_tokens = 100)))
    @test call_cost(inclusive) == call_cost_with_cache(100, 0, 80, 0, model)
    mktemp() do path, io
        close(io)
        msg = build_message(AIMessage, "fixture", priced + legacy)
        PromptingTools.save_conversation(path, [msg])
        restored = only(PromptingTools.load_conversation(path))
        @test restored.usage.cost ≈ 0.700324
        @test call_cost(restored.usage) ≈ 0.700324
        msg = build_message(AIMessage, "fixture", empty_known + unknown)
        PromptingTools.save_conversation(path, [msg])
        restored = only(PromptingTools.load_conversation(path))
        @test call_cost(restored.usage) == 0.0
    end
end
