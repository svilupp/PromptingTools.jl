# Stage in the destination directory so publication stays on one filesystem.
function _transcript_stage(directory; mode = 0o666)
    while true
        path = tempname(directory; cleanup = false) * ".tmp"
        io = try
            Base.Filesystem.open(path,
                Base.JL_O_WRONLY | Base.JL_O_CREAT | Base.JL_O_EXCL, mode)
        catch err
            err isa Base.IOError && err.code == Base.UV_EEXIST && continue
            rethrow()
        end
        return path, io
    end
end

function _transcript_destination(path::AbstractString; follow_symlinks::Bool)
    seen = Set{String}()
    while true
        directory, name = splitdir(path)
        # Resolve the directory before handling the leaf, so symlink/.. follows the OS.
        parent = realpath(isempty(directory) ? "." : directory)
        destination = joinpath(parent, name)
        (!follow_symlinks || !islink(destination)) && return destination
        destination in seen && throw(ArgumentError("Cyclic transcript symlink"))
        push!(seen, destination)
        path = joinpath(parent, readlink(destination))
    end
end

function _rename_transcript(staged, destination)
    # Base.rename can fall back to copying. Publication must remain atomic.
    err = ccall(:jl_fs_rename, Int32, (Cstring, Cstring), staged, destination)
    err < 0 && Base.uv_error("rename transcript", err)
    return nothing
end

function _publish_new_transcript(staged, destination; link_file = Base.Filesystem.hardlink)
    try
        # Native no-clobber publication also protects against older/noncooperating writers.
        link_file(staged, destination)
        return nothing
    catch err
        (err isa Base.IOError && err.code in
         (Base.UV_ENOSYS, Base.UV_ENOTSUP, Base.UV_EPERM)) || rethrow()
    end
    # Filesystems without linking use a cooperative reservation. Actual write,
    # mkdir and rename permission/quota errors still propagate unchanged.
    reservation = joinpath(dirname(destination), "." * basename(destination) * ".lock")
    mkdir(reservation)
    try
        (ispath(destination) || islink(destination)) &&
            throw(Base.IOError("Transcript name already exists", Base.UV_EEXIST))
        _rename_transcript(staged, destination)
    finally
        rm(reservation)
    end
    return nothing
end

function _list_transcript_attributes(path, buffer, size)
    @static if Sys.isapple()
        return ccall(:listxattr, Cssize_t,
            (Cstring, Ptr{UInt8}, Csize_t, Cint), path, buffer, size, 0)
    else
        return ccall(:listxattr, Cssize_t,
            (Cstring, Ptr{UInt8}, Csize_t), path, buffer, size)
    end
end

function _get_transcript_attribute(path, name, buffer, size)
    @static if Sys.isapple()
        return ccall(:getxattr, Cssize_t,
            (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cuint, Cint),
            path, name, buffer, size, 0, 0)
    else
        return ccall(:getxattr, Cssize_t,
            (Cstring, Cstring, Ptr{UInt8}, Csize_t), path, name, buffer, size)
    end
end

function _set_transcript_attribute(path, name, buffer, size)
    @static if Sys.isapple()
        return ccall(:setxattr, Cint,
            (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cuint, Cint),
            path, name, buffer, size, 0, 0)
    else
        return ccall(:setxattr, Cint,
            (Cstring, Cstring, Ptr{UInt8}, Csize_t, Cint), path, name, buffer, size, 0)
    end
end

function _copy_transcript_attributes(source, destination)
    @static if Sys.islinux() || Sys.isapple()
        size = _list_transcript_attributes(source, C_NULL, 0)
        # Unsupported attributes and missing read access leave nothing to copy.
        systemerror("list transcript attributes",
            size < 0 && Base.Libc.errno() ∉ (Base.Libc.ENOTSUP, Base.Libc.EACCES))
        size <= 0 && return nothing
        names = Vector{UInt8}(undef, size)
        count = _list_transcript_attributes(source, names, size)
        count < 0 && Base.Libc.errno() == Base.Libc.EACCES && return nothing
        systemerror("list transcript attributes", count < 0)
        for name in split(String(resize!(names, count)), '\0'; keepempty = false)
            Sys.islinux() && !startswith(name, "user.") && continue
            size = _get_transcript_attribute(source, name, C_NULL, 0)
            size < 0 && Base.Libc.errno() == Base.Libc.EACCES && continue
            systemerror("read transcript attribute", size < 0)
            value = Vector{UInt8}(undef, size)
            count = _get_transcript_attribute(source, name, value, size)
            count < 0 && Base.Libc.errno() == Base.Libc.EACCES && continue
            systemerror("read transcript attribute", count < 0)
            count <= size ||
                throw(ArgumentError("Transcript attribute changed while saving"))
            result = _set_transcript_attribute(destination, name, value, count)
            systemerror("copy transcript attribute", result < 0)
        end
    end
    return nothing
end

