@testset "RetryConfig" begin
    config = RetryConfig()
    config.retries = 1
    config.calls = 1

    # Show method
    io = IOBuffer()
    show(io, config)
    str = String(take!(io))
    @test str ==
          "RetryConfig\n  retries: Int64 1\n  calls: Int64 1\n  max_retries: Int64 10\n  max_calls: Int64 99\n  retry_delay: Int64 0\n  n_samples: Int64 1\n  scoring: PromptingTools.Experimental.AgentTools.UCT\n  ordering: Symbol PostOrderDFS\n  feedback_inplace: Bool false\n  feedback_template: Symbol FeedbackFromEvaluator\n  temperature: Float64 0.7\n  catch_errors: Bool false\n"

    ## copy
    config2 = copy(config)
    @test config2 == config
    @test config2 !== config
end

@testset "AICall" begin
    # Create AICall with default parameters
    default_call = AICall(identity)
    @test default_call.func === identity
    @test isnothing(default_call.schema)
    @test isempty(default_call.conversation)
    @test isempty(default_call.kwargs)
    @test isnothing(default_call.success)
    @test isnothing(default_call.error)

    # Custom function
    custom_func = x -> x * 2
    custom_call = AICall(custom_func)
    @test custom_call.func === custom_func

    # Different conversation types
    aicall = AICall(identity, [PT.UserMessage("Hi")])
    @test aicall.conversation == [PT.UserMessage("Hi")]
    aicall = AICall(identity, "Hi")
    @test aicall.conversation == [PT.UserMessage("Hi")]
    aicall = AICall(identity, :BlankSystemUser)
    @test aicall.conversation == [PT.SystemMessage("{{system}}")
                                  PT.UserMessage("{{user}}")]
    aicall = AICall(identity, AITemplate(:BlankSystemUser))
    @test aicall.conversation == [PT.SystemMessage("{{system}}")
                                  PT.UserMessage("{{user}}")]

    # derived methods
    aicall = AIGenerate()
    @test aicall.func == aigenerate
    aicall = AIExtract()
    @test aicall.func == aiextract
    aicall = AIEmbed()
    @test aicall.func == aiembed
    aicall = AIScan()
    @test aicall.func == aiscan
    aicall = AIClassify()
    @test aicall.func == aiclassify

    # Wrong arguments
    @test_throws AssertionError AICall(identity, "arg1", "arg2", "arg3")

    # run! method
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    run!(aicall)
    @test isa(aicall, AICall)
    @test aicall.conversation[end].content == "Hello!"

    # catch_error
    pass_func(args...; kwargs...) = nothing
    @test_throws Exception run!(AICall(pass_func, PT.PROMPT_SCHEMA))

    # Functor with String
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    result = aicall("test string")
    @test isa(result, AICall)
    @test result.conversation[2] == PT.UserMessage("test string")
    @test result.conversation[3].content == "Hello!"

    # Functor with UserMessage
    user_msg = PT.UserMessage("test message")
    result = aicall(user_msg)
    @test isa(result, AICall)
    @test result.conversation[end].content == "Hello!"
    @test result.conversation[end - 1] == PT.UserMessage("test message")
    # Invalid Argument Type
    @test_throws ErrorException AICall(identity, 123)

    # Show method
    aicall = AICall(identity, schema)
    aicall.conversation = [PT.UserMessage("Hi!"), PT.AIMessage("Test message")]
    aicall.success = true
    io = IOBuffer()
    show(io, aicall)
    output = String(take!(io))
    @test output ==
          "AICall{typeof(identity)}(Messages: 2, Success: true)\n- Preview of the Latest AIMessage (see property `:conversation`):\n Test message"

    ## last_message, last_output
    @test last_output(aicall) == aicall.conversation[end].content
    @test last_message(aicall) == aicall.conversation[end]

    ## isvalid
    @test isvalid(aicall) == aicall.success

    ## copy
    aicall = AICall(identity)
    aicall2 = copy(aicall)
    @test aicall == aicall2
    @test aicall !== aicall2
end

