# Working with Google AI Studio

Get a Gemini API key from [Google AI Studio](https://ai.google.dev/) and set `GOOGLE_API_KEY` before importing PromptingTools.

PromptingTools provides two interfaces: the OpenAI-compatible `GoogleOpenAISchema` used by registered Gemini aliases, and the native `GoogleSchema` backed by GoogleGenAI.jl.

## OpenAI-compatible interface

```julia
using PromptingTools
const PT = PromptingTools

msg = aigenerate("Say hi!"; model="gemini")
msg.content
```

The `"gemini"` alias selects the model currently registered in `PT.MODEL_ALIASES`. Inspect the selected model and schema without making a request:

```julia
PT.MODEL_ALIASES["gemini"]
PT.MODEL_REGISTRY["gemini"].schema # GoogleOpenAISchema()
```

The string macro uses the same registered alias:

```julia
ai"Say hi!"gemini
```

## Native GoogleGenAI interface

Install and import GoogleGenAI to activate the native interface:

```julia
using Pkg
Pkg.add("GoogleGenAI")
using GoogleGenAI

schema = PT.GoogleSchema()
msg = aigenerate(schema, "Say hi!"; model="gemini")
```

The explicit schema selects the native interface while `model="gemini"` still resolves the registered model alias. The native interface currently implements `aigenerate`; the OpenAI-compatible interface supports additional functions listed in [Coverage of Model Providers](@ref "Coverage of Model Providers").

## System instructions and conversation history

The native renderer sends the initial system message separately as `system_instruction`. It keeps user and assistant turns in `conversation`; consecutive user messages are merged into one user turn.

```julia
conversation = [
    PT.SystemMessage("Answer briefly in the style of Yoda."),
    PT.UserMessage("How can I learn Julia?")]

rendered = PT.render(schema, conversation)
rendered.system_instruction # "Answer briefly in the style of Yoda."
rendered.conversation[1][:parts][1]["text"] # "How can I learn Julia?"

msg = aigenerate(schema, conversation; model="gemini")
```

You can inspect the rendered prompt offline. Generated response text varies by model and settings.

## Generation settings and token usage

Pass native generation settings through `api_kwargs`; supported fields are forwarded to `GoogleGenAI.GenerateContentConfig`:

```julia
msg = aigenerate(schema, "Say hi!"; model="gemini",
    api_kwargs=(; temperature=0.2, max_output_tokens=128))

msg.tokens # (input_tokens, output_tokens)
msg.usage  # standardized TokenUsage
```

When the provider supplies `usage_metadata`, `msg.tokens` uses its `promptTokenCount` and `candidatesTokenCount`. `msg.usage` also records the cached input count when provided. Missing counts default to zero, and model registry rates determine the estimated cost.
