using PromptingTools: AbstractChatMessage, SystemMessage, UserMessage, MetadataMessage
using PromptingTools: render
using PromptingTools: load_templates!, aitemplates, create_template, AITemplateMetadata,
                      save_conversation
using PromptingTools: TestEchoOpenAISchema

@testset "Template rendering" begin
    template = AITemplate(:JudgeIsItTrue)
    expected_output = AbstractChatMessage[
    SystemMessage("You are an impartial AI judge evaluating whether the provided statement is \"true\" or \"false\". Answer \"unknown\" if you cannot decide."),
    UserMessage("# Statement\n\n{{it}}")]
    @test expected_output == render(PT.PROMPT_SCHEMA, template)
    @test expected_output == render(template)
    @test expected_output == render(nothing, template)
end

@testset "Templates - search" begin
    # search all
    tmps = aitemplates(""; limit = typemax(Int))
    @test tmps == PT.TEMPLATE_METADATA
    @info length(tmps)
    @info length(PT.TEMPLATE_METADATA)
    # Exact search for JudgeIsItTrue
    tmps = aitemplates(:JudgeIsItTrue)
    @test length(tmps) == 1
    @test tmps[1].name == :JudgeIsItTrue
    # Search for an exact match :Task in name
    tmps1 = aitemplates(:Task)
    @test length(tmps1) == 0 # does not exist
    tmps2 = aitemplates("Task") # broader search
    @test length(tmps2) >= length(tmps1)
    # Search via regex
    tmps = aitemplates(r"IMPARTIAL AI JUDGE"i)
    @test length(tmps) >= 1
end

@testset "load_templates!" begin
    load_templates!()
    resize!(PT.TEMPLATE_PATH, 1) # reset
    dir_name = joinpath(tempdir(), "templates")
    mkpath(dir_name)
    load_templates!(dir_name)
    @test length(PT.TEMPLATE_PATH) == 2
    @test PT.TEMPLATE_PATH[2] == dir_name
    # no more changes
    load_templates!(dir_name)
    load_templates!(dir_name)
    @test length(PT.TEMPLATE_PATH) == 2
    @test PT.TEMPLATE_PATH[2] == dir_name
    # reset to normal
    resize!(PT.TEMPLATE_PATH, 1) # reset
end

@testset "create_template" begin
    tpl = create_template("You must speak like a pirate", "Say hi to {{name}}")
    @test tpl[1].content == "You must speak like a pirate"
    @test tpl[1] isa SystemMessage
    @test tpl[2].content == "Say hi to {{name}}"
    @test tpl[2].variables == [:name]
    @test tpl[2] isa UserMessage

    # kwarg constructor
    tpl = create_template(; user = "Say hi to {{chef}}")
    @test tpl[1].content == "Act as a helpful AI assistant."
    @test tpl[1] isa SystemMessage
    @test tpl[2].content == "Say hi to {{chef}}"
    @test tpl[2].variables == [:chef]
    @test tpl[2] isa UserMessage

    # use save_as
    tpl = create_template(
        "You must speak like a pirate", "Say hi to {{name}}"; load_as = :PirateGreetingX)
    @test haskey(PT.TEMPLATE_STORE, :PirateGreetingX)
    @test length(filter(x -> x.name == :PirateGreetingX, PT.TEMPLATE_METADATA)) == 1
    ## clean up
    delete!(PT.TEMPLATE_STORE, :PirateGreetingX)
    filter!(x -> x.name != :PirateGreetingX, PT.TEMPLATE_METADATA)
end

@testset "load_templates!-filtering" begin
    tpl = create_template(; system = "a", user = "b")
    mktempdir() do dir
        ## File to be visible
        fn = joinpath(dir, "x1.json")
        save_conversation(fn, tpl)

        ## File to be invisible
        fn = joinpath(dir, "._x2.json")
        save_conversation(fn, tpl)

        store = Dict{Symbol, Any}()
        PT.load_templates!(dir;
            remember_path = false, store,
            metadata_store = Vector{AITemplateMetadata}())
        @test length(store) == 1
        @test haskey(store, :x1)
    end
end

