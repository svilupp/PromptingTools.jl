using PromptingTools: ModelSpec,
                      register_model!, MODEL_REGISTRY, MODEL_ALIASES, ModelRegistry
using PromptingTools: list_registry, list_aliases
using PromptingTools: OpenAISchema, OllamaManagedSchema, set_preferences!, get_preferences

@testset "set_preferences!" begin
    # Remember old preferences
    OLD_MODEL_CHAT = get_preferences("MODEL_CHAT")
    OLD_MODEL_EMBEDDING = get_preferences("MODEL_EMBEDDING")
    OLD_OPENAI_API_KEY = get_preferences("OPENAI_API_KEY")

    # Test Setting Allowed Preferences
    @testset "Allowed Preferences" for pref in [
        "OPENAI_API_KEY",
        "MODEL_CHAT",
        "MODEL_EMBEDDING"
    ]
        set_preferences!(pref => "test_value")
        @test get_preferences(pref) == "test_value"  # Assuming a get_preferences function exists
        @test getproperty(PromptingTools, Symbol(pref)) == "test_value"  # Check if the module-level variable is updated
    end

    # Test Attempting to Set a Disallowed Preference
    @test_throws AssertionError set_preferences!("UNKNOWN_PREF" => "value")
    @test_throws AssertionError get_preferences("UNKNOWN_PREF")

    # Test Setting Multiple Preferences at Once
    set_preferences!("OPENAI_API_KEY" => "key1", "MODEL_CHAT" => "chat1")
    @test get_preferences("OPENAI_API_KEY") == "key1"
    @test get_preferences("MODEL_CHAT") == "chat1"

    # Return back to previous state
    set_preferences!("OPENAI_API_KEY" => OLD_OPENAI_API_KEY,
        "MODEL_CHAT" => OLD_MODEL_CHAT,
        "MODEL_EMBEDDING" => OLD_MODEL_EMBEDDING)
end

@testset "ModelSpec" begin
    # Test for Correct Initialization
    spec = ModelSpec("gpt-3.5-turbo", OpenAISchema(), 0.0015, 0.002, "Description")
    @test spec.name == "gpt-3.5-turbo"
    @test spec.schema == OpenAISchema()
    @test spec.cost_of_token_prompt ≈ 0.0015
    @test spec.cost_of_token_generation ≈ 0.002
    @test spec.description == "Description"

    # Test for Default Values
    spec = ModelSpec(; name = "gpt-3")
    @test spec.schema === nothing
    @test spec.cost_of_token_prompt ≈ 0.0
    @test spec.cost_of_token_generation ≈ 0.0
    @test spec.description == ""

    # Test for Type Assertions
    @test_throws MethodError ModelSpec(123, OpenAISchema(), 0.0015, 0.002, "Description")
    @test_throws MethodError ModelSpec("gpt-3", :OpenAISchema, 0.0015, 0.002, "Description")
    @test_throws MethodError ModelSpec("gpt-3",
        "InvalidSymbol",
        0.0015,
        0.002,
        "Description")
    # Test for Correct Output Format
    spec = ModelSpec("gpt-3.5-turbo", OpenAISchema(), 0.0015, 0.002, "Description")
    buffer = IOBuffer()
    show(buffer, spec)
    output = String(take!(buffer))
    expected_output = "ModelSpec\n  name: String \"gpt-3.5-turbo\"\n  schema: OpenAISchema OpenAISchema()\n  cost_of_token_prompt: Float64 0.0015\n  cost_of_token_generation: Float64 0.002\n  description: String \"Description\"\n"
    @test output == expected_output
end

