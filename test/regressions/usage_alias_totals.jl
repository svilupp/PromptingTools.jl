@testset "Model aliases preserve distinct totals without raw provider usage" begin
    for alias in ("claude", "claudes", "claudeo", "claudef", "gpt61")
        canonical = PromptingTools.MODEL_ALIASES[alias]
        counts = (; input_tokens = 100, output_tokens = 5,
            cache_read_tokens = 80, cache_write_tokens = 20)
        a = TokenUsage(; counts..., model_id = alias)
        b = TokenUsage(; counts..., model_id = canonical)
        expected = startswith(canonical, "claude-") ? 205 : 105
        @test total_tokens(a) == total_tokens(b) == expected
        @test total_tokens(a + b) == 2expected
        @test call_cost(a) == call_cost(b)
        mktemp() do path, io
            close(io)
            msg = build_message(AIMessage, "fixture", a)
            PromptingTools.save_conversation(path, [msg])
            restored = only(PromptingTools.load_conversation(path))
            @test total_tokens(restored.usage) == expected
        end
        # Explicit provider counts override model spelling and schema fallback.
        for name in (alias, canonical)
            inclusive = TokenUsage(; counts..., model_id = name,
                extras = Dict(:raw_usage => (; prompt_tokens = 100)))
            @test total_tokens(inclusive) == 105
            reported = TokenUsage(; counts..., model_id = name,
                extras = Dict(:total_tokens => 0))
            @test total_tokens(reported) == 0
        end
    end
end
