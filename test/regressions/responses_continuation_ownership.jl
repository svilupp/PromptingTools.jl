@testset "Responses server continuation owns only its matching local prefix" begin
    requests = Any[]
    contexts = Dict{String, Vector{Any}}()
    event_input(body) = body.input isa AbstractString ?
                        Any[(; role = "user", content = body.input)] : Any[body.input...]
    server = HTTP.serve!("127.0.0.1", 0; listenany = true, verbose = -1) do req
        body = JSON3.read(req.body)
        push!(requests, body)
        prefix = get(contexts, get(body, :previous_response_id, ""), Any[])
        id = "context-$(length(requests))"
        reply = (; role = "assistant", content = "{\"value\":1}")
        contexts[id] = vcat(prefix, event_input(body), [reply])
        HTTP.Response(200,
            JSON3.write((; id, status = "completed",
                output = [(; type = "message",
                    content = [(; type = "output_text", text = reply.content)])])))
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/responses"
        common = (; api_key = "synthetic", api_kwargs = (; url),
            http_kwargs = (; retry = false, retries = 0), verbose = false,
            no_system_message = true)
        history = aigenerate(OpenAIResponseSchema(), "old"; common..., return_all = true)
        id = last(history).extras[:response_id]
        snapshot = deepcopy(history)
        for (operation, options) in ((aigenerate, (;)),
            (aiextract, (; return_type = @NamedTuple{value::Int})))
            for mode in (:local, :server, :both, :suffix, :disjoint, :vector, :override)
                prior = mode == :server ? AbstractMessage[] :
                        mode == :disjoint ? AbstractMessage[UserMessage("extra context")] :
                        mode == :suffix ? vcat(history, [UserMessage("new suffix")]) :
                        history
                prompt = mode == :vector ? vcat(history, [UserMessage("new")]) : "new"
                prior = mode == :vector ? AbstractMessage[] : prior
                previous = mode == :local ? nothing : id
                api_kwargs = mode == :override ? (; url, previous_response_id = id) :
                             (; url)
                result = operation(OpenAIResponseSchema(), prompt; common..., options...,
                    api_kwargs, previous_response_id = mode == :override ? "other-id" :
                                                       previous,
                    conversation = prior, return_all = true)
                wire = event_input(last(requests))
                expected = mode == :local ? ["old", "{\"value\":1}", "new"] :
                           mode == :suffix ? ["new suffix", "new"] :
                           mode == :disjoint ? ["extra context", "new"] : ["new"]
                @test [m.content for m in wire] == expected
                effective = contexts[last(result).extras[:response_id]]
                @test count(m -> m.content == "old", effective) == 1
                @test history == snapshot
                @test [m.content for m in result[1:(end - 1)]] ==
                      [m.content
                       for m in vcat(prior, prompt isa String ? [UserMessage(prompt)] :
                                            prompt)]
            end
        end
    finally
        close(server)
    end
end
