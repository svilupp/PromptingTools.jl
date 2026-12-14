# OpenAI Responses API implementation
#
# This file implements support for OpenAI's `/responses` endpoint, which is used by
# models like gpt-5.1-codex that don't support the standard chat completions API.

const _RESPONSES_CALLBACK_LOCK = ReentrantLock()
const _RESPONSES_ACTIVE_CALLBACKS = IdDict{Any, Nothing}()

# Callback chunks accumulate across calls; response reconstruction is per request.
function _responses_stream_response(
        schema, streamcallback, url, headers, input; http_kwargs...)
    if streamcallback isa Union{IO, Channel}
        streamcallback = StreamCallback(; out = streamcallback)
    end
    lock(_RESPONSES_CALLBACK_LOCK) do
        haskey(_RESPONSES_ACTIVE_CALLBACKS, streamcallback) &&
            throw(ArgumentError("Responses stream callback is already in use by another request"))
        _RESPONSES_ACTIVE_CALLBACKS[streamcallback] = nothing
    end
    try
        callback, _ = configure_callback!(streamcallback, schema)
        chunk_start = length(callback.chunks) + 1
        resp = streamed_request!(callback, url, headers, input; http_kwargs...)

        flavor = callback.flavor
        response_body = if flavor isa OpenAIResponsesStream
            current_chunks = convert(Vector{StreamChunk}, callback.chunks[chunk_start:end])
            current_callback = StreamCallback(; flavor, chunks = current_chunks)
            body = build_response_body(flavor, current_callback)
            # StreamCallbacks 0.7 reconstructs only the completed envelope. Preserve
            # incomplete/failed metadata too, while retaining reconstructed deltas.
            for chunk in Iterators.reverse(current_chunks)
                if chunk.event in (Symbol("response.completed"),
                    Symbol("response.incomplete"), Symbol("response.failed")) &&
                   !isnothing(chunk.json)
                    terminal = get(chunk.json, :response, nothing)
                    isnothing(terminal) && continue
                    terminal = copy(terminal)
                    if isempty(get(terminal, :output, [])) && !isnothing(body)
                        terminal[:output] = get(body, :output, [])
                    end
                    body = terminal
                    break
                end
            end
            body
        else
            build_response_body(flavor, callback)
        end
        return OpenAI.OpenAIResponse(resp.status, response_body)
    finally
        lock(_RESPONSES_CALLBACK_LOCK) do
            delete!(_RESPONSES_ACTIVE_CALLBACKS, streamcallback)
        end
    end
end

# Test implementation for create_response - echoes back configured response
function create_response(schema::TestEchoOpenAIResponseSchema, api_key::AbstractString,
        model::AbstractString,
        input;
        instructions::Union{Nothing, AbstractString} = nothing,
        kwargs...)
    schema.model_id = model
    schema.inputs = (; input, instructions, kwargs...)
    return OpenAI.OpenAIResponse(Int16(schema.status), schema.response)
end

