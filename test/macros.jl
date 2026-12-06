using PromptingTools: @ai_str, @aai_str, @ai!_str, @aai!_str
using PromptingTools: TestEchoOpenAISchema, push_conversation!, CONV_HISTORY, UserMessage

# Develop the test for all ai"" macros...
# eg, ai"Hello echo"echo0 will send it to our echo model

# Global variables for conversation history and max length for testing purposes

@testset "ai_str,ai!_str" begin
    ## Setup echo
    # corresponds to OpenAI API v1
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    PT.register_model!(;
        name = "echo0",
        schema = TestEchoOpenAISchema(; response, status = 200))

    # Test generation of AI response using the basic macro with no model alias (default model)
    response = ai"Hello, how are you?"echo0 # simple call using the default model
    @test response.content == "Hello!"
    schema_ref = PT.MODEL_REGISTRY["echo0"].schema
    @test schema_ref.inputs ==
          [Dict("role" => "system", "content" => "Act as a helpful AI assistant")
           Dict("role" => "user", "content" => "Hello, how are you?")]

    # Test the macro with string interpolation
    a = 1
    response = ai"What is `$a+$a`?"echo0 # Test with interpolated variable
    schema_ref = PT.MODEL_REGISTRY["echo0"].schema
    @test schema_ref.inputs ==
          [Dict("role" => "system", "content" => "Act as a helpful AI assistant")
           Dict("role" => "user", "content" => "What is `1+1`?")]

    # ai!_str_macro" begin
    # Prepopulate conversation history
    push_conversation!(CONV_HISTORY, [AIMessage("Say hi.")], 999)

    # Test if it continues the conversation as expected
    response = ai!"Hi again!"echo0 # continue the conversation
    schema_ref = PT.MODEL_REGISTRY["echo0"].schema
    @test schema_ref.inputs ==
          [Dict("role" => "system", "content" => "Act as a helpful AI assistant"),
        Dict("role" => "assistant", "content" => "Say hi."),
        Dict("role" => "user", "content" => "Hi again!")]

    @test CONV_HISTORY[end][end].content == "Hello!"

    # Test an assertion that there is conversation history
    empty!(CONV_HISTORY)
    @test_throws AssertionError ai!"Where are you located?"

    # clean up
    empty!(CONV_HISTORY)
end

@testset "aai_str,aai!_str" begin
    ## Setup echo
    # corresponds to OpenAI API v1
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))
    PT.register_model!(;
        name = "echo0",
        schema = TestEchoOpenAISchema(; response, status = 200))

    # default test
    response = aai"Hello, how are you?"echo0 # simple call using the default model
    wait(response) # Wait for the task to complete
    @test fetch(response).content == "Hello!"
    schema_ref = PT.MODEL_REGISTRY["echo0"].schema
    @test schema_ref.inputs ==
          [Dict("role" => "system", "content" => "Act as a helpful AI assistant")
           Dict("role" => "user", "content" => "Hello, how are you?")]
    @test CONV_HISTORY[end][end].content == "Hello!"

    # continue conversation
    push_conversation!(CONV_HISTORY, [AIMessage("Say hi.")], 999)
    response = aai!"Hi again!"echo0 # continue the conversation
    wait(response) # Wait for the task to complete
    schema_ref = PT.MODEL_REGISTRY["echo0"].schema
    @test schema_ref.inputs ==
          [Dict("role" => "system", "content" => "Act as a helpful AI assistant"),
        Dict("role" => "assistant", "content" => "Say hi."),
        Dict("role" => "user", "content" => "Hi again!")]

    @test CONV_HISTORY[end][end].content == "Hello!"

    # clean up
    empty!(CONV_HISTORY)
end

# A provider gate makes the begin/new-chat/finish schedules deterministic.
struct HistoryGateSchema <: PT.AbstractOpenAISchema
    begun::Channel{Vector{String}}
    gates::Dict{String, Channel{Nothing}}
end
function OpenAI.create_chat(schema::HistoryGateSchema, key::AbstractString,
        model::AbstractString, conversation; kwargs...)
    input = String[m["content"] for m in conversation if m["role"] == "user"]
    label = last(input)
    if haskey(schema.gates, label)
        put!(schema.begun, input)
        take!(schema.gates[label])
    end
    return (; status = 200,
        response = Dict(:choices => [Dict(:message => Dict(:content => "reply-$label"))]))