@testset "AICodeFixer" begin
    # default constructor
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    codefixer = AICodeFixer(aicall, [PT.UserMessage("Test")])
    @test codefixer.call === aicall
    @test length(codefixer.templates) == 1
    @test codefixer.num_rounds == 3  # Default value
    @test codefixer.round_counter == 0
    @test codefixer.feedback_func === aicodefixer_feedback
    @test isempty(codefixer.kwargs)

    # Custom Constructor
    custom_func = x -> x * 2
    aicall = AICall(custom_func)
    custom_template = [PT.UserMessage("Custom Test")]
    custom_rounds = 5
    codefixer = AICodeFixer(aicall, custom_template; num_rounds = custom_rounds)
    @test codefixer.call.func == custom_func
    @test codefixer.templates == custom_template
    @test codefixer.num_rounds == custom_rounds

    # run! Method
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    codefixer = AICodeFixer(aicall, [PT.UserMessage("Test")])
    run!(codefixer)
    @test codefixer.round_counter == codefixer.num_rounds
    @test codefixer.call.success == true
    @test codefixer.call.conversation[end - 1] == PT.UserMessage("Test")
    @test codefixer.call.conversation[end].content == PT.AIMessage("Hello!").content

    ## Run for a few more iterations
    run!(codefixer; num_rounds = 2)
    @test codefixer.round_counter == codefixer.num_rounds + 2

    # symbol template
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    codefixer = AICodeFixer(aicall, :CodeFixerShort)
    run!(codefixer)
    @test codefixer.round_counter == codefixer.num_rounds
    @test codefixer.call.success == true
    @test codefixer.call.conversation[end].content == PT.AIMessage("Hello!").content
    # AITemplate template
    codefixer = AICodeFixer(aicall, AITemplate(:CodeFixerShort))
    @test length(codefixer.templates) == 1

    # Zero Rounds
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    schema = PT.TestEchoOpenAISchema(; response, status = 200)
    aicall = AICall(aigenerate, schema)
    codefixer = AICodeFixer(aicall, [PT.UserMessage("Test")]; num_rounds = 0)
    run!(codefixer)
    @test codefixer.round_counter == 0
    @test codefixer.num_rounds == 0
    ## No Test
    @test codefixer.call.conversation[end].content == PT.AIMessage("Hello!").content

    # Invalid Template
    aicall = AICall(identity)
    @test_throws AssertionError AICodeFixer(aicall, :InvalidSymbol; num_rounds = 0)

    # Show method
    aicall = AICall(identity)
    codefixer = AICodeFixer(aicall, [PT.UserMessage("Fix this")], num_rounds = 5)

    # Capture the output of show
    io = IOBuffer()
    show(io, codefixer)
    output = String(take!(io))
    @test output == "AICodeFixer(Rounds: 0/5)"
end

include("regressions/initial_fixer_recovery.jl")

@testset "AICall sample budget caps provider batches" begin
    function sampling_provider(; excess = 0, fail = false, empty_result = false)
        requested = Int[]
        provider = function (conversation; api_kwargs = (;), kwargs...)
            n = get(api_kwargs, :n, 1)
            push!(requested, n)
            fail && error("provider failed")
            empty_result && return PT.AbstractMessage[]
            messages = [PT.AIMessage("sample$i"; run_id = length(requested), sample_id = i)
                        for i in 1:(n + excess)]
            vcat(conversation, messages)
        end
        provider, requested
    end
    for (limit, target, batch, expected) in ((1, 1, 3, [1]), (2, 3, 3, [2]),
        (5, 3, 2, [2, 1]), (5, 1, 3, [1]))
        provider, requested = sampling_provider()
        call = AICall(provider, "prompt";
            config = RetryConfig(; max_calls = limit, n_samples = target),
            api_kwargs = (; n = batch))
        run!(call; verbose = 0)
        @test requested == expected
        @test call.config.calls == min(limit, target)
        @test length(call.samples.children) == min(limit, target)
        @test isvalid(call)
    end
    provider, requested = sampling_provider(; excess = 2)
    call = AICall(provider, "prompt"; config = RetryConfig(; max_calls = 1), api_kwargs = (;
        n = 3))
    run!(call; verbose = 0)
    @test requested == [1]
    @test call.config.calls == length(call.samples.children) == 1
    @test PT.last_output(call) == "sample1"
    provider, requested = sampling_provider()
    call = AICall(provider, "prompt"; config = RetryConfig(; n_samples = 3))
    run!(call; verbose = 0)
    @test requested == [1, 1, 1]
    @test call.config.calls == 3
    call.config.max_calls = 3
    run!(call; verbose = 0)
    @test requested == [1, 1, 1]
    for empty_result in (false, true)
        provider, requested = sampling_provider(; fail = !empty_result, empty_result)
        call = AICall(provider, "prompt"; config = RetryConfig(; n_samples = 3, catch_errors = true))
        run!(call; verbose = 0)
        @test length(requested) == 1
        @test call.config.calls == 0
        @test isempty(call.samples.children)
        @test !isvalid(call)
        @test call.error isa Exception
    end