"""
    create_response(schema::AbstractOpenAIResponseSchema, api_key::AbstractString,
                   model::AbstractString,
                   input;
                   instructions::Union{Nothing, AbstractString} = nothing,
                   previous_response_id::Union{Nothing, AbstractString} = nothing,
                   http_kwargs::NamedTuple = NamedTuple(),
                   streamcallback::Any = nothing,
                   tools::Vector{<:Any} = [],
                   api_kwargs::NamedTuple = NamedTuple(),
                   kwargs...)

Creates a response using the OpenAI Responses API with streaming support.

# Arguments
- `schema::AbstractOpenAIResponseSchema`: The response schema to use
- `api_key::AbstractString`: The API key to use for the OpenAI API
- `model::AbstractString`: The model to use for generating the response
- `input`: The input for the model, can be a string or structured input
- `instructions::Union{Nothing, AbstractString}`: System instructions for the model
- `previous_response_id::Union{Nothing, AbstractString}`: The ID of a previous response to continue the conversation
- `http_kwargs::NamedTuple`: Additional keyword arguments for the HTTP request
- `streamcallback::Any`: Callback for streaming responses. Its chunks accumulate across
  sequential requests. Concurrent Responses requests must use separate callbacks.
- `tools::Vector{<:Any}`: Tools for the model to use
- `api_kwargs::NamedTuple`: Additional API-specific keyword arguments:
  - `reasoning`: Dict controlling reasoning (e.g., `Dict("effort" => "low")` or `Dict("summary" => "detailed")`)
  - `text`: Dict controlling text output (e.g., `Dict("format" => Dict("type" => "json_schema", ...))`)
- `kwargs...`: Additional keyword arguments for the API call

# Returns
- `response`: The response from the OpenAI API
"""
function create_response(schema::AbstractOpenAIResponseSchema, api_key::AbstractString,
        model::AbstractString,
        input;
        instructions::Union{Nothing, AbstractString} = nothing,
        previous_response_id::Union{Nothing, AbstractString} = nothing,
        http_kwargs::NamedTuple = NamedTuple(),
        streamcallback::Any = nothing,
        tools::Vector{<:Any} = [],
        api_kwargs::NamedTuple = NamedTuple(),
        kwargs...)
    if model == "gpt-6-luna"
        if haskey(api_kwargs, :max_tokens)
            max_output_tokens = get(api_kwargs, :max_output_tokens, api_kwargs.max_tokens)
            api_kwargs = merge(Base.structdiff(api_kwargs, (; max_tokens = nothing)),
                (; max_output_tokens))
        end
        if !haskey(api_kwargs, :reasoning) &&
           (haskey(api_kwargs, :temperature) || haskey(api_kwargs, :top_p))
            api_kwargs = merge(api_kwargs, (; reasoning = (; effort = "none")))
        end
    end
    # Build the request body
    body = Dict{String, Any}(
        "model" => model,
        "input" => input
    )

    # Add optional parameters
    !isnothing(instructions) && (body["instructions"] = instructions)
    !isnothing(previous_response_id) &&
        (body["previous_response_id"] = previous_response_id)
    !isempty(tools) && (body["tools"] = tools)

    # Add streaming if callback provided
    if !isnothing(streamcallback)
        body["stream"] = true
    end

    # Add all parameters from api_kwargs (except url which is used for testing)
    # Supports: reasoning, text, temperature, max_output_tokens, etc.
    for (key, value) in pairs(api_kwargs)
        key == :url && continue  # url is used for testing, not sent to API
        body[string(key)] = value
    end

    # Make the API request (url can be overridden via api_kwargs for testing)
    url = get(api_kwargs, :url, OpenAI.build_url(OpenAI.DEFAULT_PROVIDER, "responses"))
    headers = OpenAI.auth_header(OpenAI.DEFAULT_PROVIDER, api_key)

    if !isnothing(streamcallback)
        # Convert body dict to IOBuffer for streaming (streamed_request! expects IOBuffer)
        input = IOBuffer()
        JSON3.write(input, body)
        seekstart(input)

        return _responses_stream_response(
            schema, streamcallback, url, headers, input; http_kwargs...)
    else
        # Convert the body to JSON for non-streaming
        json_body = JSON3.write(body)

        # Make the request
        r = HTTP.request("POST", url, headers, json_body; http_kwargs...)
        return OpenAI.OpenAIResponse(r.status, JSON3.read(r.body))
    end
end