end

@testset "History macro ownership and stale turns" begin
    old_history = copy(CONV_HISTORY)
    old_limit = PT.MAX_HISTORY_LENGTH
    begun = Channel{Vector{String}}(8)
    gates = Dict(label => Channel{Nothing}(1) for label in ("P", "Q"))
    PT.register_model!(; name = "historygate", schema = HistoryGateSchema(begun, gates))
    users(conv) = [m.content for m in conv if PT.isusermessage(m)]
    function next_input()
        timedwait(() -> isready(begun), 10) == :ok || error("Provider gate did not begin")
        return take!(begun)
    end
    try
        # Both new-chat macros leave a pending reply attached to the older slot.
        for async_new in (false, true), async_reply in (false, true)

            empty!(CONV_HISTORY)
            ai"A"historygate
            pending = async_reply ? aai!"P"historygate :
                      Threads.@spawn(ai!"P"historygate)
            @test next_input() == ["A", "P"]
            async_new ? fetch(aai"B"historygate) : ai"B"historygate
            put!(gates["P"], nothing)
            @test fetch(pending).content == "reply-P"
            @test users(CONV_HISTORY[1]) == ["A", "P"]
            @test users(CONV_HISTORY[2]) == ["B"]
        end
        # A second reply begun from the same turn cannot overwrite the first.
        for async_reply in (false, true)
            empty!(CONV_HISTORY)
            ai"A"historygate
            first_reply = aai!"P"historygate
            @test next_input() == ["A", "P"]
            second_reply = async_reply ? aai!"Q"historygate :
                           Threads.@spawn(ai!"Q"historygate)
            @test next_input() == ["A", "Q"]
            put!(gates["P"], nothing)
            @test fetch(first_reply).content == "reply-P"
            put!(gates["Q"], nothing)
            @test_throws TaskFailedException fetch(second_reply)
            @test second_reply.exception isa ArgumentError
            @test occursin("Conversation changed", sprint(showerror, second_reply.exception))
            @test users(only(CONV_HISTORY)) == ["A", "P"]
        end
        # A reply for an evicted conversation must fail without changing its replacement.
        for async_new in (false, true), async_reply in (false, true)

            empty!(CONV_HISTORY)
            PT.MAX_HISTORY_LENGTH = 1
            ai"A"historygate
            pending = async_reply ? aai!"P"historygate :
                      Threads.@spawn(ai!"P"historygate)
            @test next_input() == ["A", "P"]
            async_new ? fetch(aai"B"historygate) : ai"B"historygate
            put!(gates["P"], nothing)
            @test_throws TaskFailedException fetch(pending)
            @test pending.exception isa ArgumentError
            @test users(only(CONV_HISTORY)) == ["B"]
        end
        # Evicting an older slot may shift the retained target's index.
        empty!(CONV_HISTORY)
        PT.MAX_HISTORY_LENGTH = 2
        ai"older"historygate
        ai"A"historygate
        pending = aai!"P"historygate
        @test next_input() == ["A", "P"]
        fetch(aai"B"historygate)
        put!(gates["P"], nothing)
        @test fetch(pending).content == "reply-P"
        @test users(CONV_HISTORY[1]) == ["A", "P"]
        @test users(CONV_HISTORY[2]) == ["B"]
        # Direct edits of a retained vector also invalidate its captured turn.
        empty!(CONV_HISTORY)
        ai"A"historygate
        pending = aai!"P"historygate
        @test next_input() == ["A", "P"]
        lock(PT.CONV_HISTORY_LOCK) do
            push!(last(CONV_HISTORY), UserMessage("external edit"))
        end
        put!(gates["P"], nothing)
        @test_throws TaskFailedException fetch(pending)
        @test pending.exception isa ArgumentError
        @test users(only(CONV_HISTORY)) == ["A", "external edit"]
        # Serialized continuation is the positive control and retains all turns.
        PT.MAX_HISTORY_LENGTH = old_limit
        empty!(CONV_HISTORY)
        ai"A"historygate
        for label in ("P", "Q")
            pending = label == "P" ? aai!"P"historygate : aai!"Q"historygate
            @test last(next_input()) == label
            put!(gates[label], nothing)
            @test fetch(pending).content == "reply-$label"
        end
        @test users(only(CONV_HISTORY)) == ["A", "P", "Q"]
    finally
        PT.MAX_HISTORY_LENGTH = old_limit
        empty!(CONV_HISTORY)
        append!(CONV_HISTORY, old_history)
        delete!(PT.MODEL_REGISTRY, "historygate")
    end