@testset "ModelRegistry" begin
    # Assuming MODEL_REGISTRY is a Dict accessible for testing
    # Test for Normal Registration
    register_model!(; name = "test-model-overwrite",
        schema = OllamaManagedSchema(),
        cost_of_token_prompt = 0.1,
        cost_of_token_generation = 0.1,
        description = "Test model")
    @test MODEL_REGISTRY["test-model-overwrite"].schema == OllamaManagedSchema()
    @test MODEL_REGISTRY["test-model-overwrite"].description == "Test model"

    # Manual registry
    new_spec = ModelSpec("gpt-new", OpenAISchema(), 0.001, 0.002, "New model description")
    MODEL_REGISTRY["gpt-new"] = new_spec
    @test MODEL_REGISTRY["gpt-new"].name == "gpt-new"

    # Test for Default Argument Usage
    register_model!(name = "test-model-defaults")
    @test MODEL_REGISTRY["test-model-defaults"].schema === nothing
    @test MODEL_REGISTRY["test-model-defaults"].description == ""

    # Test for Model Overwriting Warning
    @test_logs (:warn, "Model `test-model-overwrite` already registered! It will be overwritten.") register_model!(name = "test-model-overwrite")

    # Test for Registry Update
    original_count = length(MODEL_REGISTRY.registry)
    delete!(MODEL_REGISTRY, "new-model")
    register_model!(name = "new-model")
    @test length(MODEL_REGISTRY.registry) == original_count + 1

    # Test for Correct Alias Access
    @test MODEL_ALIASES["gpt54m"] == "gpt-5.4-mini"

    # Test for Adding New Alias
    MODEL_ALIASES["new-alias"] = "gpt-5.4-mini"
    @test MODEL_ALIASES["new-alias"] == "gpt-5.4-mini"
    @test MODEL_REGISTRY["new-alias"].name == "gpt-5.4-mini"

    # Test for Correct Model Access by Full Name
    @test MODEL_REGISTRY["gpt-5.4-mini"].name == "gpt-5.4-mini"

    # Test for Non-Existent Alias
    @test_throws KeyError MODEL_ALIASES["nonexistent"]
    @test_throws KeyError MODEL_REGISTRY["nonexistent"]
    @test get(MODEL_REGISTRY, "nonexistent", "xyz") == "xyz"

    # Show method
    buffer = IOBuffer()
    show(buffer, MODEL_REGISTRY)
    output = String(take!(buffer))

    expected_output = "ModelRegistry with $(length(MODEL_REGISTRY.registry)) models and $(length(MODEL_REGISTRY.aliases)) aliases. See `?MODEL_REGISTRY` for more information."
    @test output == expected_output

    # list functions
    @test list_registry() == sort(collect(keys(MODEL_REGISTRY.registry)))
    @test list_aliases() == MODEL_REGISTRY.aliases

    struct A <: PT.AbstractPromptSchema end
    struct B <: PT.AbstractPromptSchema end

    m = PT.ModelRegistry(
        Dict("aa" => ModelSpec(name = "aa", schema = A()),
            "aa2" => ModelSpec(name = "aa2", schema = A()),
            "bb" => ModelSpec(name = "bb", schema = B())),
        Dict("a" => "aa", "b" => "bb", "b2" => "bb")
    )

    @test keys(m) == Set(["aa2", "bb", "b", "b2", "aa", "a"])
    @test PT.model_docs(m) ==
          """
          ## A
          - `aa` - aliases: `a`
          - `aa2`

          ## B
          - `bb` - aliases: `b` and `b2`
          """ # sorted, multiple aliases, multiple schemas, multiple models for single schema
end

@testset "ModelRegistry deletion and dangling aliases" begin
    spec = ModelSpec(; name = "target")
    other = ModelSpec(; name = "other")
    registry = ModelRegistry(Dict("target" => spec, "other" => other),
        Dict("shortcut" => "target", "second" => "target", "keep" => "other"))
    @test registry["shortcut"] === spec
    @test delete!(registry, "shortcut") === registry
    @test registry["second"] === spec
    @test !haskey(registry, "shortcut")
    delete!(registry, "target")
    for key in ("target", "shortcut", "second")
        @test !haskey(registry, key)
        @test !(key in keys(registry))
        @test get(registry, key, nothing) === nothing
        @test_throws KeyError registry[key]
    end
    @test !haskey(registry.aliases, "second")
    @test registry["keep"] === other
    # The public aliases dictionary can also acquire dangling entries directly.
    registry.aliases["missing"] = "absent"
    @test !haskey(registry, "missing")
    @test !("missing" in keys(registry))
    @test get(registry, "missing", :default) === :default
    @test_throws KeyError registry["missing"]
    @test delete!(registry, "absent") === registry
    @test keys(registry) == Set(["other", "keep"])
end