@testset "Templates - Echo aigenerate call" begin
    # E2E test for aigenerate with rendering template and filling the placeholders
    template_name = :JudgeIsItTrue
    expected_template_rendered = render(AITemplate(template_name)) |>
                                 x -> render(PT.PROMPT_SCHEMA, x; it = "Is this correct?")
    # corresponds to OpenAI API v1
    response = Dict(:choices => [Dict(:message => Dict(:content => "Hello!"))],
        :usage => Dict(:total_tokens => 3, :prompt_tokens => 2, :completion_tokens => 1))

    # AIGeneration API - use AITemplate(:)
    schema1 = TestEchoOpenAISchema(; response, status = 200)
    msg = aigenerate(schema1, AITemplate(template_name); it = "Is this correct?")
    @test schema1.inputs == expected_template_rendered

    # AIGeneration API - use template name as symbol
    schema2 = TestEchoOpenAISchema(; response, status = 200)
    msg = aigenerate(schema2, template_name; it = "Is this correct?")
    @test schema2.inputs == expected_template_rendered

    # AIClassify API - use symbol dispatch
    schema3 = TestEchoOpenAISchema(; response, status = 200)
    msg = aiclassify(schema3, template_name; it = "Is this correct?")
    @test schema3.inputs == expected_template_rendered
end

@testset "Template overrides update traced metadata" begin
    old_store = copy(PT.TEMPLATE_STORE)
    old_metadata = copy(PT.TEMPLATE_METADATA)
    try
        mktempdir() do dir
            for version in ("v1", "v2")
                folder = mkpath(joinpath(dir, version))
                PT.save_template(joinpath(folder, "OverrideVersion.json"),
                    [UserMessage("payload $version")]; version)
                load_templates!(folder; remember_path = false)
            end
            schema = TestEchoOpenAISchema(;
                response = Dict(
                :choices => [Dict(:message => Dict(:content => "reply"))]))
            traced = aigenerate(PT.TracerSchema(schema), :OverrideVersion; verbose = false)
            @test last(schema.inputs)["content"] == "payload v2"
            @test PT.meta(traced)[:template_version] == "v2"
            @test PT.meta(traced)[:template_name] == :OverrideVersion
            @test count(m -> m.name == :OverrideVersion, PT.TEMPLATE_METADATA) == 1
            @test only(aitemplates(:OverrideVersion)).user_preview == "payload v2"
            # An unrelated template and metadata survive the override.
            @test PT.TEMPLATE_STORE[:JudgeIsItTrue] == old_store[:JudgeIsItTrue]
            @test only(aitemplates(:JudgeIsItTrue)) ==
                  only(filter(m -> m.name == :JudgeIsItTrue, old_metadata))
        end
    finally
        empty!(PT.TEMPLATE_STORE)
        merge!(PT.TEMPLATE_STORE, old_store)
        empty!(PT.TEMPLATE_METADATA)
        append!(PT.TEMPLATE_METADATA, old_metadata)
    end
end

@testset "Template reload publishes only complete loads" begin
    old_paths = copy(PT.TEMPLATE_PATH)
    try
        mktempdir() do dir
            PT.save_template(joinpath(dir, "aValid.json"), [UserMessage("new")]; version = "2")
            write(joinpath(dir, "zBroken.json"), "[")
            prior = [UserMessage("known good")]
            prior_meta = PT.build_template_metadata(prior, :Prior)
            for remove in (false, true)
                store = Dict{Symbol, Any}(:Prior => prior)
                metadata_store = [prior_meta]
                @test_throws Exception load_templates!(dir; remove_templates = remove,
                    store, metadata_store)
                @test store == Dict(:Prior => prior)
                @test metadata_store == [prior_meta]
                @test PT.TEMPLATE_PATH == old_paths
            end
            rm(joinpath(dir, "zBroken.json"))
            for remove in (false, true)
                store = Dict{Symbol, Any}(:Prior => prior)
                metadata_store = [prior_meta]
                load_templates!(dir; remove_templates = remove, remember_path = false,
                    store, metadata_store)
                @test store[:aValid] == [UserMessage("new")]
                @test haskey(store, :Prior) == !remove
                @test length(metadata_store) == (remove ? 1 : 2)
                @test only(filter(m -> m.name == :aValid, metadata_store)).version == "2"
            end
            load_templates!(dir; store = Dict{Symbol, Any}(),
                metadata_store = AITemplateMetadata[])
            @test dir in PT.TEMPLATE_PATH
        end
    finally
        empty!(PT.TEMPLATE_PATH)
        append!(PT.TEMPLATE_PATH, old_paths)
    end
end
