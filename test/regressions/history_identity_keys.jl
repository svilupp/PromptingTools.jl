struct IdentityHistorySchema <: PT.AbstractOpenAISchema
    begun::Channel{Nothing}
    release::Channel{Nothing}
end
function OpenAI.create_chat(schema::IdentityHistorySchema, key::AbstractString,
        model::AbstractString, conversation; kwargs...)
    put!(schema.begun, nothing)
    take!(schema.release)
    return (; status = 200,
        response = Dict(:choices =>
            [Dict(:message => Dict(:content => "reply"))]))
end

@testset "History snapshots retain identity-keyed metadata" begin
    previous = copy(PT.CONV_HISTORY)
    begun = Channel{Nothing}(1)
    release = Channel{Nothing}(1)
    PT.register_model!(; name = "identityhistory", schema = IdentityHistorySchema(begun, release))
    try
        for asynchronous in (false, true),
            edit in (:none, :ordinary, :value, :key, :replace, :swap)

            empty!(PT.CONV_HISTORY)
            first_key, second_key = Ref(1), Ref(1)
            data = edit == :ordinary ? Dict{Any, Any}() : IdDict{Any, Any}()
            data[first_key], data[second_key] = Ref(10), Ref(20)
            data[:self] = data
            traced = PT.TracerMessage(PT.UserMessage("original");
                meta = Dict{Symbol, Any}(:data => data))
            push!(PT.CONV_HISTORY, PT.AbstractMessage[traced])
            pending = asynchronous ? aai!"followup"identityhistory :
                      Threads.@spawn(ai!"followup"identityhistory)
            @test timedwait(() -> isready(begun), 10) == :ok
            take!(begun)
            lock(PT.CONV_HISTORY_LOCK) do
                if edit == :value
                    data[first_key][] = 11
                elseif edit == :key
                    first_key[] = 2
                elseif edit == :replace
                    value = pop!(data, first_key)
                    data[Ref(1)] = value
                elseif edit == :swap
                    data[first_key], data[second_key] = data[second_key], data[first_key]
                end
            end
            put!(release, nothing)
            result = try
                fetch(pending)
            catch err
                err
            end
            if edit in (:none, :ordinary)
                @test result isa PT.AIMessage
                @test [m.content for m in only(PT.CONV_HISTORY) if PT.isusermessage(m)] ==
                      ["original", "followup"]
                retained = PT.meta(only(filter(PT.istracermessage, only(PT.CONV_HISTORY))))[:data]
                @test retained[:self] === retained
                @test sort([value[] for (key, value) in retained if key isa Ref]) ==
                      [10, 20]
            else
                @test result isa TaskFailedException
                @test pending.exception isa ArgumentError
                @test only(only(PT.CONV_HISTORY)) === traced
                @test PT.meta(traced)[:data] === data
            end
        end
    finally
        empty!(PT.CONV_HISTORY)
        append!(PT.CONV_HISTORY, previous)
        delete!(PT.MODEL_REGISTRY, "identityhistory")
    end
end