@testset "Preference validation is atomic across restarts" begin
    # Use a separate environment so no developer or test-suite preferences are touched.
    mktempdir() do dir
        source = dirname(dirname(pathof(PT)))
        project = "[deps]\nPromptingTools = \"670122d1-24a8-4d70-bfce-740807c42192\"\n"
        write(joinpath(dir, "Project.toml"), project)
        load_path = join(("@", "@stdlib"), Sys.iswindows() ? ';' : ':')
        setup = "using Pkg; Pkg.offline(true); Pkg.develop(path=" * repr(source) *
                "); Pkg.instantiate()"
        run(addenv(
            `$(Base.julia_cmd()) --startup-file=no --compiled-modules=no --project=$dir -e $setup`,
            "JULIA_PKG_PRECOMPILE_AUTO" => "0", "JULIA_LOAD_PATH" => load_path))
        configure = raw"""
        using PromptingTools, Test
        const PT = PromptingTools
        @test PT.MODEL_CHAT == "gpt-6-luna"
        @test PT.MODEL_REGISTRY[PT.MODEL_CHAT].schema isa PT.OpenAIResponseSchema
        PT.set_preferences!("MODEL_CHAT" => "valid-before", "MAX_HISTORY_LENGTH" => 7,
            "OPENAI_API_KEY" => "fixture-key")
        path = joinpath(dirname(Base.active_project()), "LocalPreferences.toml")
        before_disk = read(path, String)
        before_runtime = (PT.MODEL_CHAT, PT.MAX_HISTORY_LENGTH, PT.OPENAI_API_KEY)
        for invalid in ("MODEL_CHAT" => 4, "OPENAI_API_KEY" => 4,
                "MAX_HISTORY_LENGTH" => -1, "MAX_HISTORY_LENGTH" => false,
                "MAX_HISTORY_LENGTH" => 1.5, "MODEL_ALIASES" => Dict("bad" => 4),
                "MODEL_ALIASES" => Dict(4 => "bad"),
                "PROMPT_SCHEMA" => "NoSuchSchema", "PROMPT_SCHEMA" => "String")
            @test_throws ArgumentError PT.set_preferences!("MODEL_CHAT" => "must-not-commit", invalid)
            @test read(path, String) == before_disk
            @test (PT.MODEL_CHAT, PT.MAX_HISTORY_LENGTH, PT.OPENAI_API_KEY) == before_runtime
        end
        @test_throws AssertionError PT.set_preferences!("MODEL_CHAT" => "must-not-commit",
            "UNKNOWN_PREF" => "value")
        @test read(path, String) == before_disk
        @test PT.MODEL_CHAT == "valid-before"
        """
        verify = raw"""
        using PromptingTools, Test
        const PT = PromptingTools
        @test PT.MODEL_CHAT == "valid-before"
        @test PT.MAX_HISTORY_LENGTH == 7
        @test PT.OPENAI_API_KEY == "fixture-key"
        push!(PT.CONV_HISTORY, [PT.UserMessage("previously retained")])
        PT.set_preferences!("MODEL_CHAT" => "valid-after", "MODEL_EMBEDDING" => "embedding-after",
            "MAX_HISTORY_LENGTH" => nothing, "MODEL_ALIASES" => Dict("fixture" => "gpt-4o"),
            "PROMPT_SCHEMA" => "OpenAISchema")
        @test PT.MODEL_CHAT == "valid-after"
        @test isempty(PT.CONV_HISTORY)
        @test isnothing(PT.MAX_HISTORY_LENGTH)
        """
        restart = raw"""
        using PromptingTools, Test
        @test PromptingTools.MODEL_CHAT == "valid-after"
        @test PromptingTools.MODEL_EMBEDDING == "embedding-after"
        @test isnothing(PromptingTools.MAX_HISTORY_LENGTH)
        PT = PromptingTools
        echo_schema = PT.TestEchoOpenAISchema(; response = Dict(:choices => [
            Dict(:message => Dict(:content => "answer"))]))
        PT.register_model!(; name = "historyofffixture", schema = echo_schema)
        @test (ai"first"historyofffixture).content == "answer"
        @test (ai"second"historyofffixture).content == "answer"
        @test isempty(PT.CONV_HISTORY)
        @test PromptingTools.MODEL_ALIASES["fixture"] == "gpt-4o"
        @test PromptingTools.PROMPT_SCHEMA isa PromptingTools.OpenAISchema
        """
        for script in (configure, verify, restart)
            cmd = addenv(
                `$(Base.julia_cmd()) --startup-file=no --compiled-modules=no --project=$dir -e $script`,
                "JULIA_LOAD_PATH" => load_path)
            @test success(run(ignorestatus(cmd)))
        end
    end
end

@testset "Provider aliases resolve to current registered models" begin
    for (alias, model, schema) in (
        ("gpta", "gpt-6.3-astra", PT.OpenAIResponseSchema),
        ("gpt", "gpt-6.2-sol", PT.OpenAIResponseSchema),
        ("gptt", "gpt-6.1-terra", PT.OpenAIResponseSchema),
        ("claudef", "claude-fable-5-2", PT.AnthropicSchema),
        ("claudeh", "claude-haiku-5-5", PT.AnthropicSchema),
        ("gemp", "gemini-4-carbon", PT.GoogleOpenAISchema),
        ("gem4n", "gemini-4-neon", PT.GoogleOpenAISchema),
        ("gemini", "gemini-4-hydrogen", PT.GoogleOpenAISchema))
        spec = PT.MODEL_REGISTRY[alias]
        @test spec.name == model
        @test spec.schema isa schema
    end
    for retired in ("gpt-3.5-turbo", "gpt-5-mini", "dall-e-3", "claude-3-7-sonnet-latest",
        "gemini-1.5-pro-latest", "gemini-2.0-flash", "gemini-3.7-flash")
        @test !haskey(PT.MODEL_REGISTRY, retired)
    end
end
