struct InitialRetrySchema <: PT.AbstractOpenAISchema
    inputs::Vector{Vector{String}}
    fail_count::Int
end
function OpenAI.create_chat(schema::InitialRetrySchema, key::AbstractString,
        model::AbstractString, conversation; kwargs...)
    input = String[msg["content"] for msg in conversation if msg["role"] == "user"]
    push!(schema.inputs, input)
    length(schema.inputs) <= schema.fail_count + 1 || error("Unexpected provider request")
    length(schema.inputs) <= schema.fail_count && error("Initial provider failure")
    return (; status = 200,
        response = Dict(:choices =>
            [Dict(:message => Dict(:content => "answer"))]))
end

@testset "Initial agent retries retain the pending prompt" begin
    for catch_errors in (false, true), fail_count in (0, 1)

        schema = InitialRetrySchema(Vector{String}[], fail_count)
        call = AIGenerate(schema, "Ask {{subject}}"; subject = "math", verbose = false,
            config = RetryConfig(; catch_errors, max_retries = 2))
        if fail_count > 0 && !catch_errors
            @test_throws ErrorException("Initial provider failure") run!(call; verbose = 0)
        else
            run!(call; verbose = 0)
        end
        @test call.config.calls == (fail_count == 0 ? 1 : 0)
        airetry!(isvalid, call; verbose = 0)
        @test schema.inputs == fill(["Ask math"], fail_count + 1)
        @test isvalid(call)
        @test isnothing(call.error)
        @test call.config.calls == 1
        @test [msg.content for msg in call.samples.data if PT.isusermessage(msg)] ==
              ["Ask math"]
        @test [msg.content for msg in call.conversation if PT.isusermessage(msg)] ==
              ["Ask math"]
    end

    # A later pending turn before the first successful admission is retained too.
    schema = InitialRetrySchema(Vector{String}[], 2)
    call = AIGenerate(schema, "original"; verbose = false,
        config = RetryConfig(; catch_errors = true, max_retries = 2))
    run!(call; verbose = 0)
    call("additional context"; verbose = 0)
    @test call.config.calls == 0
    airetry!(isvalid, call; verbose = 0)
    @test schema.inputs == [["original"], ["original", "additional context"],
        ["original", "additional context"]]
    @test call.config.calls == 1
    @test isvalid(call)
end
