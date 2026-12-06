anthropic_thinking_increment(n::Int) = n + 1

@testset "Anthropic tool continuations replay thinking blocks in order" begin
    call_a = (; type = "tool_use", id = "tool-a",
        name = "anthropic_thinking_increment", input = (; n = 1))
    call_b = merge(call_a, (; id = "tool-b", input = (; n = 2)))
    signed = (;
        type = "thinking", thinking = "  preserved\ntext  ", signature = "fixture==")
    redacted = (; type = "redacted_thinking", data = "redacted-fixture==")
    text = (; type = "text", text = "between calls")
    cases = (
        ([call_a, call_b], nothing),
        ([signed, call_a], nothing),
        ([redacted, call_a], nothing),
        ([signed, call_a, text, redacted, call_b], text.text)
    )

    for (blocks, visible) in cases
        provider_response = JSON3.read(JSON3.write((;
            usage = (; input_tokens = 3, output_tokens = 4),
            stop_reason = "tool_use", content = blocks)))
        schema = PT.TestEchoAnthropicSchema(; status = 200,
            response = Dict{Symbol, Any}(pairs(provider_response)))
        tools = [anthropic_thinking_increment]
        thinking = (; type = "enabled", budget_tokens = 1024)
        history = PT.aitools(schema, "compute"; tools,
            api_kwargs = (; thinking), verbose = false, return_all = true)
        requested = last(history)
        @test requested.content == visible
        calls = PT.tool_calls(requested)
        for call in calls
            call.content = PT.execute_tool(PT.tool_call_signature(anthropic_thinking_increment), call)
            push!(history, call)
        end
        buffer = IOBuffer()
        PT.save_conversation(buffer, history)
        for continuation in (history, PT.load_conversation(String(take!(buffer))))
            next_request = PT.aitools(
                schema, continuation; tools, api_kwargs = (; thinking),
                dry_run = true, return_all = true, verbose = false)
            assistant = only(filter(m -> m["role"] == "assistant", next_request.conversation))
            @test JSON3.read(JSON3.write(assistant["content"])) == provider_response.content
            results = last(next_request.conversation)["content"]
            @test [block["type"] for block in results] == fill("tool_result", length(calls))
            @test [block["tool_use_id"] for block in results] ==
                  [call.tool_call_id for call in calls]
            @test [JSON3.read(block["content"]) for block in results] ==
                  [2, 3][1:length(calls)]
        end
    end
end
