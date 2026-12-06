using OpenAI
using PromptingTools.Experimental.AgentTools: split_multi_samples

struct TracedBatchSchema <: PT.AbstractOpenAISchema
    requested::Vector{Int}
    excess::Int
end
function OpenAI.create_chat(schema::TracedBatchSchema, key::AbstractString,
        model::AbstractString, conversation; n = 1, kwargs...)
    push!(schema.requested, n)
    length(schema.requested) <= 2 || error("Unexpected provider request")
    return (; status = 200,
        response = Dict(:choices =>
            [Dict(:message => Dict(:content => "answer$i")) for i in 1:(n + schema.excess)]))
end

@testset "Traced batches respect the admitted sample budget" begin
    for wrap in (identity, PT.TracerSchema, schema -> PT.SaverSchema(PT.TracerSchema(schema)))
        for (limit, target, batch, excess, requested) in (
            (2, 2, 2, 0, [2]), (2, 3, 3, 0, [2]),
            (5, 3, 2, 0, [2, 1]), (1, 1, 3, 2, [1]))
            mktempdir() do directory
                provider = TracedBatchSchema(Int[], excess)
                prompt = PT.AbstractMessage[PT.UserMessage("previous question"),
                    PT.AIMessage("previous answer"; run_id = typemin(Int), sample_id = 1),
                    PT.UserMessage("question")]
                call = AIGenerate(wrap(provider), prompt;
                    config = RetryConfig(; max_calls = limit, n_samples = target),
                    api_kwargs = (; n = batch), verbose = false,
                    tracer_kwargs = (; log_dir = directory, meta = Dict(:marker => "kept")))
                run!(call; verbose = 0)
                @test provider.requested == requested
                @test call.config.calls == min(limit, target)
                @test length(call.samples.children) == min(limit, target)
                @test all(call.samples.children) do node
                    count(
                        msg -> PT.isaimessage(msg) &&
                               startswith(msg.content, "answer"), node.data) == 1
                end
                @test all(
                    node -> count(msg -> msg.content == "previous answer", node.data) == 1,
                    call.samples.children)
                if wrap !== identity
                    @test all(node -> PT.istracermessage(last(node.data)), call.samples.children)
                    @test all(node -> PT.meta(last(node.data))[:marker] == "kept", call.samples.children)
                end
                files = readdir(directory; join = true)
                @test all(file -> !isempty(PT.load_conversation(file)), files)
                if limit == target == batch == 2 && excess == 0
                    before = copy(provider.requested)
                    airetry!(x -> PT.last_output(x) == "answer2", call; verbose = 0)
                    @test PT.last_output(call) == "answer2"
                    @test provider.requested == before
                end
            end
        end
    end

    # Individually constructed wrappers have distinct tracer IDs, but the
    # underlying assistant run/sample IDs still identify one provider batch.
    answers = PT.AbstractMessage[PT.UserMessage("question"),
        PT.TracerMessage(PT.AIMessage("left"; run_id = 42, sample_id = 1); run_id = 10),
        PT.TracerMessage(PT.AIMessage("right"; run_id = 42, sample_id = 2); run_id = 11)]
    split = split_multi_samples(answers)
    @test length(split) == 2
    @test last(split[1]) === answers[2]
    @test last(split[2]) === answers[3]
end
