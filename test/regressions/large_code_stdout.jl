@testset "Code evaluation drains stdout before completion" begin
    original_stdout = stdout
    # Warm code construction before starting the timeout cases.
    @test AICode("print(\"warm\")").stdout == "warm"
    output = repeat("0123456789", 20_000)
    matches_output(cb) = cb.stdout == output
    code = "print(repeat(\"0123456789\", 20_000))"

    cb = AICode(code * "\nlength(\"done\")"; execution_timeout = 3, safe_eval = false)
    @test isvalid(cb)
    @test isnothing(cb.error)
    @test cb.output == 4
    @test matches_output(cb)
    @test stdout === original_stdout

    cb = AICode(code * "\nerror(\"after output\")"; execution_timeout = 3)
    @test !isvalid(cb)
    @test cb.error == ErrorException("after output")
    @test cb.error_lines == [2]
    @test matches_output(cb)
    @test stdout === original_stdout

    cb = AICode(code * "\nsleep(30)"; execution_timeout = 2)
    @test !isvalid(cb)
    @test cb.error isa InterruptException
    @test matches_output(cb)
    @test stdout === original_stdout

    cb = AICode("println(\"after timeout\")"; execution_timeout = 3)
    @test isvalid(cb)
    @test cb.stdout == "after timeout\n"
    @test stdout === original_stdout
end