function _write_transcript_file(writer::Function, path::AbstractString;
        replace::Bool = true, open_stage = _transcript_stage,
        link_file = Base.Filesystem.hardlink)
    destination = _transcript_destination(path; follow_symlinks = replace)
    # Special files are streams; preserve their existing semantics and identity.
    if replace && ispath(destination) && !isfile(destination)
        open(writer, destination, "w")
        return path
    end
    permissions = replace && isfile(destination) ? filemode(destination) & 0o777 : nothing
    if !isnothing(permissions)
        # Check actual write access (including ACLs) without truncating the old file.
        probe = Base.Filesystem.open(destination, Base.JL_O_WRONLY)
        close(probe)
    end
    creation_mode = isnothing(permissions) ? (replace ? 0o666 : 0o600) : permissions
    staged, io = open_stage(dirname(destination); mode = creation_mode)
    try
        writer(io)
        close(io) # A close failure must happen before either publication operation.
        if !isnothing(permissions)
            chmod(staged, permissions | 0o200)
            _copy_transcript_attributes(destination, staged)
            chmod(staged, permissions)
        end
        if replace
            _rename_transcript(staged, destination)
        else
            _publish_new_transcript(staged, destination; link_file)
        end
    finally
        try
            isopen(io) && close(io)
        finally
            ispath(staged) && rm(staged; force = true)
        end
    end
    return path
end

_write_transcript_json(io::IO, value) = JSON3.write(io, value)
function _write_transcript_json(path::AbstractString, value)
    _write_transcript_file(path) do io
        JSON3.write(io, value)
    end
end

## Loading / Saving
"""
    save_template(io_or_file::Union{IO, AbstractString},
        messages::AbstractVector{<:AbstractChatMessage};
        content::AbstractString = "Template Metadata",
        description::AbstractString = "",
        version::AbstractString = "1",
        source::AbstractString = "")

Saves provided messaging template (`messages`) to `io_or_file`. Automatically adds metadata based on provided keyword arguments.
"""
function save_template(io_or_file::Union{IO, AbstractString},
        messages::AbstractVector{<:AbstractChatMessage};
        content::AbstractString = "Template Metadata",
        description::AbstractString = "",
        version::AbstractString = "1",
        source::AbstractString = "")

    # create metadata
    metadata_msg = MetadataMessage(; content, description, version, source)

    # save template to IO or file
    _write_transcript_json(io_or_file, [metadata_msg, messages...])
end
"""
    load_template(io_or_file::Union{IO, AbstractString})

Loads messaging template from `io_or_file` and returns tuple of template messages and metadata.
"""
function load_template(io_or_file::Union{IO, AbstractString})
    messages = JSON3.read(io_or_file, Vector{AbstractChatMessage})
    template, metadata = AbstractChatMessage[], MetadataMessage[]
    for i in eachindex(messages)
        msg = messages[i]
        if msg isa MetadataMessage
            push!(metadata, msg)
        else
            push!(template, msg)
        end
    end
    return template, metadata
end

## Variants without metadata:
"""
    save_conversation(io_or_file::Union{IO, AbstractString},
        messages::AbstractVector{<:AbstractMessage})

Saves provided conversation (`messages`) to `io_or_file`. If you need to add some metadata, see `save_template`.
"""
function save_conversation(io_or_file::Union{IO, AbstractString},
        messages::AbstractVector{<:AbstractMessage})
    _write_transcript_json(io_or_file, messages)
end
"""
    load_conversation(io_or_file::Union{IO, AbstractString})

Loads a conversation (`messages`) from `io_or_file`
"""
function load_conversation(io_or_file::Union{IO, AbstractString})
    messages = JSON3.read(io_or_file, Vector{AbstractMessage})
end

"""
    save_conversations(schema::AbstractPromptSchema, filename::AbstractString,
        conversations::Vector{<:AbstractVector{<:PT.AbstractMessage}})

Saves provided conversations (vector of vectors of `messages`) to `filename` rendered in the particular `schema`. 

Commonly used for finetuning models with `schema = ShareGPTSchema()`

The format is JSON Lines, where each line is a JSON object representing one provided conversation.

See also: `save_conversation`

# Examples

You must always provide a VECTOR of conversations
```julia
messages = AbstractMessage[SystemMessage("System message 1"),
    UserMessage("User message"),
    AIMessage("AI message")]
conversation = [messages] # vector of vectors

dir = tempdir()
fn = joinpath(dir, "conversations.jsonl")
save_conversations(fn, conversation)

# Content of the file (one line for each conversation)
# {"conversations":[{"value":"System message 1","from":"system"},{"value":"User message","from":"human"},{"value":"AI message","from":"gpt"}]}
```
"""
function save_conversations(schema::AbstractPromptSchema, filename::AbstractString,
        conversations::Vector{<:AbstractVector{<:AbstractMessage}})
    @assert endswith(filename, ".jsonl") "Filename must end with `.jsonl` (JSON Lines format)."
    io = IOBuffer()
    for i in eachindex(conversations)
        conv = conversations[i]
        rendered_conv = render(schema, conv)
        JSON3.write(io, rendered_conv)
        # separate each conversation by newline
        i < length(conversations) && print(io, "\n")
    end
    data = String(take!(io))
    _write_transcript_file(filename) do file
        write(file, data)
    end
    return nothing
end

# shortcut for ShareGPTSchema
function save_conversations(filename::AbstractString,
        conversations::Vector{<:AbstractVector{<:AbstractMessage}})
    save_conversations(ShareGPTSchema(), filename, conversations)
end
