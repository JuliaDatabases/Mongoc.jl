
"""
`QueryFlags` correspond to the MongoDB wire protocol.
They may be bitwise or’d together.
They may modify how a query is performed in the MongoDB server.

These flags are passed as optional argument
for the aggregation function `Mongoc.aggregate`.

This data type mirrors C struct `mongoc_query_flags_t`.
See [libmongoc docs](https://mongoc.org/libmongoc/current/mongoc_query_flags_t.html)
for more information.

# Constants

`Mongoc.QUERY_FLAG_NONE`:
Specify no query flags.

`Mongoc.QUERY_FLAG_TAILABLE_CURSOR`:
Cursor will not be closed when the last data is retrieved. You can resume this cursor later.

`Mongoc.QUERY_FLAG_SLAVE_OK`:
Allow query of replica set secondaries.

`Mongoc.QUERY_FLAG_OPLOG_REPLAY`:
Used internally by MongoDB.

`Mongoc.QUERY_FLAG_NO_CURSOR_TIMEOUT`:
The server normally times out an idle cursor after an inactivity period (10 minutes).
This prevents that.

`Mongoc.QUERY_FLAG_AWAIT_DATA`:
Use with `Mongoc.MONGOC_QUERY_TAILABLE_CURSOR`. Block rather than returning no data.
After a period, time out.

`Mongoc.QUERY_FLAG_EXHAUST`:
Stream the data down full blast in multiple "reply" packets.
Faster when you are pulling down a lot of data and you know you want to retrieve it all.

`Mongoc.QUERY_FLAG_PARTIAL`:
Get partial results from mongos if some shards are down (instead of throwing an error).
"""
primitive type QueryFlags sizeof(Cint) * 8 end

"""
Adds one or more flags to the `FindAndModifyOptsBuilder`.
These flags can be *ORed* together,
as in `flags = Mongoc.FIND_AND_MODIFY_FLAG_UPSERT | Mongoc.FIND_AND_MODIFY_FLAG_RETURN_NEW`.

* `FIND_AND_MODIFY_FLAG_NONE`: Default. Doesn’t add anything to the builder.

* `FIND_AND_MODIFY_FLAG_REMOVE`: Will instruct find_and_modify to remove the matching document.

* `FIND_AND_MODIFY_FLAG_UPSERT`: Update the matching document or, if no document matches, insert the document.

* `FIND_AND_MODIFY_FLAG_RETURN_NEW`: Return the resulting document.
"""
primitive type FindAndModifyFlags sizeof(Cint) * 8 end

const QueryOrFindAndModifyFlags = Union{QueryFlags, FindAndModifyFlags}

Base.convert(::Type{T}, t::QueryOrFindAndModifyFlags) where {T<:Number} = reinterpret(Cint, t)
Base.convert(::Type{Q}, n::T) where {Q<:QueryOrFindAndModifyFlags, T<:Number} = reinterpret(Q, n)
Base.Cint(flags::QueryOrFindAndModifyFlags) = convert(Cint, flags)
Base.:(|)(flag1::T, flag2::T) where {T<:QueryOrFindAndModifyFlags} = T( Cint(flag1) | Cint(flag2) )
Base.:(&)(flag1::T, flag2::T) where {T<:QueryOrFindAndModifyFlags} = T( Cint(flag1) & Cint(flag2) )

QueryFlags(u::Cint) = convert(QueryFlags, u)
QueryFlags(i::Number) = QueryFlags(Cint(i))
Base.show(io::IO, flags::QueryFlags) = print(io, "QueryFlags($(Cint(flags)))")

FindAndModifyFlags(u::Cint) = convert(FindAndModifyFlags, u)
FindAndModifyFlags(i::Number) = FindAndModifyFlags(Cint(i))
Base.show(io::IO, flags::FindAndModifyFlags) = print(io, "FindAndModifyFlags($(Cint(flags)))")

const QUERY_FLAG_NONE              = QueryFlags(0)
const QUERY_FLAG_TAILABLE_CURSOR   = QueryFlags(1 << 1)
const QUERY_FLAG_SLAVE_OK          = QueryFlags(1 << 2)
const QUERY_FLAG_OPLOG_REPLAY      = QueryFlags(1 << 3)
const QUERY_FLAG_NO_CURSOR_TIMEOUT = QueryFlags(1 << 4)
const QUERY_FLAG_AWAIT_DATA        = QueryFlags(1 << 5)
const QUERY_FLAG_EXHAUST           = QueryFlags(1 << 6)
const QUERY_FLAG_PARTIAL           = QueryFlags(1 << 7)

