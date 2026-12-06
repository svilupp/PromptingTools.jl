@testset "Classification rejects indices and labels outside the choices" begin
    for (answer, expected) in (("1", "red"), (" 2 ", "blue"), ("3", nothing),
        ("0", nothing), ("-1", nothing), ("41", nothing), ("true", nothing),
        ("unknown", nothing), ("unrecognized", nothing))
        schema = TestEchoOpenAISchema(;
            response = Dict(:choices =>
            [Dict(:message => Dict(:content => answer))]))
        result = PT.aiclassify(schema, "Classify {{choices}}";
            choices = ["red", "blue"], model = "gpt-4o", verbose = false)
        @test result.content == expected
    end
    for answer in ("true", "false")
        decoded = decode_choices(OpenAISchema(), ["true", "false"],
            AIMessage(answer); model = "gpt-4o")
        @test decoded.content == answer
    end
    message = AIMessage(; content = nothing, status = 200, tokens = (3, 1), run_id = 42)
    decoded = decode_choices(OpenAISchema(), ["red", "blue"], message; model = "gpt-4o")
    @test isnothing(decoded.content)
    @test decoded.status == message.status
    @test decoded.tokens == message.tokens
    @test decoded.run_id == message.run_id
    schema = TestEchoOpenAISchema(;
        response = Dict(:choices =>
        [Dict(:message => Dict(:content => answer)) for answer in ("2", "3")]))
    result = PT.aiclassify(schema, "Classify {{choices}}";
        choices = [("red", "warm"), ("blue", "cool")], model = "gpt-4o",
        return_all = true, verbose = false)
    @test result[end - 1].content == "blue"
    @test isnothing(result[end].content)
end