end

include("regressions/partial_sample_state.jl")

@testset "AICall exhausted invocation preserves completed conversation" begin
    attempts = Ref(0)
    provider = function (conversation; kwargs...)
        attempts[] += 1
        vcat(conversation, PT.AIMessage("answer$(attempts[])"))
    end
    call = AICall(provider, "first"; config = RetryConfig(; max_calls = 1))
    run!(call; verbose = 0)
    previous = copy(call.conversation)
    active = call.active_sample_id
    @test isvalid(call)
    @test call("second"; verbose = 0) === call
    @test !isvalid(call)
    @test call.error isa ErrorException
    @test occursin("Maximum call budget", sprint(showerror, call.error))
    @test attempts[] == call.config.calls == 1
    @test call.conversation == previous
    @test call.active_sample_id == active
    @test PT.isaimessage(PT.last_message(call))
    @test PT.last_output(call) == "answer1"
    run!(call; verbose = 0)
    @test !isvalid(call)
    @test call.conversation == previous
    call.config.max_calls = 2
    call("third"; verbose = 0)
    @test isvalid(call)
    @test isnothing(call.error)
    @test attempts[] == 2
    @test PT.last_output(call) == "answer2"
    @test count(m -> PT.isusermessage(m) && m.content == "second", call.conversation) == 0
end

@testset "AICodeFixer resumes completed rounds after provider failure" begin
    function make_fixer(fail_once; catch_errors = false)
        attempts = Ref(0)
        provider = function (conversation; kwargs...)
            attempts[] += 1
            fail_once && attempts[] == 3 && error("temporary failure")
            vcat(conversation, PT.AIMessage("reply"))
        end
        call = AICall(provider, "first"; config = RetryConfig(; catch_errors))
        fixer = AICodeFixer(
            call, [PT.UserMessage("round-one"), PT.UserMessage("round-two")];
            num_rounds = 2, feedback_func = _ -> (;))
        fixer, attempts
    end
    control, control_attempts = make_fixer(false)
    run!(control; verbose = 0)
    for catch_errors in (false, true)
        fixer, attempts = make_fixer(true; catch_errors)
        if catch_errors
            run!(fixer; verbose = 0)
        else
            @test_throws ErrorException("temporary failure") run!(fixer; verbose = 0)
        end
        @test fixer.round_counter == 1
        @test fixer.call.config.calls == 2
        @test PT.last_output(fixer.call) == "reply"
        @test PT.isaimessage(PT.last_message(fixer.call))
        @test [m.content for m in fixer.call.conversation if PT.isusermessage(m)] ==
              ["first", "round-one"]
        run!(fixer; verbose = 0)
        @test fixer.round_counter == 2
        @test fixer.call.config.calls == control.call.config.calls == 3
        @test attempts[] == 4
        @test control_attempts[] == 3
        @test [m.content for m in fixer.call.conversation] ==
              [m.content for m in control.call.conversation]
        run!(fixer; verbose = 0)
        @test attempts[] == 4
    end
end

include("regressions/explicit_temperature.jl")