const FIND_AND_MODIFY_FLAG_NONE = FindAndModifyFlags(0)
const FIND_AND_MODIFY_FLAG_REMOVE = FindAndModifyFlags(1 << 0)
const FIND_AND_MODIFY_FLAG_UPSERT = FindAndModifyFlags(1 << 1)
const FIND_AND_MODIFY_FLAG_RETURN_NEW = FindAndModifyFlags(1 << 2)

# `URI` is a wrapper for C struct `mongoc_uri_t`."
mutable struct URI
    uri::String
    handle::Ptr{Cvoid}

    function URI(uri_string::String)
        err_ref = Ref{BSONError}()
        handle = mongoc_uri_new_with_error(uri_string, err_ref)
        if handle == C_NULL
            throw(err_ref[])
        end
        default_tls_ca_file!(handle)
        new_uri = new(uri_string, handle)
        finalizer(destroy!, new_uri)
        return new_uri
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, uri::URI) = uri.handle

# libmongoc's OpenSSL looks for CA certificates under the JLL build prefix, which does not exist
# on users' machines. On Windows, libmongoc reads the system certificate store instead.
function default_tls_ca_file!(uri_handle::Ptr{Cvoid})
    Sys.iswindows() && return
    mongoc_uri_get_tls(uri_handle) || return
    mongoc_uri_get_option_as_utf8(uri_handle, "tlsCAFile") == C_NULL || return
    ca_roots = NetworkOptions.ca_roots_path()
    isfile(ca_roots) && mongoc_uri_set_option_as_utf8(uri_handle, "tlsCAFile", ca_roots)
    return
end

mutable struct ClientPool
    uri::URI
    handle::Ptr{Cvoid}

    function ClientPool(uri::URI; max_size::Union{Nothing, Integer}=nothing)
        client_pool_handle = mongoc_client_pool_new(uri)
        @assert client_pool_handle != C_NULL "Failed to create client pool from URI $(uri.uri)."
        client_pool = new(uri, client_pool_handle)
        finalizer(destroy!, client_pool)

        if max_size != nothing
            set_max_size(client_pool, max_size)
        end

        return client_pool
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, client_pool::ClientPool) = client_pool.handle

# `Client` is a wrapper for C struct `mongoc_client_t`.
mutable struct Client{T<:Union{Nothing, ClientPool}}
    uri::URI
    handle::Ptr{Cvoid}
    pool::T
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, client::Client) = client.handle

function Client(uri::URI)
    client_handle = mongoc_client_new_from_uri(uri)
    @assert client_handle != C_NULL "Failed to create client handle from URI $(uri.uri)."
    client = Client(uri, client_handle, nothing)
    finalizer(destroy!, client)
    return client
end

function Client(pool::ClientPool; try_pop::Bool=false, pop_timeout_secs::Real=10.0)

    local client_handle::Ptr{Cvoid}

    if try_pop
        client_handle = mongoc_client_pool_try_pop(pool)
    else
        # NOTE: The blocking mongoc_client_pop() can deadlock the process
        #       during GC, see https://github.com/JuliaDatabases/Mongoc.jl/issues/84.
        #       Would prefer to use @threadcall to avoid this issue, but
        #       that appears to generate exceptions
        #       (see https://github.com/JuliaDatabases/Mongoc.jl/issues/84#issuecomment-926433352).
        #       Periodically polling as a temporary workaround.

        waiting_time = 0.0
        sleep_period = 0.01
        while true
            client_handle = mongoc_client_pool_try_pop(pool)
            client_handle != C_NULL && break
            sleep(sleep_period)
            waiting_time += sleep_period
            if waiting_time > pop_timeout_secs
                error("Failed to create client handle from Pool.")
            end
        end
    end

    @assert client_handle != C_NULL "Failed to create client handle from Pool."
    client = Client(pool.uri, client_handle, pool)
    finalizer(destroy!, client)
    return client
end

abstract type AbstractDatabase end
abstract type AbstractCollection end

# `Database` is a wrapper for C struct `mongoc_database_t`.
mutable struct Database <: AbstractDatabase
    client::Client
    name::String
    handle::Ptr{Cvoid}

    function Database(client::Client, db_name::String)
        db = new(client, db_name, mongoc_client_get_database(client, db_name))
        finalizer(destroy!, db)
        return db
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, database::Database) = database.handle

mutable struct Bucket
    database::Database
    handle::Ptr{Cvoid}

    function Bucket(database::Database; options::Union{Nothing, BSON}=nothing)
        err_ref = Ref{BSONError}()

        gridfs_handle = mongoc_gridfs_bucket_new(database,
                                                 something(options, C_NULL),
                                                 C_NULL, err_ref)

        if gridfs_handle == C_NULL
            throw(err_ref[])
        end

        gridfs = new(database, gridfs_handle)
        finalizer(destroy!, gridfs)
        return gridfs
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, bucket::Bucket) = bucket.handle

