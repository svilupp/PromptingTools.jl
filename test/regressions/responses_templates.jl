@testset "Responses named templates expand before wire rendering" begin
    name = gensym(:ResponsesTemplate)
    messages = [SystemMessage("You are a {{role}}"), UserMessage("Answer {{question}}")]
    PT.TEMPLATE_STORE[name] = messages
    payload = Dict{Symbol, Any}(:id => "template-fixture", :status => "completed",
        :output => [Dict(:type => "message",
            :content => [Dict(:type => "output_text", :text => "{\"value\":1}")])])
    try
        for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int})))
            for template in (name, PT.AITemplate(name))
                schema = TestEchoOpenAIResponseSchema(; response = payload)
                result = operation(schema, template;
                    role = "fixture assistant", question = "the fixture", return_all = true,
                    verbose = false, options...)
                @test schema.inputs.input == "Answer the fixture"
                @test schema.inputs.instructions == "You are a fixture assistant"
                @test result[1].content == "You are a fixture assistant"
                @test result[2].content == "Answer the fixture"
                @test last(result) isa (operation === aigenerate ? AIMessage : DataMessage)
            end
        end
        @test messages[1].content == "You are a {{role}}"
        @test messages[2].content == "Answer {{question}}"
    finally
        delete!(PT.TEMPLATE_STORE, name)
    end
end
