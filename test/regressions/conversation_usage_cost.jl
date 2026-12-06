@testset "Conversation cost includes normalized and legacy message costs" begin
    model = "gpt-4o"
    usage = PT.TokenUsage(; input_tokens = 100, output_tokens = 5, model_id = model, cost = 1.0)
    unified = PT.AIMessage("unified"; usage, run_id = 7)
    legacy = PT.DataMessage(; content = "legacy", cost = 2.0, run_id = nothing)
    fallback = PT.AIMessage("legacy cost with empty usage"; cost = 3.0,
        usage = PT.TokenUsage(), run_id = nothing)
    conflicting = PT.AIToolRequest(; cost = 10.0, usage, run_id = 8)
    free = PT.AIMessage("aggregated zero cost"; usage = PT.TokenUsage() + PT.TokenUsage(),
        run_id = 9)
    unpriced_usage = PT.TokenUsage(; input_tokens = 100, output_tokens = 5, model_id = model)
    unpriced = PT.AIMessage("lookup"; usage = unpriced_usage, run_id = 10)
    conversation = PT.AbstractMessage[PT.UserMessage("request"),
        PT.AnnotationMessage("annotation"; run_id = 7), unified, legacy, fallback,
        conflicting, unified, free, unpriced]
    expected = 7.0 + PT.call_cost(100, 5, model)
    @test PT.call_cost(unified) == 1.0
    @test PT.call_cost(unified, model) == 1.0
    @test PT.call_cost(legacy) == 2.0
    @test PT.call_cost(fallback) == 3.0
    @test PT.call_cost(conflicting) == 1.0
    @test PT.call_cost(free) == 0.0
    @test PT.call_cost(unpriced) == PT.call_cost(unpriced_usage)
    @test PT.call_cost(conversation) ≈ expected
    @test PT.call_cost([PT.TracerMessage(; object = unified), unified]) == 1.0
    buffer = IOBuffer()
    PT.save_conversation(buffer, conversation)
    @test PT.call_cost(PT.load_conversation(String(take!(buffer)))) ≈ expected
end