# `Collection` is a wrapper for C struct `mongoc_collection_t`.
mutable struct Collection <: AbstractCollection
    database::Database
    name::String
    handle::Ptr{Cvoid}

    function Collection(database::Database, collection_name::String)
        collection_handle = mongoc_database_get_collection(database, collection_name)
        @assert collection_handle != C_NULL "Failed to create a collection handle to $collection_name on db $(database.name)."
        collection = new(database, collection_name, collection_handle)
        finalizer(destroy!, collection)
        return collection
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, collection::Collection) = collection.handle

const CursorSource = Union{Client, AbstractDatabase, AbstractCollection, Bucket}

# `Cursor` is a wrapper for C struct `mongoc_cursor_t`.
mutable struct Cursor{T<:CursorSource}
    source::T
    handle::Ptr{Cvoid}

    function Cursor(source::T, handle::Ptr{Cvoid}) where {T<:CursorSource}
        cursor = new{T}(source, handle)
        finalizer(destroy!, cursor)
        return cursor
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, cursor::Cursor) = cursor.handle

function batch_size(cursor::Cursor)
    cursor.handle != C_NULL || error("Cursor destroyed")
    mongoc_cursor_get_batch_size(cursor)
end

function batch_size!(cursor::Cursor, batch_size::Integer)
    cursor.handle != C_NULL || error("Cursor destroyed")
    mongoc_cursor_set_batch_size(cursor, batch_size)
end

mutable struct BulkOperation
    collection::Collection
    handle::Ptr{Cvoid}
    executed::Bool

    function BulkOperation(collection::Collection; options::Union{Nothing, BSON}=nothing)
        handle = mongoc_collection_create_bulk_operation_with_opts(collection, something(options, C_NULL))
        @assert handle != C_NULL "Failed to create a bulk operation handle."
        bulk_operation = new(collection, handle, false)
        finalizer(destroy!, bulk_operation)
        return bulk_operation
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, bulk_operation::BulkOperation) = bulk_operation.handle

struct InsertOneResult{T}
    reply::BSON
    inserted_oid::T
end

struct BulkOperationResult{T}
    reply::BSON
    server_id::UInt32
    inserted_oids::Vector{T}
end

#
# Basic functions for types
#

function destroy!(uri::URI)
    if uri.handle != C_NULL
        mongoc_uri_destroy(uri)
        uri.handle = C_NULL
    end
    nothing
end

function destroy!(client::Client{Nothing})
    if client.handle != C_NULL
        mongoc_client_destroy(client)
        client.handle = C_NULL
    end
    nothing
end

function destroy!(client::Client{ClientPool})
    if client.handle != C_NULL
        mongoc_client_pool_push(client.pool, client)
        client.handle = C_NULL
    end
    nothing
end

function destroy!(client_pool::ClientPool)
    if client_pool.handle != C_NULL
        mongoc_client_pool_destroy(client_pool)
        client_pool.handle = C_NULL
    end
    nothing
end

function destroy!(database::Database)
    if database.handle != C_NULL
        mongoc_database_destroy(database)
        database.handle = C_NULL
    end
    nothing
end

function destroy!(gridfs::Bucket)
    if gridfs.handle != C_NULL
        mongoc_gridfs_bucket_destroy(gridfs)
        gridfs.handle = C_NULL
    end
end

function destroy!(collection::Collection)
    if collection.handle != C_NULL
        mongoc_collection_destroy(collection)
        collection.handle = C_NULL
    end
    nothing
end

function destroy!(cursor::Cursor)
    if cursor.handle != C_NULL
        mongoc_cursor_destroy(cursor)
        cursor.handle = C_NULL
    end
    nothing
end

function destroy!(bulk_operation::BulkOperation)
    if bulk_operation.handle != C_NULL
        mongoc_bulk_operation_destroy(bulk_operation)
        bulk_operation.handle = C_NULL
        bulk_operation.executed = true
    end
    nothing
end

#
# Session Types
#

mutable struct SessionOptions
    handle::Ptr{Cvoid}

    function SessionOptions(; casual_consistency::Bool=true)
        session_options_handle = mongoc_session_opts_new()
        @assert session_options_handle != C_NULL "Failed to create session options handle."
        session_options = new(session_options_handle)
        finalizer(destroy!, session_options)
        set_casual_consistency!(session_options, casual_consistency)
        return session_options
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, session_options::SessionOptions) = session_options.handle

