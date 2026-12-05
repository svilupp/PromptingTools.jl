@testset "Vision continues canonical conversations without mutating history" begin
    schema = TestEchoOpenAISchema(;
        response = Dict(:choices =>
        [Dict(:message => Dict(:content => "fixture reply"))]))
    conversation = aigenerate(schema, "First question"; return_all = true, verbose = false)
    @test conversation isa Vector{AbstractMessage}
    push!(conversation, UserMessage("Inspect this image"))
    original = copy(conversation)
    image_url = "data:image/png;base64,AA=="
    rendered = PT.aiscan(schema, conversation; image_url,
        dry_run = true, return_all = true, verbose = false)
    @test [message["role"] for message in rendered] ==
          ["system", "user", "assistant", "user"]
    @test rendered[end]["content"][1]["text"] == "Inspect this image"
    @test rendered[end]["content"][2]["image_url"]["url"] == image_url
    result = PT.aiscan(schema, conversation; image_url, return_all = true, verbose = false)
    @test result[end - 1] isa UserMessageWithImages
    @test result[end - 1].image_url == [image_url]
    @test result[end].content == "fixture reply"
    @test conversation == original
    @test last(conversation) isa UserMessage
    @test conversation[2] isa UserMessage
    @test_throws AssertionError PT.aiscan(schema, conversation; image_url,
        attach_to_latest = false, dry_run = true, verbose = false)
    @test_throws AssertionError PT.aiscan(schema, AbstractMessage[AIMessage("No user")];
        image_url, dry_run = true, verbose = false)
    simple = PT.attach_images_to_user_message([UserMessage("Only user")]; image_url)
    @test only(simple) isa UserMessageWithImages
end
