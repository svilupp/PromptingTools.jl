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

@testset "Registered template reload preserves the public lifecycle" begin
    old_store = copy(PT.TEMPLATE_STORE)
    old_metadata = copy(PT.TEMPLATE_METADATA)
    old_paths = copy(PT.TEMPLATE_PATH)
    try
        mktempdir() do dir
            first_dir = mkpath(joinpath(dir, "first"))
            last_dir = mkpath(joinpath(dir, "last"))
            first_file = joinpath(first_dir, "ReloadLifecycleA.json")
            last_file = joinpath(last_dir, "ReloadLifecycleB.json")
            PT.save_template(first_file, [UserMessage("disk A1 {{name}}")]; version = "a1")
            PT.save_template(last_file, [UserMessage("disk B1")]; version = "b1")
            load_templates!(first_dir)
            load_templates!(last_dir)
            @test PT.TEMPLATE_PATH[(end - 1):end] == [first_dir, last_dir]

            # A failed disk refresh must preserve an unsaved, usable override too.
            in_memory = @test_logs (
                :warn, "Template ReloadLifecycleA already exists, overwriting!") create_template(
                "in-memory system", "in-memory {{name}}"; load_as = :ReloadLifecycleA)
            @test render(AITemplate(:ReloadLifecycleA)) == in_memory
            @test only(aitemplates(:ReloadLifecycleA)).version == "-"
            before_store = copy(PT.TEMPLATE_STORE)
            before_metadata = copy(PT.TEMPLATE_METADATA)
            before_paths = copy(PT.TEMPLATE_PATH)
            PT.save_template(first_file, [UserMessage("disk A2 {{name}}")]; version = "a2")
            write(last_file, "[")
            @test_throws ArgumentError load_templates!()
            @test PT.TEMPLATE_STORE == before_store
            @test PT.TEMPLATE_METADATA == before_metadata
            @test PT.TEMPLATE_PATH == before_paths

            schema = TestEchoOpenAISchema(;
                response = Dict(:choices => [Dict(:message => Dict(:content => "reply"))]))
            reply = aigenerate(PT.TracerSchema(schema), :ReloadLifecycleA;
                name = "Ada", verbose = false)
            @test last(schema.inputs)["content"] == "in-memory Ada"
            @test PT.meta(reply)[:template_version] == "-"

            # The documented no-argument reload publishes all remembered paths together.
            PT.save_template(last_file, [UserMessage("disk B2")]; version = "b2")
            @test load_templates!() === nothing
            @test render(AITemplate(:ReloadLifecycleA)) == [UserMessage("disk A2 {{name}}")]
            @test render(AITemplate(:ReloadLifecycleB)) == [UserMessage("disk B2")]
            @test only(aitemplates(:ReloadLifecycleA)).version == "a2"
            @test only(aitemplates(:ReloadLifecycleB)).version == "b2"
            reply = aigenerate(PT.TracerSchema(schema), :ReloadLifecycleA;
                name = "Ada", verbose = false)
            @test last(schema.inputs)["content"] == "disk A2 Ada"
            @test PT.meta(reply)[:template_version] == "a2"

            # Deleted files and explicit clears invalidate both lookup and discovery.
            rm(last_file)
            load_templates!()
            @test isempty(aitemplates(:ReloadLifecycleB))
            @test_throws ErrorException("Template ReloadLifecycleB not found in TEMPLATE_STORE") render(
                AITemplate(:ReloadLifecycleB))
            @test PT.remove_templates!() === nothing
            @test isempty(PT.TEMPLATE_STORE)
            @test isempty(PT.TEMPLATE_METADATA)
            @test PT.TEMPLATE_PATH == before_paths
            @test_throws ErrorException("Template ReloadLifecycleA not found in TEMPLATE_STORE") render(
                AITemplate(:ReloadLifecycleA))
            load_templates!()
            @test render(AITemplate(:ReloadLifecycleA)) == [UserMessage("disk A2 {{name}}")]
            @test only(aitemplates(:ReloadLifecycleA)).version == "a2"
        end
    finally
        empty!(PT.TEMPLATE_STORE)
        merge!(PT.TEMPLATE_STORE, old_store)
        empty!(PT.TEMPLATE_METADATA)
        append!(PT.TEMPLATE_METADATA, old_metadata)
        empty!(PT.TEMPLATE_PATH)
        append!(PT.TEMPLATE_PATH, old_paths)
    end
end

@testset "Concurrent template registrations retain both directories" begin
    mktempdir() do root
        left = mkpath(joinpath(root, "one"))
        right = mkpath(joinpath(root, "two"))
        PT.save_template(joinpath(left, "Left.json"), [PT.UserMessage("left")])
        PT.save_template(joinpath(right, "Right.json"), [PT.UserMessage("right")])
        for _ in 1:5
            store = Dict{Symbol, Any}()
            metadata_store = PT.AITemplateMetadata[]
            @sync begin
                @async PT.load_templates!(left; store, metadata_store, remember_path = false)
                @async PT.load_templates!(right; store, metadata_store, remember_path = false)
            end
            @test Set(keys(store)) == Set([:Left, :Right])
            @test only(PT.aitemplates(:Left; metadata_store)).user_preview == "left"
            @test only(PT.aitemplates(:Right; metadata_store)).user_preview == "right"
        end
    end
end