mutable struct Session
    client::Client
    options::SessionOptions
    handle::Ptr{Cvoid}

    function Session(client::Client; options::SessionOptions=SessionOptions())
        err_ref = Ref{BSONError}()
        session_handle = mongoc_client_start_session(client, options, err_ref)
        if session_handle == C_NULL
            throw(err_ref[])
        end
        session = new(client, options, session_handle)
        finalizer(destroy!, session)
        return session
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, session::Session) = session.handle

struct DatabaseSession <: AbstractDatabase
    database::Database
    session::Session
end

struct CollectionSession <: AbstractCollection
    database_session::DatabaseSession
    collection::Collection
end

#=
struct BulkOperationSession
    collection_session::CollectionSession
    bulk_operation::BulkOperation

    function BulkOperationSession(collection_session::CollectionSession, options::Union{Nothing, BSON})
        options_with_session = _join(options, get_session(collection_session))
        bulk_operation = BulkOperation(collection_session.collection, options=options_with_session)
        return BulkOperationSession(collection_session, bulk_operation)
    end
end
=#

function destroy!(session_options::SessionOptions)
    if session_options.handle != C_NULL
        mongoc_session_opts_destroy(session_options)
        session_options.handle = C_NULL
    end
    nothing
end

function destroy!(session::Session)
    if session.handle != C_NULL
        mongoc_client_session_destroy(session)
        session.handle = C_NULL
    end
    nothing
end

mutable struct FindAndModifyOptsBuilder
    handle::Ptr{Cvoid}

    function FindAndModifyOptsBuilder(;
        update::Union{Nothing, BSON}=nothing,
        sort::Union{Nothing, BSON}=nothing,
        fields::Union{Nothing, BSON}=nothing,
        flags::Union{Nothing, FindAndModifyFlags}=nothing,
        bypass_document_validation::Bool=false,
    )

        opts = new(mongoc_find_and_modify_opts_new())
        finalizer(destroy!, opts)

        if update != nothing
            opts.update = update
        end

        if sort != nothing
            opts.sort = sort
        end

        if fields != nothing
            opts.fields = fields
        end

        if flags != nothing
            opts.flags = flags
        end

        opts.bypass_document_validation = bypass_document_validation

        return opts
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, opts::FindAndModifyOptsBuilder) = opts.handle

function destroy!(opts::FindAndModifyOptsBuilder)
    if opts.handle != C_NULL
        mongoc_find_and_modify_opts_destroy(opts)
        opts.handle = C_NULL
    end
    nothing
end

#
# Streams
#

"""
# Interface

## Mutable fields

* `handle::Ptr{Cvoid}`

* `isopen::Bool`

* `timeout_msec::Int`

* `chunk_size::UInt`
"""
abstract type AbstractMongoStream <: IO end

function destroy!(stream::AbstractMongoStream)
    if stream.handle != C_NULL
        mongoc_stream_destroy(stream)
        stream.handle = C_NULL
    end
end

# 30sec
const DEFAULT_TIMEOUT_MSEC = 30000

# 56kb of chunk size when reading from streams
const DEFAULT_CHUNK_SIZE = 56 * 1024

mutable struct MongoStreamFile{T} <: AbstractMongoStream
    owner::T
    handle::Ptr{Cvoid}
    isopen::Bool
    timeout_msec::Int
    chunk_size::UInt

    function MongoStreamFile(owner::T, handle::Ptr{Cvoid};
            timeout_msec::Integer=DEFAULT_TIMEOUT_MSEC,
            chunk_size::Integer=DEFAULT_CHUNK_SIZE
        ) where {T}

        @assert handle != C_NULL
        stream = new{T}(owner, handle, true, Int(timeout_msec), UInt(chunk_size))
        finalizer(destroy!, stream)
        return stream
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, stream::MongoStreamFile) = stream.handle

mutable struct MongoIOStream{T} <: AbstractMongoStream
    owner::T
    handle::Ptr{Cvoid}
    isopen::Bool
    timeout_msec::Int
    chunk_size::UInt

    function MongoIOStream(owner::T, handle::Ptr{Cvoid};
            timeout_msec::Integer=DEFAULT_TIMEOUT_MSEC,
            chunk_size::Integer=DEFAULT_CHUNK_SIZE
        ) where {T}

        @assert handle != C_NULL
        stream = new{T}(owner, handle, true, Int(timeout_msec), UInt(chunk_size))
        finalizer(destroy!, stream)
        return stream
    end
end

Base.unsafe_convert(::Type{Ptr{Cvoid}}, stream::MongoIOStream) = stream.handle