"""
    render(schema::AbstractOpenAIResponseSchema, messages::Vector{<:AbstractMessage};
           conversation::AbstractVector{<:AbstractMessage} = AbstractMessage[],
           no_system_message::Bool = false,
           image_detail::AbstractString = "auto",
           kwargs...)

Render messages for the OpenAI Responses API. Returns a NamedTuple with `input` and `instructions`
fields suitable for the `/responses` endpoint.

The Responses API expects:
- `input`: A single user string or a role-ordered array of user and assistant messages
- `instructions`: System-level instructions (from SystemMessage, optional)

# Arguments
- `schema::AbstractOpenAIResponseSchema`: The response schema
- `messages::Vector{<:AbstractMessage}`: Messages to render
- `conversation`: Previous conversation history, included before the new messages
- `no_system_message`: If true, don't add default system message
- `kwargs...`: Placeholder replacements for templates

# Returns
- A NamedTuple containing rendered `input` and optional system `instructions`
"""
function render(schema::AbstractOpenAIResponseSchema,
        messages::Vector{<:AbstractMessage};
        conversation::AbstractVector{<:AbstractMessage} = AbstractMessage[],
        previous_response_id::Union{Nothing, AbstractString} = nothing,
        no_system_message::Bool = false,
        image_detail::AbstractString = "auto",
        kwargs...)
    # First, use NoSchema to process placeholders and organize messages
    processed = render(NoSchema(), messages; conversation, no_system_message, kwargs...)

    # Keep local history in the same order as the visible conversation.
    system_msg = nothing
    input_messages = Dict{String, Any}[]
    has_user = false
    # A matching local reply identifies the prefix already owned by the server.
    # Unrelated local history and all items after that reply remain new input.
    server_prefix = isnothing(previous_response_id) ? nothing :
                    findlast(
        msg -> isaimessage(msg) && !isnothing(msg.extras) &&
               get(msg.extras, :response_id, nothing) == previous_response_id, processed)

    for (index, msg) in enumerate(processed)
        if issystemmessage(msg)
            system_msg = msg
        elseif isusermessage(msg) || isusermessagewithimages(msg)
            !isnothing(server_prefix) && index <= server_prefix && continue
            has_user = true
            content = if isusermessagewithimages(msg)
                parts = Dict{String, Any}[Dict("type" => "input_text", "text" => msg.content)]
                for url in msg.image_url
                    push!(parts, Dict("type" => "input_image", "image_url" => url,
                        "detail" => image_detail))
                end
                parts
            else
                msg.content
            end
            push!(input_messages, Dict("role" => "user", "content" => content))
        elseif isaimessage(msg)
            !isnothing(server_prefix) && index <= server_prefix && continue
            push!(input_messages, Dict("role" => "assistant", "content" => msg.content))
        else
            throw(ArgumentError("Unsupported Responses history message: $(typeof(msg))"))
        end
    end

    # Responses API requires at least user input
    if !has_user
        throw(ArgumentError("A UserMessage is required for the Responses API"))
    end

    input = length(input_messages) == 1 && only(input_messages)["content"] isa AbstractString ?
            only(input_messages)["content"] : input_messages
    instructions = isnothing(system_msg) ? nothing : system_msg.content

    return (; input, instructions)
end

# Render for string prompts - wrap in UserMessage and process
function render(schema::AbstractOpenAIResponseSchema, prompt::AbstractString;
        no_system_message::Bool = true, kwargs...)
    render(schema, [UserMessage(prompt)]; no_system_message, kwargs...)
end

# Render for single message
function render(schema::AbstractOpenAIResponseSchema, msg::AbstractMessage; kwargs...)
    render(schema, [msg]; kwargs...)
end

# Expand templates to messages; the operation performs the final wire render.
function render(schema::AbstractOpenAIResponseSchema, template::AITemplate; kwargs...)
    render(NoSchema(), template; kwargs...)
end

# Render for Symbol (template name)
function render(schema::AbstractOpenAIResponseSchema, template::Symbol; kwargs...)
    render(schema, AITemplate(template); kwargs...)
end

"""
    extract_response_content(response) -> (content, reasoning_content)

Extract text content and reasoning content from an OpenAI Responses API response.

Returns a tuple of (main_content::String, reasoning_content::Vector{String})
"""
function extract_response_content(response)
    content = ""
    reasoning_content = String[]

    if haskey(response, :output)
        for item in response[:output]
            item_type = get(item, :type, "")

            if item_type == "message"
                # Extract main message content
                for msg_content in get(item, :content, [])
                    if get(msg_content, :type, "") == "output_text"
                        content *= get(msg_content, :text, "") * "\n"
                    end
                end
            elseif item_type == "reasoning"
                # Extract reasoning summary from the summary array
                # OpenAI format: {"type": "reasoning", "summary": [{"type": "summary_text", "text": "..."}]}
                for summary_item in get(item, :summary, [])
                    text = get(summary_item, :text, "")
                    if !isempty(text)
                        push!(reasoning_content, text)
                    end
                end
            end
        end
        content = rstrip(content)
    end

    return content, reasoning_content
end

