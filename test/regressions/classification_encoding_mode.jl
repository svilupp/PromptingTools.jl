@testset "Classification decoding follows the advertised encoding mode" begin
    for labels in (["2", "1"], ["3", "1"], ["true", "false"], ["red", "blue"]),
        described in (false, true)

        choices = described ? [(label, "description $label") for label in labels] : labels
        direct = labels != ["red", "blue"]
        for index in eachindex(labels)
            text = direct ? labels[index] : string(index)
            echo = PT.TestEchoOpenAISchema(;
                response = Dict(:choices => [
                Dict(:message => Dict(:content => text))]))
            result = aiclassify(echo, "Choose {{choices}}"; choices, verbose = false)
            @test result.content == labels[index]
            prompt = last(echo.inputs)["content"]
            @test occursin(direct ? "$text for" : "$index.", prompt)
        end
        echo = PT.TestEchoOpenAISchema(;
            response = Dict(:choices => [
            Dict(:message => Dict(:content => "4"))]))
        @test isnothing(aiclassify(echo, "Choose {{choices}}"; choices, verbose = false).content)
    end
end
