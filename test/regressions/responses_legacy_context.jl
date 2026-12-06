@testset "Responses continuation retains legacy assistant replies" begin
    for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int}))),
        traced in (false, true), matched in (false, true)

        @testset "$(nameof(operation)), traced=$traced, matching prefix=$matched" begin
            user = UserMessage("local question")
            reply = AIMessage("local answer")
            local_reply = traced ? PT.TracerMessage(reply) : reply
            older_history = AbstractMessage[UserMessage("server question"),
                AIMessage("server answer"; extras = Dict{Symbol, Any}(:response_id => "known"))]
            history = matched ? vcat(older_history, [user, local_reply]) :
                      AbstractMessage[user, local_reply]
            schema = PT.TestEchoOpenAIResponseSchema(;
                response = Dict{Symbol, Any}(:id => "new", :status => "completed",
                :output => [(; type = "message",
                    content = [(; type = "output_text", text = "{\"value\":1}")])]))
            result = operation(schema, "continue"; options...,
                previous_response_id = "known", conversation = history,
                no_system_message = true, return_all = true, verbose = false)

            @test schema.inputs.previous_response_id == "known"
            @test [message["content"] for message in schema.inputs.input] ==
                  ["local question", "local answer", "continue"]
            @test [message.content for message in result[1:(end - 1)]] ==
                  vcat([message.content for message in history], ["continue"])
        end
    end
end
