@testset "Code fixer resumes initial generation before feedback" begin
    proposal = "```julia\n1 + 1\n```"
    for catch_errors in (false, true), failures in ((), (1, 2), (2,), (1, 3))

        inputs = Vector{String}[]
        feedback = String[]
        provider = function (conversation; kwargs...)
            push!(inputs, [msg.content for msg in conversation])
            length(inputs) in failures && error("Temporary provider error")
            push!(feedback, get(kwargs, :feedback, ""))
            vcat(conversation, PT.AIMessage(proposal))
        end
        call = AICall(provider, "write code"; config = RetryConfig(; catch_errors))
        fixer = AICodeFixer(call, [PT.UserMessage("review it")]; num_rounds = 1)
        for _ in failures
            if catch_errors
                @test run!(fixer; verbose = 0) === fixer
            else
                @test_throws ErrorException("Temporary provider error") run!(fixer; verbose = 0)
            end
            @test fixer.round_counter == 0
        end
        @test run!(fixer; verbose = 0) === fixer
        @test fixer.round_counter == 1
        @test isvalid(call)
        @test isnothing(call.error)
        @test call.config.calls == 2
        # Count the consecutive failures before the first proposal was available.
        first_success = findfirst(i -> i ∉ failures, 1:(length(failures) + 1))
        @test inputs == vcat(fill(["write code"], first_success),
            fill(["write code", proposal, "review it"], length(failures) + 2 -
                                                        first_success))
        @test [msg.content for msg in call.conversation] ==
              ["write code", proposal, "review it", proposal]
        @test isempty(first(feedback))
        @test occursin("Execution has been successful", last(feedback))
        run!(fixer; verbose = 0)
        @test length(inputs) == length(failures) + 2
    end

    for pre_run in (false, true)
        attempts = Ref(0)
        provider = function (conversation; kwargs...)
            attempts[] += 1
            vcat(conversation, PT.AIMessage(proposal))
        end
        call = AICall(provider, "write code")
        pre_run && run!(call; verbose = 0)
        fixer = AICodeFixer(call, [PT.UserMessage("review it")]; num_rounds = 0)
        pre_run || run!(call; verbose = 0)
        @test run!(fixer; verbose = 0) === fixer
        @test fixer.round_counter == 0
        @test attempts[] == 1
        @test isvalid(call)
    end
end
