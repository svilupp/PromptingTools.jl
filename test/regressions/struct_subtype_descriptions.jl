@testset "Concrete subtype descriptions reach schemas and tools" begin
    "Documented abstract family."
    abstract type DescribedRecordBase end
    "A measurement captured from a source."
    struct DescribedSubtypeRecord <: DescribedRecordBase
        value::Int
        label::Union{Nothing, String}
    end
    struct UndocumentedSubtypeRecord <: DescribedRecordBase
        value::Int
    end
    "A documented generic record."
    struct GenericSubtypeRecord{T} <: DescribedRecordBase
        value::T
    end
    description = "A measurement captured from a source.\n"
    @test extract_docstring(DescribedSubtypeRecord) == description
    @test extract_docstring(DescribedSubtypeRecord; max_description_length = 9) ==
          "A measure"
    schema = to_json_schema(DescribedSubtypeRecord)
    @test schema["description"] == description
    @test schema["properties"]["value"] == Dict("type" => "integer")
    @test schema["properties"]["label"] == Dict("type" => "string")
    @test schema["required"] == ["value"]
    tool = only(values(tool_call_signature(DescribedSubtypeRecord)))
    @test tool.description == description
    @test tool.callable === DescribedSubtypeRecord
    @test !haskey(tool.parameters, "description")
    @test tool.parameters["properties"] == schema["properties"]
    short = only(values(tool_call_signature(DescribedSubtypeRecord; max_description_length = 9)))
    @test short.description == "A measure"
    @test to_json_schema(DescribedSubtypeRecord; max_description_length = 9)["description"] ==
          "A measure"
    override = only(values(tool_call_signature(DescribedSubtypeRecord; docs = "Explicit guidance")))
    @test override.description == "Explicit guidance"
    # Concrete parameterizations are records; generic constructors are not schemas.
    @test extract_docstring(GenericSubtypeRecord) == ""
    @test extract_docstring(GenericSubtypeRecord{Int}) == "A documented generic record.\n"
    @test to_json_schema(GenericSubtypeRecord{Int})["description"] ==
          "A documented generic record.\n"
    @test extract_docstring(UndocumentedSubtypeRecord) == ""
    @test !haskey(to_json_schema(UndocumentedSubtypeRecord), "description")
    @test only(values(tool_call_signature(UndocumentedSubtypeRecord))).description ===
          nothing
    # Generic collection, primitive and scalar documentation remains excluded.
    for type in (Dict, Dict{String, Int}, Vector, Vector{Int}, Set{Int},
        Tuple{Int}, NamedTuple{(:value,), Tuple{Int}}, Int, Float64, String, BigInt, Type)
        @test extract_docstring(type) == ""
    end
    # Explicit per-field descriptions still flow through dynamic record generation.
    fields = [:value => Int, :value__description => "Measurement value"]
    dynamic = only(values(tool_call_signature(fields; max_description_length = 7)))
    @test dynamic.parameters["properties"]["value"]["description"] == "Measure"
    @test dynamic.parameters["properties"]["value"]["type"] == "integer"
    updated = to_json_schema(DescribedSubtypeRecord)
    update_field_descriptions!(updated, Dict(:value => "Measurement value"); max_description_length = 7)
    @test updated["properties"]["value"]["description"] == "Measure"
    @test updated["description"] == description
end
