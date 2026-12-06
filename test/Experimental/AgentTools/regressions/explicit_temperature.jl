struct ExplicitTemperatureSchema <: PT.AbstractOpenAISchema
    temperatures::Vector{Float64}
end
function OpenAI.create_chat(schema::ExplicitTemperatureSchema, key::AbstractString,
        model::AbstractString, conversation; temperature = -1, kwargs...)
    push!(schema.temperatures, temperature)
    length(schema.temperatures) <= 2 || error("Unexpected provider request")
    return (; status = 200,
        response = Dict(:choices =>
            [Dict(:message => Dict(:content => "answer"))]))
end

@testset "AICall preserves explicit API temperatures" begin
    for (stored, invocation, fallback, expected) in (
        ((; temperature = 0.0), (;), 0.7, [0.0, 0.0]),
        ((; temperature = 0.2), (; temperature = 0.0), 0.7, [0.0, 0.0]),
        ((; temperature = 0.0), (; temperature = 0.3), 0.7, [0.301, 0.302]),
        ((;), (; temperature = 0.0), 0.7, [0.0, 0.0]),
        ((;), (;), 0.0, [0.0, 0.0]),
        ((;), (;), 0.7, [0.701, 0.702]),
        ((; temperature = 0.25), (;), 0.9, [0.251, 0.252]))
        schema = ExplicitTemperatureSchema(Float64[])
        call = AIGenerate(schema, "question";
            config = RetryConfig(; n_samples = 2, temperature = fallback),
            api_kwargs = stored, verbose = false)
        run!(call; api_kwargs = invocation, verbose = 0)
        @test schema.temperatures ≈ expected
        @test isvalid(call)
        @test call.config.calls == 2
    end
end
