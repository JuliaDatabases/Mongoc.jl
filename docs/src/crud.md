
# CRUD Operations

## Insert

### API

```julia
Mongoc.insert_one(collection::Collection, document::BSON; options::Union{Nothing, BSON}=nothing)

Mongoc.insert_many(collection::Collection, documents::Vector{BSON}; bulk_options::Union{Nothing, BSON}=nothing, insert_options::Union{Nothing, BSON}=nothing)
```

`Mongoc.insert_one` is equivalent to `Base.push!` for a collection.
The same applies to `Mongoc.insert_many` in relation to `Base.append!`.

### Examples

```julia
push!(collection, Mongoc.BSON("""{ "hello" : "world" }"""))

append!(collection, [ Mongoc.BSON("""{ "first" : 1, "delete" : true }"""), Mongoc.BSON("""{ "second" : 2, "delete" : true }"""), Mongoc.BSON("""{ "third" : 3, "delete" : false }""") ])
```

## Select

### API

```julia
find_one(collection::Collection, bson_filter::BSON=BSON(); options::Union{Nothing, BSON}=nothing) :: Union{Nothing, BSON}

find(collection::Collection, bson_filter::BSON=BSON(); options::Union{Nothing, BSON}=nothing) :: Cursor
```

### Examples

```julia
bson = Mongoc.find_one(collection, Mongoc.BSON("""{ "third" : 3 }"""))

for doc in Mongoc.find(collection)
    println(doc)
end
```

## Update

### API

```julia
Mongoc.update_one(collection::Collection, selector::BSON, update::BSON; options::Union{Nothing, BSON}=nothing)

Mongoc.update_many(collection::Collection, selector::BSON, update::BSON; options::Union{Nothing, BSON}=nothing)
```

### Examples

```julia
selector = Mongoc.BSON("""{ "delete" : false }""")
update = Mongoc.BSON("""{ "\$set" : { "delete" : true, "new_field" : 1 } }""")
Mongoc.update_one(collection, selector, update)

selector = Mongoc.BSON("""{ "delete" : true }""")
update = Mongoc.BSON("""{ "\$set" : { "delete" : false } }""")
Mongoc.update_many(collection, selector, update)
```

## Delete

### API

```julia
Mongoc.delete_one(collection::Collection, selector::BSON; options::Union{Nothing, BSON}=nothing)

Mongoc.delete_many(collection::Collection, selector::BSON; options::Union{Nothing, BSON}=nothing)
```

### Examples

```julia
selector = Mongoc.BSON("_id" => oid)
Mongoc.delete_one(collection, selector)

# deletes all elements in a collection
Mongoc.delete_many(collection, Mongoc.BSON()) # equivalent to `empty!(collection)`
```

## Base collection interface

The following `Base` methods are available for collections:

| Method | MongoDB operation | Notes |
| --- | --- | --- |
| `push!(collection, document; options=nothing)` | `insert_one` | Inserts one `BSON` document. |
| `append!(collection, documents; bulk_options=nothing, insert_options=nothing)` | `insert_many` | Accepts a `Vector{BSON}`. |
| `length(collection[, filter]; options=nothing)` | `count_documents` | Counts matching documents; the default filter is empty. |
| `isempty(collection[, filter]; options=nothing)` | `count_documents` | Returns whether the filter matches no documents. |
| `empty!(collection)` | `delete_many` | Deletes every document in the collection. |
| `for doc in collection` | `find` | Iterates over all documents using a cursor. |
| `collect(collection[, filter])` | `find` + iteration | Returns a `Vector{BSON}` of matching documents. |

For example:

```julia
filter = Mongoc.BSON("delete" => true)

length(collection, filter)
isempty(collection, filter)
docs_to_delete = collect(collection, filter)

for doc in collection
    println(doc)
end
```

The optional filter for `length`, `isempty`, and `collect` is a positional
`BSON` argument. Use the corresponding `Mongoc` functions when you need the
full set of options or the update and single-document deletion operations.

No collection-specific `delete!`, `pop!`, `getindex`, `setindex!`, or `get!`
CRUD method is currently defined. This table describes the existing interface;
it does not choose names for the remaining mappings discussed in issue #7.
