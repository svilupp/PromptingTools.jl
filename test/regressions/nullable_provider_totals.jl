@testset "Nullable provider totals retain a numeric distinct-token total" begin
    for metadata in (
        (; promptTokenCount = 100, candidatesTokenCount = 50, totalTokenCount = 150,
        thoughtsTokenCount = nothing, toolUsePromptTokenCount = nothing),
        (; promptTokenCount = 100, candidatesTokenCount = 50, totalTokenCount = nothing,
        thoughtsTokenCount = nothing, toolUsePromptTokenCount = nothing),
        (; promptTokenCount = 100, candidatesTokenCount = 50))
        usage = extract_usage(PromptingTools.GoogleSchema(), (; usage_metadata = metadata))
        @test total_tokens(usage) == 150
        @test total_tokens(usage + usage) == 300
    end
    metadata = (; promptTokenCount = 100, candidatesTokenCount = 50,
        totalTokenCount = nothing, thoughtsTokenCount = 12, toolUsePromptTokenCount = 3)
    usage = extract_usage(PromptingTools.GoogleSchema(), (; usage_metadata = metadata))
    @test total_tokens(usage) == 165
    null_counts = (; promptTokenCount = nothing, candidatesTokenCount = nothing,
        cachedContentTokenCount = nothing, totalTokenCount = nothing)
    @test total_tokens(extract_usage(PromptingTools.GoogleSchema(),
        (; usage_metadata = null_counts))) == 0
    @test total_tokens(TokenUsage(; input_tokens = 100, output_tokens = 50,
        extras = Dict(:total_tokens => nothing))) == 150
    @test total_tokens(TokenUsage(; input_tokens = 100,
        extras = Dict(:total_tokens => 0))) == 0
    for raw in ((; total_tokens = 150), Dict{Symbol, Int}(:total_tokens => 150),
        Dict{String, Int}("total_tokens" => 150),
        PromptingTools.JSON3.read("{\"total_tokens\":150}"))
        @test total_tokens(TokenUsage(; input_tokens = 100, output_tokens = 50,
            extras = Dict(:raw_usage => raw))) == 150
    end
    mktemp() do path, io
        close(io)
        msg = build_message(AIMessage, "fixture", usage + usage)
        PromptingTools.save_conversation(path, [msg])
        restored = only(PromptingTools.load_conversation(path))
        @test total_tokens(restored.usage) == 330
    end
end

@testset "Provider usage shape takes precedence over the model name" begin
    model = "claude-sonnet-4-20250514"
    wire = (; response = Dict(:usage => Dict(:prompt_tokens => 100, :completion_tokens => 50,
        :prompt_tokens_details => Dict(:cached_tokens => 80))))
    compatible = extract_usage(OpenAISchema(), wire; model_id = model)
    @test total_tokens(compatible) == 150
    manual = TokenUsage(input_tokens = 100, output_tokens = 50, cache_read_tokens = 80,
        model_id = model)
    @test total_tokens(manual) == 230
end