"""
    extract_usage(schema::AbstractOpenAIResponseSchema, resp; model_id="", elapsed=0.0) -> TokenUsage

Extract token usage from an OpenAI Responses API response into a standardized TokenUsage struct.

The Responses API uses `input_tokens`/`output_tokens` (not `prompt_tokens`/`completion_tokens`).
May include reasoning tokens for o-series models and cache tokens.

# Response structure:
- `usage.input_tokens`: Input tokens
- `usage.output_tokens`: Output tokens
- `usage.input_tokens_details.cached_tokens`: Cached input tokens
- `usage.output_tokens_details.reasoning_tokens`: Reasoning tokens (o1, o3, gpt-5 models)
"""
function extract_usage(::AbstractOpenAIResponseSchema, resp; model_id::String = "", elapsed::Float64 = 0.0)
    usage_dict = something(get(resp.response, :usage, nothing), (;))

    # Responses API uses different field names than Chat Completions API
    input_tokens = get(usage_dict, :input_tokens, 0)
    output_tokens = get(usage_dict, :output_tokens, 0)

    # Cache tokens (from input_tokens_details)
    cache_read_tokens = 0
    input_details = get(usage_dict, :input_tokens_details, Dict())
    if !isnothing(input_details) && !isempty(input_details)
        cache_read_tokens = get(input_details, :cached_tokens, 0)
    end

    # Reasoning tokens (from output_tokens_details) - for o-series models
    reasoning_tokens = 0
    output_details = get(usage_dict, :output_tokens_details, Dict())
    if !isnothing(output_details) && !isempty(output_details)
        reasoning_tokens = get(output_details, :reasoning_tokens, 0)
    end

    # Calculate cost with cache discount
    cost = call_cost_with_cache(input_tokens, output_tokens, cache_read_tokens, 0, model_id)

    TokenUsage(;
        input_tokens, output_tokens,
        cache_read_tokens,
        reasoning_tokens,
        model_id, cost, elapsed,
        extras = isempty(usage_dict) ? Dict{Symbol, Any}() :
                 Dict{Symbol, Any}(:raw_usage => usage_dict)
    )
end

"""
    aigenerate(schema::AbstractOpenAIResponseSchema, prompt::ALLOWED_PROMPT_TYPE;
               previous_response_id::Union{Nothing, AbstractString} = nothing,
               enable_websearch::Bool = false,
               model::AbstractString = MODEL_CHAT,
               verbose::Bool = true,
               api_key::AbstractString = "",
               streamcallback::Any = nothing,
               kwargs...)

Generate an AI response using the OpenAI Responses API with streaming support.
Returns an AIMessage with the response content and additional information in the extras field.

# Arguments
- `schema::AbstractOpenAIResponseSchema`: The schema to use (e.g., `OpenAIResponseSchema()`)
- `prompt`: The prompt to send to the API, can be:
  - A string (sent as user input)
  - A vector of AbstractMessages (SystemMessage becomes instructions, UserMessage becomes input)
  - An AITemplate or Symbol for template-based prompts
- `previous_response_id=nothing`: ID of a previous response to continue the conversation. A matching local reply is retained in the returned transcript but its prefix is not sent twice; unrelated local context remains new input.
- `enable_websearch=false`: Whether to enable web search capabilities
- `model`: The model to use (defaults to MODEL_CHAT)
- `verbose=true`: Whether to print verbose information
- `api_key`: The API key for OpenAI (defaults to the effective package `OPENAI_API_KEY` setting)
- `streamcallback=nothing`: Callback function for streaming responses
- `api_kwargs`: Additional API-specific keyword arguments:
  - `reasoning`: Control reasoning effort/verbosity, e.g., `Dict("effort" => "low")` or `Dict("summary" => "auto")`
    - `effort`: "low", "medium", or "high" - controls how much reasoning effort the model applies
    - `summary`: "auto", "concise", or "detailed" - controls verbosity of reasoning summary in response
  - `text`: Control text output format

# Returns
- `AIMessage`: The response from the API with extras containing:
  - `response_id`: The response ID for continuing conversations
  - `reasoning`: Full reasoning object from API
  - `reasoning_content`: Extracted reasoning summary text (Vector{String})
  - `full_response`: The complete API response

The message's `usage` field contains standardized `TokenUsage`. Raw provider token counters
are available through `response.extras[:full_response]["usage"]`.

# Notes
- Reasoning content is only available for models that support reasoning (e.g., o1, o3, o4-mini, gpt-5)
- By default, reasoning traces are encrypted and hidden from the client for safety
- The `reasoning_content` field contains the summary text, not the full reasoning trace
- Use `reasoning = Dict("summary" => "auto")` or `"detailed"` to get more verbose summaries

# Example
```julia
schema = OpenAIResponseSchema()

# Basic usage (no reasoning by default)
response = aigenerate(schema, "What is Julia?"; model="gpt-4o-mini")

# With reasoning enabled (for reasoning models like o1, o3)
response = aigenerate(schema, "Solve 2+2*3";
    model="o3-mini",
    api_kwargs = (reasoning = Dict("effort" => "medium", "summary" => "auto"),))

# Access reasoning summary
println(response.extras[:reasoning_content])
```
"""
function aigenerate(schema::AbstractOpenAIResponseSchema, prompt::ALLOWED_PROMPT_TYPE;
        previous_response_id::Union{Nothing, AbstractString} = nothing,
        enable_websearch::Bool = false,
        model::AbstractString = MODEL_CHAT,
        return_all::Bool = false,
        dry_run::Bool = false,
        verbose::Bool = true,
        api_key::AbstractString = "",
        streamcallback::Any = nothing,
        no_system_message::Bool = false,
        http_kwargs::NamedTuple = (
            retry_non_idempotent = true, retries = 3, readtimeout = 120),
        kwargs...)
    global MODEL_ALIASES
    # Resolve model alias to full model name
    model_id = get(MODEL_ALIASES, model, model)
    # Match Chat Completions: explicit credentials override package preferences.
    api_key = isempty(api_key) ? OPENAI_API_KEY : api_key

    start_time = time()

    # Process the prompt to get input and instructions using unified render
    api_kwargs = get(kwargs, :api_kwargs, NamedTuple())
    previous_response_id = get(api_kwargs, :previous_response_id, previous_response_id)
    rendered = render(schema, prompt; previous_response_id, no_system_message, kwargs...)
    if dry_run
        return finalize_outputs(prompt, rendered, nothing;
            return_all, dry_run, no_system_message, kwargs...)
    end

    # Prepare tools if web search is enabled
    tools = Any[]
    if enable_websearch
        push!(tools, Dict("type" => "web_search_preview"))
    end

    # Call the OpenAI Responses API
    api_kwargs = get(kwargs, :api_kwargs, NamedTuple())
    response = create_response(
        schema,
        api_key,
        model_id,
        rendered.input;
        instructions = rendered.instructions,
        previous_response_id = previous_response_id,
        tools = tools,
        streamcallback = streamcallback,
        http_kwargs,
        api_kwargs = api_kwargs
    )

    elapsed = time() - start_time

    # Extract content and reasoning
    content, reasoning_content = extract_response_content(response.response)
    if isempty(content)
        content = "No output content found in response"
    end

    # Extract usage using unified extraction
    usage = extract_usage(schema, response; model_id, elapsed)

    # Create extras dictionary with reasoning content
    extras = Dict{Symbol, Any}(
        :response_id => get(response.response, :id, ""),
        :reasoning => get(response.response, :reasoning, Dict()),
        :reasoning_content => reasoning_content,
        :full_response => response.response
    )

    finish_reason = get(response.response, :status, nothing)

    # Build message using unified builder
    result = build_message(AIMessage, content, usage;
        status = Int(response.status),
        finish_reason,
        extras
    )

    verbose && @info _report_stats(result, model_id)

    ## Select what to return
    output = finalize_outputs(prompt, rendered, result;
        return_all, no_system_message, kwargs...)
    return output
