# ## Create Retry Layer
## Define the new retry mechanism as a layer for HTTP
## See documentation [here](https://juliaweb.github.io/HTTP.jl/stable/client/#Quick-Examples)
"""
    CustomRetryLayer

Custom retry layer for HTTP.jl. Once installed, it will catch all errors with status codes 429, 404, 503 and retry with exponential backoff (can be customized).

# Examples
```julia
using HTTP
using PromptingTools

# Enable the retry layer
enable_retry!()

# all subsequent requests will retry on 429 errors (rate-limiting)... There are many more options to customize.

# Let's call the API - it fails with 404 Not Found (bad model name)
msg = aigenerate("What is the meaning of life?", model = "bad-name")

# Let's catch the 404 error in retry loop to demonstrate the retry logic -- watch for custom_retry_* kwargs!
msg = aigenerate("What is the meaning of life?", model = "bad-name", http_kwargs = (; custom_retry_status_codes = [404]))

# We can temporarily disable the custom retry logic by setting custom_retry_enabled = false
msg = aigenerate("What is the meaning of life?", model = "bad-name", http_kwargs = (; custom_retry_enabled = false))

# Remove the retry layer completely
enable_retry!(false) # notice the `false` first arg!
```

Low-level enable/disable usage:
```julia
# Let's push the layer globally in all HTTP.jl requests
HTTP.pushlayer!(PromptingTools.CustomRetryLayer.custom_retry_layer, request=true) # for stream handling, we would set request=false

# We can also remove the layer completely
HTTP.poplayer!() # you should see it pop off the stack
```

The layer is generally in either `HTTP.REQUEST_LAYERS` or `HTTP.STREAM_LAYERS`, depending on whether you set `request=true` or `request=false` in the `pushlayer!` call.
There is much more to customize, eg, `custom_retry_max_retries`, `custom_retry_base_delay`, `custom_retry_status_codes`).

You can also configure the default behavior of the layer with `enable_retry!` function - you must set it before the first call to `custom_retry_layer`! See the docs for `enable_retry!` for more details.
"""
module CustomRetryLayer

using HTTP, JSON3
using Dates

# Global configuration for retry defaults
"""
    CustomRetryConfig

Configuration settings for the HTTP retry layer.

Fields:
- `max_retries::Int`: Maximum number of retries before failing
- `base_delay::Float64`: Base delay in seconds for exponential backoff
- `status_codes::Vector{Int}`: HTTP status codes that trigger a retry
- `show_headers::Bool`: Whether to show headers in warning messages
"""
@kwdef mutable struct CustomRetryConfig
    max_retries::Int = 5
    base_delay::Float64 = 2.0
    status_codes::Vector{Int} = [429]
    show_headers::Bool = true
end

# Global configuration instance
const RETRY_CONFIG = CustomRetryConfig()

# Global state to track rate limiting
mutable struct RateLimitState
    paused_until::Union{DateTime, Nothing}
    mutex::ReentrantLock
end

# Initialize the global state
const RATE_LIMIT_STATE = RateLimitState(nothing, ReentrantLock())

"""
    is_paused()

Check if requests should be paused due to rate limiting.
Returns a tuple (is_paused, seconds_remaining) where:
- is_paused: Boolean indicating if requests should be paused
- seconds_remaining: How many seconds to wait if paused
"""
function is_paused()::Tuple{Bool, Float64}
    lock(RATE_LIMIT_STATE.mutex) do
        if isnothing(RATE_LIMIT_STATE.paused_until)
            return false, 0.0
        end

        now_time = now()
        if now_time < RATE_LIMIT_STATE.paused_until
            seconds_remaining = float(Dates.value(RATE_LIMIT_STATE.paused_until -
                                                  now_time)) / 1000.0
            return true, seconds_remaining
        else
            # Reset the pause state since we're past the pause time
            RATE_LIMIT_STATE.paused_until = nothing
            return false, 0.0
        end
    end
end

