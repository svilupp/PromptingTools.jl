# History updates are short critical sections; provider calls run outside the lock.
function _new_history_conversation(prompt, model)
    conv = aigenerate(prompt; model, return_all = true)
    lock(CONV_HISTORY_LOCK) do
        push_conversation!(CONV_HISTORY, conv, something(MAX_HISTORY_LENGTH, 0))
    end
    return last(conv)
end

function _log_history_message(msg)
    @info "AIMessage> $(msg.content)"
    return msg
end

function _history_snapshot()
    lock(CONV_HISTORY_LOCK) do
        @assert !isempty(CONV_HISTORY) "No conversation history found. Please use `ai\"\"` instead."
        base = last(CONV_HISTORY)
        return base, deepcopy(base)
    end
end

# Message == intentionally ignores run IDs; snapshot comparison must preserve them.
# Compare mutable containers by value so an unchanged deep copy remains equivalent.
function _history_snapshot_equal(a, b, seen = IdDict{Any, IdDict{Any, Nothing}}())
    a === b && return true
    typeof(a) === typeof(b) || return false
    structured = !isprimitivetype(typeof(a)) &&
                 (a isa AbstractMessage || a isa AbstractDict || a isa AbstractArray ||
                  a isa Ref || a isa Tuple || a isa NamedTuple)
    structured || return isequal(a, b)
    if structured
        peers = get!(seen, a) do
            IdDict{Any, Nothing}()
        end
        haskey(peers, b) && return true
        peers[b] = nothing
    end
    if a isa AbstractDict
        return length(a) == length(b) &&
               all(haskey(b, key) && _history_snapshot_equal(value, b[key], seen)
        for (key, value) in a)
    elseif a isa AbstractArray
        return axes(a) == axes(b) &&
               all(_history_snapshot_equal(x, y, seen) for (x, y) in zip(a, b))
    elseif a isa Ref
        return isassigned(a) == isassigned(b) &&
               (!isassigned(a) || _history_snapshot_equal(a[], b[], seen))
    elseif structured
        return all(isdefined(a, field) == isdefined(b, field) &&
                       (!isdefined(a, field) ||
                        _history_snapshot_equal(getfield(a, field), getfield(b, field), seen))
        for field in fieldnames(typeof(a)))
    end
    return isequal(a, b)
end

function _continue_history_conversation(base, snapshot, prompt, model)
    conv = aigenerate(vcat(snapshot, [UserMessage(prompt)]); model, return_all = true)
    lock(CONV_HISTORY_LOCK) do
        slot = findfirst(existing -> existing === base, CONV_HISTORY)
        if isnothing(slot) || !_history_snapshot_equal(CONV_HISTORY[slot], snapshot)
            throw(ArgumentError("Conversation changed or was evicted while this reply was pending; history was not updated."))
        end
        CONV_HISTORY[slot] = conv
    end
    return last(conv)
end

"""
    ai"user_prompt"[model_alias] -> AIMessage

The `ai""` string macro generates an AI response to a given prompt by using `aigenerate` under the hood.

See also `ai!""` if you want to reply to the provided message / continue the conversation.

## Arguments
- `user_prompt` (String): The input prompt for the AI model.
- `model_alias` (optional, any): Provide model alias of the AI model (see `MODEL_ALIASES`).

## Returns
`AIMessage` corresponding to the input prompt.

## Example
```julia
result = ai"Hello, how are you?"
# AIMessage("Hello! I'm an AI assistant, so I don't have feelings, but I'm here to help you. How can I assist you today?")
```

If you want to interpolate some variables or additional context, simply use string interpolation:
```julia
a=1
result = ai"What is `\$a+\$a`?"
# AIMessage("The sum of `1+1` is `2`.")
```

If you want to use a different model, eg, GPT-4, you can provide its alias as a flag:
```julia
result = ai"What is `1.23 * 100 + 1`?"gpt4t
# AIMessage("The answer is 124.")
```
"""
macro ai_str(user_prompt, flags...)
    model = isempty(flags) ? :MODEL_CHAT : esc(only(flags))
    prompt = Meta.parse("\"$(escape_string(user_prompt))\"")
    :(_new_history_conversation($(esc(prompt)), $model))
end

"""
    ai!"user_prompt"[model_alias] -> AIMessage

The `ai!""` string macro is used to continue a previous conversation with the AI model. 

It appends the new user prompt to the last conversation in the tracked history (in `PromptingTools.CONV_HISTORY`) and generates a response based on the entire conversation context.
If you want to see the previous conversation, you can access it via `PromptingTools.CONV_HISTORY`, which keeps at most last `PromptingTools.MAX_HISTORY_LENGTH` conversations.

## Arguments
- `user_prompt` (String): The new input prompt to be added to the existing conversation.
- `model_alias` (optional, any): Specify the model alias of the AI model to be used (see `MODEL_ALIASES`). If not provided, the default model is used.

## Returns
`AIMessage` corresponding to the new user prompt, considering the entire conversation history.

## Example
To continue a conversation:
```julia
# start conversation as normal
ai"Say hi." 

# ... wait for reply and then react to it:

# continue the conversation (notice that you can change the model, eg, to more powerful one for better answer)
ai!"What do you think about that?"gpt4t
# AIMessage("Considering our previous discussion, I think that...")
```

## Usage Notes
- This macro should be used when you want to maintain the context of an ongoing conversation (ie, the last `ai""` message).
- It automatically accesses and updates the global conversation history.
- If no conversation history is found, it raises an assertion error, suggesting to initiate a new conversation using `ai""` instead.
- If the original conversation changes or is evicted while a reply is pending, it raises `ArgumentError` and preserves the current history. The asynchronous `aai!""` macro reports this through its task.

## Important
Ensure that the conversation history is not too long to maintain relevancy and coherence in the AI's responses. The history length is managed by `MAX_HISTORY_LENGTH`.
"""
macro ai!_str(user_prompt, flags...)
    model = isempty(flags) ? :MODEL_CHAT : esc(only(flags))
    prompt = Meta.parse("\"$(escape_string(user_prompt))\"")
    quote
        let (base, snapshot) = _history_snapshot()
            _continue_history_conversation(base, snapshot, $(esc(prompt)), $model)
        end
    end
end

"""
    aai"user_prompt"[model_alias] -> AIMessage

Asynchronous version of `@ai_str` macro, which will log the result once it's ready.

See also `aai!""` if you want an asynchronous reply to the provided message / continue the conversation.    

# Example

Send asynchronous request to GPT-4, so we don't have to wait for the response:
Very practical with slow models, so you can keep working in the meantime.

```julia
m = aai"Say Hi!"gpt4; 
# ...with some delay...
# [ Info: Tokens: 29 @ Cost: \$0.0011 in 2.7 seconds
# [ Info: AIMessage> Hello! How can I assist you today?
"""
macro aai_str(user_prompt, flags...)
    model = isempty(flags) ? :MODEL_CHAT : esc(only(flags))
    prompt = Meta.parse("\"$(escape_string(user_prompt))\"")
    quote
        Threads.@spawn begin
            msg = _new_history_conversation($(esc(prompt)), $model)
            _log_history_message(msg)
        end
    end
end

macro aai!_str(user_prompt, flags...)
    model = isempty(flags) ? :MODEL_CHAT : esc(only(flags))
    prompt = Meta.parse("\"$(escape_string(user_prompt))\"")
    quote
        let (base, snapshot) = _history_snapshot()
            Threads.@spawn begin
                msg = _continue_history_conversation(base, snapshot, $(esc(prompt)), $model)
                _log_history_message(msg)
            end
        end
    end
end
