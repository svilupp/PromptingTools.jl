using PromptingTools.Experimental.AgentTools: find_node

@testset "Partial sampling preserves the active conversation" begin
    for failure_at in (0, 1, 2), catch_errors in (false, true)

        attempts = Ref(0)
        inputs = Vector{String}[]
        provider = function (conversation; kwargs...)
            attempts[] += 1
            attempts[] <= 4 || error("Unexpected provider request")
            push!(inputs, [msg.content for msg in conversation])
            attempts[] == failure_at && error("Provider failure")
            vcat(conversation, PT.AIMessage("answer$(attempts[])"))
        end
        call = AICall(provider, "question";
            config = RetryConfig(; n_samples = 2, max_calls = 4, catch_errors))
        if failure_at > 0 && !catch_errors
            @test_throws ErrorException("Provider failure") run!(call; verbose = 0)
        else
            run!(call; verbose = 0)
        end
        @test isvalid(call) == (failure_at == 0)
        active = find_node(call.samples, call.active_sample_id)
        if failure_at == 1
            @test isnothing(active)
            @test call.config.calls == 0
        else
            @test active.data === call.conversation
            @test PT.last_output(call) == (failure_at == 2 ? "answer1" : "answer2")
            @test [msg.content for msg in call.samples.data] == ["question"]
            @test call.config.calls == (failure_at == 2 ? 1 : 2)
        end
        @test inputs == fill(["question"], failure_at == 1 ? 1 : 2)
        checkpoint = copy(call.conversation)
        previous_requests = attempts[]
        run!(call; verbose = 0)
        @test isvalid(call)
        @test isnothing(call.error)
        @test all(input == [msg.content for msg in checkpoint]
        for input in inputs[(previous_requests + 1):end])
        selected = find_node(call.samples, call.active_sample_id)
        @test selected.data === call.conversation
        @test selected.parent === (isnothing(active) ? call.samples : active)
        if !isnothing(active)
            @test selected.data[1:length(active.data)] == active.data
        end
    end
end