"""
    pause_requests(seconds::Float64)

Pause all requests for the specified number of seconds.
"""
function pause_requests(seconds::Float64)
    lock(RATE_LIMIT_STATE.mutex) do
        pause_until = now() + Dates.Millisecond(round(Int, seconds * 1000))

        # Only update if the new pause time is later than any existing pause
        if isnothing(RATE_LIMIT_STATE.paused_until) ||
           pause_until > RATE_LIMIT_STATE.paused_until
            RATE_LIMIT_STATE.paused_until = pause_until
            @info "All requests paused until $(RATE_LIMIT_STATE.paused_until) ($(round(seconds, digits=2))s)"
        end
    end
end

"""
    parse_time_string(time_str::AbstractString)

Parses a time string like "1s", "6m0s", "1m30s", "500ms", or "1m30s500ms" into seconds.
Returns the time in seconds as a Float64, or `nothing` if parsing fails.
"""
function parse_time_string(time_str::AbstractString)::Union{Float64, Nothing}
    total_seconds = 0.0
    remaining = time_str

    # Match milliseconds first (to avoid confusion with minutes)
    ms_match = match(r"(\d+(\.\d+)?)ms", remaining)
    if !isnothing(ms_match)
        milliseconds = parse(Float64, ms_match.captures[1])
        total_seconds += milliseconds / 1000.0
        remaining = replace(remaining, ms_match.match => "")
    end

    # Match minutes (now safe since we've already handled milliseconds)
    m_match = match(r"(\d+)m(?!s)", remaining)
    if !isnothing(m_match)
        minutes = parse(Float64, m_match.captures[1])
        total_seconds += minutes * 60
        remaining = replace(remaining, m_match.match => "")
    end

    # Match seconds
    s_match = match(r"(\d+(\.\d+)?)s(?!ms)", remaining)
    if !isnothing(s_match)
        seconds = parse(Float64, s_match.captures[1])
        total_seconds += seconds
        remaining = replace(remaining, s_match.match => "")
    end

    # Check if we found any time components
    if ms_match === nothing && m_match === nothing && s_match === nothing
        return nothing  # No valid time components found, return nothing
    else
        return isempty(strip(remaining)) ? total_seconds : nothing
    end
end

# RFC 9110 section 5.6.7 requires recipients to accept all three HTTP date formats.
function _retry_deadline(value, now_utc)
    if endswith(value, " GMT")
        text = chop(value; tail = 4)
        deadline = tryparse(DateTime, text, Dates.RFC1123Format)
        isnothing(deadline) || return deadline
        short = tryparse(DateTime, text, dateformat"E, dd-u-yy HH:MM:SS")
        isnothing(short) && return nothing
        deadline = short + Year(100 * div(year(now_utc) + 50, 100))
        return deadline > now_utc + Year(50) ? deadline - Year(100) : deadline
    end
    tryparse(DateTime, join(split(value), " "), dateformat"e u d HH:MM:SS yyyy")
end

"""
    extract_retry_after(headers::Dict{String, String})

Extracts the retry-after time in seconds from the headers.

It checks for the following headers in order of priority:
1. `retry-after-ms` (milliseconds)
2.  `retry-after` (seconds or an HTTP date)
3.  `X-Ratelimit-Reset` (seconds)
4.  `x-ratelimit-reset-requests` (seconds/minutes/both)
5.  `x-ratelimit-reset-tokens` (seconds/minutes/both)

Returns the retry-after time in seconds as a Float64, or `nothing` if no such header is found.
"""
function extract_retry_after(headers::AbstractDict; now_utc = now(UTC))::Union{
        Float64, Nothing}
    normalized = Dict(lowercase(k) => strip(v) for (k, v) in headers)
    max_delay = Dates.value(typemax(DateTime) - now_utc) / 1000
    for (header, scale) in (("retry-after-ms", 0.001), ("retry-after", 1.0),
        ("x-ratelimit-reset", 1.0))
        haskey(normalized, header) || continue
        value = normalized[header]
        seconds = tryparse(Float64, value)
        if !isnothing(seconds) && 0 <= seconds * scale < max_delay
            return seconds * scale
        elseif header == "retry-after"
            deadline = _retry_deadline(value, now_utc)
            isnothing(deadline) || return max(0.0, Dates.value(deadline - now_utc) / 1000)
        end
    end

    reset_times = Float64[]
    for header in ("x-ratelimit-reset-requests", "x-ratelimit-reset-tokens")
        haskey(normalized, header) || continue
        value = normalized[header]
        seconds = tryparse(Float64, value)
        isnothing(seconds) && (seconds = parse_time_string(value))
        if !isnothing(seconds) && 0 <= seconds < max_delay
            push!(reset_times, seconds)
        end
    end
    isempty(reset_times) ? nothing : minimum(reset_times)