end

@testset "Pending history uses an independent mutable snapshot" begin
    old_history = copy(CONV_HISTORY)
    old_limit = PT.MAX_HISTORY_LENGTH
    begun = Channel{Vector{String}}(2)
    release = Channel{Nothing}(1)
    PT.register_model!(; name = "mutablehistorygate",
        schema = HistoryGateSchema(begun, Dict("P" => release)))
    try
        PT.MAX_HISTORY_LENGTH = 5
        for edit in (false, true)
            empty!(CONV_HISTORY)
            cycle = Dict{Symbol, Any}(:items => [1, 2])
            cycle[:self] = cycle
            traced = PT.TracerMessage(UserMessage("original");
                meta = Dict{Symbol, Any}(:nested => Dict(:items => [1, 2]),
                    :counter => Ref(3), :cycle => cycle, :integer => big"12",
                    :decimal => big"1.25"))
            push!(CONV_HISTORY, PT.AbstractMessage[traced])
            pending = aai!"P"mutablehistorygate
            @test timedwait(() -> isready(begun), 10) == :ok
            @test take!(begun) == ["original", "P"]
            if edit
                lock(PT.CONV_HISTORY_LOCK) do
                    traced.object = UserMessage("edited")
                end
            end
            put!(release, nothing)
            if edit
                @test_throws TaskFailedException fetch(pending)
                @test pending.exception isa ArgumentError
                @test only(only(CONV_HISTORY)).content == "edited"
            else
                @test fetch(pending).content == "reply-P"
                @test [m.content for m in only(CONV_HISTORY) if PT.isusermessage(m)] ==
                      ["original", "P"]
                retained = only(filter(PT.istracermessage, only(CONV_HISTORY)))
                @test PT.meta(retained)[:nested] == Dict(:items => [1, 2])
                @test PT.meta(retained)[:counter][] == 3
                @test PT.meta(retained)[:cycle][:self] === PT.meta(retained)[:cycle]
                @test PT.meta(retained)[:cycle][:items] == [1, 2]
                @test PT.meta(retained)[:integer] == big"12"
                @test PT.meta(retained)[:decimal] == big"1.25"
            end
        end
        # Replay identity changes matter even when rendered content is identical.
        for wrap in (identity, PT.TracerMessage), field in (:run_id, :sample_id)

            empty!(CONV_HISTORY)
            original = AIMessage("same answer"; run_id = 41, sample_id = 1)
            push!(CONV_HISTORY, PT.AbstractMessage[UserMessage("original"), wrap(original)])
            pending = aai!"P"mutablehistorygate
            @test timedwait(() -> isready(begun), 10) == :ok
            @test take!(begun) == ["original", "P"]
            replacement = field == :run_id ?
                          AIMessage("same answer"; run_id = 42, sample_id = 1) :
                          AIMessage("same answer"; run_id = 41, sample_id = 2)
            lock(PT.CONV_HISTORY_LOCK) do
                if wrap === identity
                    CONV_HISTORY[end][end] = replacement
                else
                    CONV_HISTORY[end][end].object = replacement
                end
            end
            put!(release, nothing)
            @test_throws TaskFailedException fetch(pending)
            @test pending.exception isa ArgumentError
            @test length(only(CONV_HISTORY)) == 2
            @test getproperty(last(only(CONV_HISTORY)), field) ==
                  (field == :run_id ? 42 : 2)
        end
    finally
        PT.MAX_HISTORY_LENGTH = old_limit
        empty!(CONV_HISTORY)
        append!(CONV_HISTORY, old_history)
        delete!(PT.MODEL_REGISTRY, "mutablehistorygate")
    end
end

include("regressions/history_identity_keys.jl")