end

"""
    aiextract(schema::AbstractOpenAIResponseSchema, prompt::ALLOWED_PROMPT_TYPE;
              return_type::Union{Type, AbstractTool},
              model::AbstractString = MODEL_CHAT,
              api_key::AbstractString = "",
              verbose::Bool = true,
              strict::Union{Nothing, Bool} = true,
              kwargs...)

Extract structured data from text using the OpenAI Responses API with JSON schema output.

Uses the existing `tool_call_signature` and `parse_tool` utilities for schema generation and parsing.

Note: Unlike the Chat Completions API, the Responses API `text.format` only supports a single
JSON schema. For multi-type extraction (union of structs), use the Chat Completions API instead.

# Arguments
- `schema::AbstractOpenAIResponseSchema`: The schema to use
- `prompt`: The input prompt
- `return_type`: A Julia struct type or AbstractTool to extract (single type only)
- `model`: The model to use
- `api_key`: OpenAI API key
- `verbose`: Print stats
- `strict`: Whether to enforce strict JSON schema mode (default: true)
- `api_kwargs`: Additional API kwargs (e.g., `reasoning` for reasoning traces)

# Returns
- `DataMessage`: Contains the extracted data in the `content` field, with extras containing reasoning

# Example
```julia
using PromptingTools

# Define the structure to extract
struct CalendarEvent
    name::String
    date::String
    participants::Vector{String}
end

schema = OpenAIResponseSchema()
result = aiextract(schema, "Alice and Bob are going to a science fair on Friday.";
    return_type=CalendarEvent,
    model="gpt-4o")

# Access extracted data
event = result.content
println(event.name)          # "Science Fair"
println(event.participants)  # ["Alice", "Bob"]

# With reasoning enabled
result = aiextract(schema, "Solve: What is 15% of 80?";
    return_type=MathAnswer,
    model="gpt-4o",
    api_kwargs=(reasoning=Dict("effort"=>"high"),))
println(result.extras[:reasoning_content])
```
"""
function aiextract(schema::AbstractOpenAIResponseSchema, prompt::ALLOWED_PROMPT_TYPE;
        return_type::Union{Type, AbstractTool},
        previous_response_id::Union{Nothing, AbstractString} = nothing,
        model::AbstractString = MODEL_CHAT,
        return_all::Bool = false,
        dry_run::Bool = false,
        api_key::AbstractString = "",
        verbose::Bool = true,
        strict::Union{Nothing, Bool} = true,
        no_system_message::Bool = false,
        http_kwargs::NamedTuple = (
            retry_non_idempotent = true, retries = 3, readtimeout = 120),
        kwargs...)
    global MODEL_ALIASES
    # Resolve model alias to full model name
    model_id = get(MODEL_ALIASES, model, model)
    # Resolve API key
    api_key = isempty(api_key) ? OPENAI_API_KEY : api_key

    start_time = time()

    # Process the prompt
    api_kwargs = get(kwargs, :api_kwargs, NamedTuple())
    previous_response_id = get(api_kwargs, :previous_response_id, previous_response_id)
    rendered = render(schema, prompt; previous_response_id, no_system_message, kwargs...)
    if dry_run
        return finalize_outputs(prompt, rendered, nothing;
            return_all, dry_run, no_system_message, kwargs...)
    end

    # Use existing tool_call_signature utility to generate JSON schema
    # Note: Responses API text.format only supports a single schema, unlike Chat Completions tools
    tool_map = tool_call_signature(return_type; strict = strict)
    if length(tool_map) != 1
        throw(ArgumentError("Responses API aiextract only supports a single return_type. " *
                            "Got $(length(tool_map)) types. Use Chat Completions API for multi-type extraction."))
    end
    _, tool = only(tool_map)

    # Configure text output format for structured extraction
    # Responses API uses text.format instead of tools
    api_kwargs = get(kwargs, :api_kwargs, NamedTuple())

    # Build text format, preserving user's text settings (e.g., verbosity) but overriding format
    user_text = get(api_kwargs, :text, Dict())
    text_format = if user_text isa Dict
        # Merge user settings with our format (our format takes precedence)
        merge(user_text,
            Dict(
                "format" => Dict(
                "type" => "json_schema",
                "name" => tool.name,
                "schema" => tool.parameters,
                "strict" => something(tool.strict, true)
            )
            ))
    else
        Dict(
            "format" => Dict(
            "type" => "json_schema",
            "name" => tool.name,
            "schema" => tool.parameters,
            "strict" => something(tool.strict, true)
        )
        )
    end

    # Merge with existing api_kwargs, replacing text with our merged version
    merged_kwargs = (;
        [k => v for (k, v) in pairs(api_kwargs) if k != :text]..., text = text_format)

    # Call the API
    response = create_response(
        schema,
        api_key,
        model_id,
        rendered.input;
        instructions = rendered.instructions,
        previous_response_id,
        http_kwargs,
        api_kwargs = merged_kwargs
    )

    elapsed = time() - start_time

    # Extract content and reasoning
    content_str, reasoning_content = extract_response_content(response.response)

    # Parse the JSON response using existing parse_tool utility
    parsed_content = parse_tool(tool, content_str)

    # Extract usage using unified extraction
    usage = extract_usage(schema, response; model_id, elapsed)

    # Create extras with reasoning content
    extras = Dict{Symbol, Any}(
        :response_id => get(response.response, :id, ""),
        :reasoning => get(response.response, :reasoning, Dict()),
        :reasoning_content => reasoning_content,
        :raw_content => content_str,
        :full_response => response.response
    )

    # Build message using unified builder
    result = build_message(DataMessage, parsed_content, usage;
        status = Int(response.status),
        extras
    )

    verbose && @info _report_stats(result, model_id)

    ## Select what to return
    output = finalize_outputs(prompt, rendered, result;
        return_all, no_system_message, kwargs...)
    return output
end
