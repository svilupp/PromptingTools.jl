@testset "Responses sends the local conversation in role order" begin
    requests = Any[]
    intercept(_) = function (req; kwargs...)
        push!(requests, JSON3.read(req.body))
        payload = (; id = "history-fixture", status = "completed",
            output = [(; type = "message",
                content = [(; type = "output_text", text = "{\"value\":1}")])])
        HTTP.Response(200, JSON3.write(payload))
    end
    history = AbstractMessage[UserMessage("Remember {{fact}}"), AIMessage("Acknowledged")]
    messages = vcat(history, [UserMessage("Recall it")])
    expected = [(role = "user", content = "Remember blue"),
        (role = "assistant", content = "Acknowledged"),
        (role = "user", content = "Recall it")]
    HTTP.pushfirstlayer!(intercept)
    try
        for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int})))
            result = operation(OpenAIResponseSchema(), messages;
                api_key = "synthetic", fact = "blue", return_all = true,
                verbose = false, options...)
            @test [(; role = item.role, content = item.content)
                   for item in last(requests).input] == expected
            @test [msg.content for msg in result[2:4]] == getproperty.(expected, :content)
            @test history[1].content == "Remember {{fact}}"
        end
        result = aigenerate(OpenAIResponseSchema(), "New turn";
            api_key = "synthetic", previous_response_id = "previous-fixture", verbose = false)
        @test last(requests).previous_response_id == "previous-fixture"
        @test last(requests).input == "New turn"
        @test result.extras[:response_id] == "history-fixture"
    finally
        HTTP.popfirstlayer!()
    end
    rendered = render(OpenAIResponseSchema(), [UserMessage("Recall it")];
        conversation = history, no_system_message = true)
    @test [item["role"] for item in rendered.input] == ["user", "assistant", "user"]
    @test [item["content"] for item in rendered.input] ==
          ["Remember {{fact}}", "Acknowledged", "Recall it"]
end