end

"""
    custom_retry_layer(
        handler;
        custom_retry_enabled::Bool = true,
        custom_retry_max_retries::Int = RETRY_CONFIG.max_retries,
        custom_retry_base_delay::Float64 = RETRY_CONFIG.base_delay,
        custom_retry_status_codes = RETRY_CONFIG.status_codes,
        custom_retry_show_headers::Bool = RETRY_CONFIG.show_headers
)

HTTP-layer that retries requests with exponential backoff or with a delay specified in the headers.
It uses the global configuration by default but can be overridden on a per-call basis.

# Examples
```julia
using HTTP
using PromptingTools    

# Let's push the layer globally in all HTTP.jl requests
HTTP.pushlayer!(PromptingTools.CustomRetryLayer.custom_retry_layer, request=true)

# All calls should have retry set for 429 errors
msg = aigenerate("What is the meaning of life?")

# Override settings for a specific call
msg = aigenerate("What is the meaning of life?", 
    http_kwargs = (; custom_retry_status_codes = [429, 503], custom_retry_max_retries = 3))
```
"""
function custom_retry_layer(
        handler;
        custom_retry_enabled::Bool = true,
        custom_retry_max_retries::Int = RETRY_CONFIG.max_retries,
        custom_retry_base_delay::Float64 = RETRY_CONFIG.base_delay,
        custom_retry_status_codes = RETRY_CONFIG.status_codes,
        custom_retry_show_headers::Bool = RETRY_CONFIG.show_headers
)
    defaults = (; custom_retry_enabled, custom_retry_max_retries, custom_retry_base_delay,
        custom_retry_status_codes, custom_retry_show_headers)
    return function (req; custom_retry_enabled::Bool = defaults.custom_retry_enabled,
            custom_retry_max_retries::Int = defaults.custom_retry_max_retries,
            custom_retry_base_delay::Real = defaults.custom_retry_base_delay,
            custom_retry_status_codes = defaults.custom_retry_status_codes,
            custom_retry_show_headers::Bool = defaults.custom_retry_show_headers, kw...)
        # If retries are disabled, just pass through to the handler
        if !custom_retry_enabled
            return handler(req; kw...)
        end

        num_retries = 0
        while true
            # Another request can extend the deadline while this task sleeps.
            while true
                paused, wait_time = is_paused()
                paused || break
                @info "Request paused due to rate limiting. Waiting $(round(wait_time, digits=2)) seconds."
                sleep(wait_time)
            end
            try
                resp = handler(req; kw...)
                return resp  # Success! Return the response
            catch e
                if e isa HTTP.Exceptions.StatusError
                    status_code = e.status
                    if status_code in custom_retry_status_codes
                        num_retries += 1
                        if num_retries > custom_retry_max_retries
                            @error "Max retries reached. Failing the request."
                            rethrow(e)  # Re-throw the exception
                        end

                        ## Custom behavior
                        if status_code == 429
                            # Try to extract the delay from the headers
                            retry_after = extract_retry_after(Dict(string(k) => string(v)
                            for (k, v) in e.response.headers))
                            if !isnothing(retry_after)
                                delay = retry_after
                                @warn """
                                    Rate limit hit (429). Pausing all requests for $(round(delay, digits=2)) seconds (attempt $num_retries/$custom_retry_max_retries) from headers.
                                    $(custom_retry_show_headers ? """
                                    Headers:
                                    $(join(["$k: $v" for (k,v) in e.response.headers], "\n    "))
                                    """ : "")
                                    """
                                # Pause all requests
                                pause_requests(delay)
                            else
                                # Exponential backoff for rate limiting
                                delay = custom_retry_base_delay * (2^(num_retries - 1)) +
                                        rand()
                                @warn """Rate limit hit (429). Pausing all requests for $(round(delay, digits=2)) seconds (attempt $num_retries/$custom_retry_max_retries) with exponential backoff.
                                $(custom_retry_show_headers ? """
                                Headers:
                                $(join(["$k: $v" for (k,v) in e.response.headers], "\n    "))
                                """ : "")
                                """
                                # Pause all requests
                                pause_requests(delay)
                            end
                        else
                            delay = custom_retry_base_delay * (2^(num_retries - 1)) + rand()
                            @warn """Status code $(status_code). Retrying in $(round(delay, digits=2)) seconds (attempt $num_retries/$custom_retry_max_retries).
                            $(custom_retry_show_headers ? """
                            Headers:
                            $(join(["$k: $v" for (k,v) in e.response.headers], "\n    "))
                            """ : "")
                            """
                            sleep(delay)
                        end
                    else
                        # Not a 429 or 404, re-throw the exception
                        rethrow(e)
                    end
                else
                    # Not an HTTP error, re-throw the exception
                    rethrow(e)
                end
            end
        end
        # pass the request along to the next layer by calling `cache_layer` arg `handler`
        # also pass along the trailing keyword args `kw...`
        return handler(req; kw...)
    end
