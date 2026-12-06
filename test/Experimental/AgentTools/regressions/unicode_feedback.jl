@testset "Unicode code feedback respects character budgets" begin
    for (text, limit, expected) in (
        ("aa", 512, "aa"), ("éé", 512, "éé"), ("é界😀z", 2, "é界"),
        ("é界😀z", 3, "é界😀"), ("é界😀", 3, "é界😀"), ("😀", 1, "😀"))
        code = "print($(repr(text)))"
        cb = AICode(code)
        @test isvalid(cb)
        @test cb.stdout == text
        feedback = aicodefixer_feedback(cb; max_length = limit).feedback
        @test endswith(feedback, "**Output Captured:** $expected")
        msg = PT.AIMessage("```julia\n$code\n```")
        @test aicodefixer_feedback(msg; max_length = limit).feedback == feedback
    end

    cb = AICode("print(\"é界😀\")\nerror(\"résumé\")")
    @test !isvalid(cb)
    @test cb.stdout == "é界😀"
    feedback = aicodefixer_feedback(cb).feedback
    @test endswith(feedback, "**Output Captured:**\n é界😀")
    error_detail = first(split(feedback, "\n\n**Output Captured:**"))
    @test aicodefixer_feedback(cb; max_length = length(error_detail)).feedback ==
          error_detail * "\n\n**Output Captured:**\n é界"
    @test !occursin("**Output Captured:**", aicodefixer_feedback(cb; max_length = 1).feedback)

    cb = AICode("résumé + )")
    @test !PT.isparsed(cb)
    cb.error = ErrorException("résumé")
    parse_error = string(cb.error)
    char_count = findfirst(==('é'), collect(parse_error))
    @test !isnothing(char_count)
    @test aicodefixer_feedback(cb; max_length = char_count).feedback ==
          "**Parsing Error Detected:** " * first(parse_error, char_count)
end