end

"""
    enable_retry!(enable::Bool = true; request::Bool = true, kwargs...)

Enable or disable the custom retry layer for HTTP requests and configure its default behavior.
This overrides the kwargs in the `custom_retry_layer` function, so it MUST BE SET BEFORE the first call to `custom_retry_layer`!

Configuration hierarchy (from lowest to highest priority):
- Default values in `RETRY_CONFIG`
- `enable_retry!` function arguments -- work only before the first call to `custom_retry_layer`
- `custom_retry_layer` function arguments -- passed as `http_kwargs = (; custom_retry_*...)`, works for any call

# Arguments
- `enable::Bool = true`: Whether to enable (true) or disable (false) the retry layer
- `request::Bool = true`: Whether to install in request layers (true) or stream layers (false)

# Keyword Arguments
- `max_retries::Int = 5`: Maximum number of retry attempts before failing
- `base_delay::Float64 = 2.0`: Base delay in seconds for exponential backoff
- `status_codes::Vector{Int} = [429]`: HTTP status codes that should trigger a retry
- `show_headers::Bool = true`: Whether to show response headers in warning messages

# Examples
```julia
using HTTP
using PromptingTools

# Enable with default settings
enable_retry!()

# Enable with custom settings
enable_retry!(; max_retries=3, status_codes=[429, 503])

# Disable the retry layer
enable_retry!(false)
```
"""
function enable_retry!(enable::Bool = true;
        request::Bool = true,
        max_retries::Int = RETRY_CONFIG.max_retries,
        base_delay::Float64 = RETRY_CONFIG.base_delay,
        status_codes = RETRY_CONFIG.status_codes,
        show_headers::Bool = RETRY_CONFIG.show_headers)
    global RETRY_CONFIG
    # Update the global configuration
    RETRY_CONFIG.max_retries = max_retries
    RETRY_CONFIG.base_delay = base_delay
    RETRY_CONFIG.status_codes = status_codes
    RETRY_CONFIG.show_headers = show_headers

    # Get the appropriate layer stack based on request parameter
    layer_stack = request ? HTTP.REQUEST_LAYERS : HTTP.STREAM_LAYERS
    layer_pos = findfirst(layer -> layer == custom_retry_layer, layer_stack)

    if enable && isnothing(layer_pos)
        HTTP.pushlayer!(custom_retry_layer, request = request)
        @info "Retry layer enabled with max_retries=$(max_retries), base_delay=$(base_delay), status_codes=$(status_codes)"
    elseif enable
        @info "Retry layer already in position $layer_pos of the $(request ? "request" : "stream") layer stack"
    elseif !enable && !isnothing(layer_pos)
        deleteat!(layer_stack, layer_pos)
        @info "Retry layer disabled and removed from the $(request ? "request" : "stream") layer stack"
    else
        @warn "Custom retry layer not found in the $(request ? "request" : "stream") layer stack"
    end
end

# Create a new client with the retry layer added
HTTP.@client [custom_retry_layer]

end # module
