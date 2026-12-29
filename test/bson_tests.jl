
import Mongoc
import Mongoc.handle
import Base.UUID
using Test
using Dates
using DecFP
using Distributed
using OrderedCollections

@testset "BSON" begin

    @testset "as_json" begin
        @test_throws ErrorException Mongoc.BSON(""" { ajskdla sdjsafd } """)
        bson = Mongoc.BSON("""{"hey" : 1}""")
        @test bson["hey"] == 1
        @test Mongoc.as_json(bson) == """{ "hey" : 1 }"""
        @test Mongoc.as_json(bson, canonical=true) == """{ "hey" : { "\$numberInt" : "1" } }"""
    end

    @testset "oid conversion" begin
        str = "5b9fb22b3192e3fa155693a1"
        local oid::Mongoc.BSONObjectId = str
        @test String(oid) == str
    end

    @testset "oid compare" begin
        x = Mongoc.BSONObjectId()
        y = Mongoc.BSONObjectId()
        @test x != y
        @test x == x
        @test y == y
        @test hash(x) == hash(x)
        @test hash(y) == hash(y)
        @test hash(x) != hash(y)
        @test Mongoc.bson_oid_compare(x, y) < 0
        @test Mongoc.bson_oid_compare(y, x) > 0
        @test Mongoc.bson_oid_compare(x, x) == 0
        @test Mongoc.bson_oid_compare(y, y) == 0
    end

    @testset "oid copy" begin
        x = Mongoc.BSONObjectId()
        y = copy(x)
        @test x == y
        @test hash(x) == hash(y)
        @test Mongoc.bson_oid_compare(x, y) == 0
    end

    @testset "oid string" begin
        x = Mongoc.BSONObjectId()
        y = Mongoc.BSONObjectId(String(x))
        @test x == y

        @test_throws ErrorException Mongoc.BSONObjectId("invalid_objectid")
    end

    @testset "oid time" begin
        Mongoc.get_time( Mongoc.BSONObjectId("5b9eaa2711c3dd0d6a46a5c4") ) == DateTime(2018, 9, 16, 19, 8, 23) # 2018-09-16T19:08:23
    end

    @testset "BSONObjectId segfault issue (#2)" begin
        io = IOBuffer()
        v = Vector{Mongoc.BSONObjectId}()

        for i in 1:5
            push!(v, Mongoc.BSONObjectId())
        end
        show(io, v)
    end

    @testset "oid sort" begin
        v = Vector{Mongoc.BSONObjectId}()
        for i in 1:10_000
            push!(v, Mongoc.BSONObjectId())
        end
        @test length(v) == length(unique(v))

        v_sorted = sort(v, lt = (a,b) -> Mongoc.bson_oid_compare(a,b) < 0)
        @test v_sorted == v
    end

    @testset "AbstractString support" begin
        keys_with_prefix = ["aKey1", "aKey2", "aKey3"]
        substring_keys = [ SubString(k, 2, length(k)) for k in keys_with_prefix ]
        vals = [ 1, "hey", nothing ]

        bson = Mongoc.BSON()
        for (i, k) in enumerate(substring_keys)
            bson[k] = vals[i]
        end

        for k in substring_keys
            @test haskey(bson, k)
        end

        for i in 1:3
            @test haskey(bson, "Key$i")
        end

        bson["ah"] = substring_keys[1]
        @test isa(bson["ah"], String)
        @test bson["ah"] == "Key1"
    end

    @testset "Strings with embedded NUL" begin
        # BSON corpus "Embedded nulls" cases for string and code
        bson = Mongoc.read_bson(hex2bytes("190000000261000D0000006162006261620062616261620000"))[1]
        @test bson["a"] == "ab\0bab\0babab"
        bson = Mongoc.read_bson(hex2bytes("190000000D61000D0000006162006261620062616261620000"))[1]
        @test bson["a"].code == "ab\0bab\0babab"

        bson = Mongoc.BSON()
        bson["s"] = "a\0b"
        bson["sub"] = SubString("-a\0b-", 2, 4)
        @test Mongoc.as_json(bson) == """{ "s" : "a\\u0000b", "sub" : "a\\u0000b" }"""
        @test bson["s"] == bson["sub"] == "a\0b"
    end

    @testset "UUID support" begin
        uuid = UUID("a1f18b06-2210-499b-8313-28e69090511f")
        uuid_bytes = [0xa1, 0xf1, 0x8b, 0x06, 0x22, 0x10, 0x49, 0x9b, 0x83, 0x13, 0x28, 0xe6, 0x90, 0x90, 0x51, 0x1f]
        bson = Mongoc.BSON("uuid" => uuid)
        Mongoc.bson_append_binary(handle(bson), "uuid2", -1, Mongoc.BSON_SUBTYPE_UUID, uuid_bytes, UInt32(16))
        @test isa(bson["uuid"], UUID)
        @test bson["uuid"] == uuid
        @test isa(bson["uuid2"], UUID)
        @test bson["uuid2"] == uuid
    end

    @testset "Binary data iteration (#145)" begin
        # This would segfault on Julia 1.12 before the enum size fix
        b = Mongoc.BSON("a" => UInt8[0x1, 0x2, 0x3])

        # Test iteration
        result = iterate(b)
        @test result !== nothing
        (pair, state) = result
        @test pair.first == "a"
        @test pair.second == UInt8[0x1, 0x2, 0x3]

        # Test Dict conversion (uses iteration internally)
        d = Dict(b)
        @test d["a"] == UInt8[0x1, 0x2, 0x3]

        # Test as_dict
        d2 = Mongoc.as_dict(b)
        @test d2["a"] == UInt8[0x1, 0x2, 0x3]
    end

    @testset "BSON key/values itr support" begin
        bson = Mongoc.BSON()
        bson["hey"] = 10
        bson["you"] = "aaa"
        bson["out"] = nothing

        @test ["hey" => 10, "you" => "aaa", "out" => nothing] == [k => v for (k, v) in bson]
        @test ["hey" => 10, "you" => "aaa", "out" => nothing] == collect(pairs(bson))

        @test ["hey", "you", "out"] == collect(keys(bson))

        @test [10, "aaa", nothing] == collect(values(bson))
    end

    @testset "BSON Iterator" begin
        doc = Mongoc.BSON("""{ "a" : 1, "b" : 2.2, "str" : "my string", "bool_t" : true, "bool_f" : false, "array" : [1, 2, false, "inner_string"], "float_array" : [0.1, 0.2, 0.3, 0.4], "document" : { "a" : 1, "b" : "b_string"}, "null" : null  }""")

        new_id = Mongoc.BSONObjectId()
        doc["_id"] = new_id

        @test haskey(doc, "a")
        @test haskey(doc, "b")
        @test !haskey(doc, "c")
        @test haskey(doc, "str")
        @test haskey(doc, "_id")
        @test haskey(doc, "array")
        @test haskey(doc, "float_array")
        @test haskey(doc, "document")
        @test haskey(doc, "null")

        @test doc["a"] == 1
        @test doc["b"] == 2.2
        @test doc["str"] == "my string"
        @test doc["bool_t"]
        @test !doc["bool_f"]
        @test doc["_id"] == new_id
        @test doc["array"] == [1, 2, false, "inner_string"]
        @test doc["document"] == Dict("a"=>1, "b"=>"b_string")
        @test doc["document", OrderedDict] == OrderedDict("a"=>1, "b"=>"b_string")
        @test doc["document", OrderedDict{String,Any}] isa OrderedDict{String,Any}
        @test doc["document", OrderedDict{String,Any}] == OrderedDict("a"=>1, "b"=>"b_string")
        @test doc["null"] == nothing

        @test_throws KeyError doc["invalid key"]
        @test isequal(get(doc, "invalid key", missing), missing)
        @test get(doc, "_id", missing) == new_id

        doc_dict = Mongoc.as_dict(doc)
        @test keytype(doc_dict) === String
        @test doc_dict["a"] == 1
        @test doc_dict["b"] == 2.2
        @test doc_dict["str"] == "my string"
        @test doc_dict["bool_t"]
        @test !doc_dict["bool_f"]
        @test doc_dict["_id"] == new_id
        @test doc_dict["array"] == [1, 2, false, "inner_string"]
        @test doc_dict["document"] == Dict("a"=>1, "b"=>"b_string")
        @test doc_dict["null"] === nothing

        @testset "convert(Dict, BSON)" begin
            doc_dict2 = @inferred(convert(Dict, doc))
            @test doc_dict2 == doc_dict
            doc_dict3 = @inferred(convert(Dict{String, Any}, doc))
            @test doc_dict3 == doc_dict
        end

        # Type-stable API
        @test @inferred(Mongoc.get_array(doc, "float_array", Float64)) == [0.1, 0.2, 0.3, 0.4]
        @test @inferred(Mongoc.get_array(doc, "float_array", Float32)) == Float32[0.1, 0.2, 0.3, 0.4]

        @test_throws MethodError Mongoc.get_array(doc, "float_array", String)
        @test_throws ErrorException Mongoc.get_array(doc, "document", Any)

        @test doc.a == 1
        @test doc.b == 2.2
        @test doc.str == "my string"
        @test doc.bool_t
        @test !doc.bool_f
        @test doc._id == new_id
        @test doc.array == [1, 2, false, "inner_string"]
        @test doc.document == Dict("a"=>1, "b"=>"b_string")
        @test doc.null == nothing

        @test doc[:document, OrderedDict] == OrderedDict("a"=>1, "b"=>"b_string")


        # setindex!() with a key of type String adds another pair
        doc["a"] = "new_a"
        pairs = collect(doc)
        filter!(p -> p[1] == "a", pairs)
        @test length(pairs) == 2
        @test pairs[1][2] == 1
        @test pairs[2][2] == "new_a"
        # getindex() with a String key retrieves the first pair (as bson_iter_init_find does)
        @test doc["a"] == 1
        # getindex with a key of type Symbol and getproperty() retrieve the last pair
        @test doc[:a] == "new_a"
        @test doc.a == "new_a"
        Mongoc.deduplicate!(doc)
        @test doc["a"] == "new_a"
        doc.a = "even_newer_a"
        @test doc["a"] == "even_newer_a"

        # a value that cannot be encoded must not destroy the document
        d = Mongoc.BSON("a" => Int32(1), "b" => "keep")
        @test_throws MethodError d.a = big(2)
        @test d["a"] == 1 && d["b"] == "keep" && length(d) == 2

        # unique keys: value is replaced in place, other elements (even undecodable ones) survive
        d = Mongoc.BSON("a" => Int32(1), "b" => Mongoc.BSON("x" => [1, 2]), "c" => "z")
        d.b = "new"
        @test collect(keys(d)) == ["a", "b", "c"]
        @test d.a == 1 && d.b == "new" && d.c == "z"
        d.c = Mongoc.BSON("y" => 1)
        @test d.c == Dict("y" => 1) && d.a == 1

        # duplicate keys collapse to the last value at the position of the first occurrence
        d = Mongoc.BSON("a" => Int32(1), "b" => "x")
        d["a"] = Int32(2)
        d.b = "y"
        @test collect(keys(d)) == ["a", "b"]
        @test d.a == 2 && d.b == "y"

        # deduplicate! collapses duplicates without decoding, keeping the last value at the first position
        d = Mongoc.BSON("a" => Int32(1), "b" => "x")
        d["a"] = Int32(2)
        Mongoc.deduplicate!(d)
        @test collect(keys(d)) == ["a", "b"] && d["a"] == 2 && d["b"] == "x"
        @test Mongoc.deduplicate!(d) === d
        # Base.merge! keeps its meaning: with no other dictionaries it leaves the document alone
        d = Mongoc.BSON("a" => Int32(1))
        d["a"] = Int32(2)
        merge!(d)
        @test length(d) == 2

        # only the handle property accepts a native pointer
        d = Mongoc.BSON("a" => Int32(1))
        h = Mongoc.handle(d)
        @test_throws MethodError d.unrelated = C_NULL
        @test Mongoc.handle(d) == h

        # the deprecated `document.handle` syntax still works, and goes through depwarn (not @warn)
        @test (@test_deprecated d.handle) == h

        # ... also for assigning a pointer, which is only accepted for the :handle property
        # the document takes over a copy, so it still owns exactly one handle, and the old one is released
        d2 = Mongoc.BSON("a" => Int32(1))
        old_handle = Mongoc.handle(d2)
        new_handle = Mongoc.bson_copy(old_handle)
        d2.handle = new_handle
        @test Mongoc.handle(d2) == new_handle
        @test d2["a"] == 1
        Mongoc.bson_destroy(old_handle)

        # property names are the document's keys, e.g. for tab completion
        @test propertynames(Mongoc.BSON("x" => 1, "y" => 2)) == [:x, :y]

        # the internal iterator form without a dict type uses the default type
        iter_ref = Mongoc.bson_iter_init(Mongoc.BSON("n" => Mongoc.BSON("k" => 1)))
        @test Mongoc.as_dict(iter_ref) isa Mongoc.DEFAULT_DICT_TYPE{String, Any}

        # keys of the Pair constructor: Strings are kept, other AbstractStrings and Symbols are converted
        d = Mongoc.BSON("a" => 1, SubString("xbc", 2) => 2, :c => 3)
        @test collect(keys(d)) == ["a", "bc", "c"]
        @test d["bc"] == 2 && d[:c] == 3

        # Boolean masks select by value
        d = Mongoc.BSON("a" => Int32(1), "b" => Int32(2))
        @test d[[false, true]] == [2]
        @test d[[2, 1]] == [2, 1]
        @test_throws DimensionMismatch d[[true]]
    end

    @testset "BSON write" begin
        bson = Mongoc.BSON()
        new_oid = Mongoc.BSONObjectId()
        bson["_id"] = new_oid
        bson["int32"] = Int32(10)
        bson["int64"] = Int64(20)
        bson["string"] = "hey you"
        bson["bool_true"] = true
        bson["bool_false"] = false
        bson["double"] = 2.3
        bson["decimal128"] = d128"1.2"
        bson["datetime"] = DateTime(2018, 2, 1, 10, 20, 35, 10)
        bson["vector"] = collect(1:10)
        bson["source"] = Mongoc.BSONCode("function() = 1")
        bson["null"] = nothing
        @test_throws ErrorException bson["key"] = Date(2018, 9, 18)
        str = "the real string"
        sub = SubString(str, 4, 7)
        bson["substring"] = sub

        let
            sub_bson = Mongoc.BSON()
            sub_bson["hey"] = "you"
            sub_bson["num"] = 10
            bson["sub_document"] = sub_bson
        end

        @test bson["_id"] == new_oid
        @test bson["int32"] == Int32(10)
        @test bson["int64"] == Int64(20)
        @test bson["string"] == "hey you"
        @test bson["bool_true"]
        @test !bson["bool_false"]
        @test bson["double"] == 2.3
        @test bson["decimal128"] == d128"1.2"
        @test bson["datetime"] == DateTime(2018, 2, 1, 10, 20, 35, 10)
        @test bson["sub_document"]["hey"] == "you"
        @test bson["sub_document"]["num"] == 10
        @test bson["vector"] == collect(1:10)
        @test bson["source"] == Mongoc.BSONCode("function() = 1")
        @test bson["null"] == nothing
        @test bson["substring"] == sub

        let
            sub_bson = bson["sub_document"]
            @test sub_bson["hey"] == "you"
            @test sub_bson["num"] == 10
        end
    end

    @testset "BSON dates outside the DateTime range" begin
        # The latest BSON date a DateTime can hold, and Java's Long.MAX_VALUE sentinel date.
        last_ms = typemax(Int64) - Dates.UNIXEPOCH
        bson = Mongoc.BSON("""{ "last" : { "\$date" : { "\$numberLong" : "$last_ms" } },
            "max" : { "\$date" : { "\$numberLong" : "$(typemax(Int64))" } } }""")
        @test Dates.value(bson["last"]) == typemax(Int64)
        @test_throws OverflowError bson["max"]
        @test_throws OverflowError Mongoc.BSON()["min"] = DateTime(Dates.UTM(typemin(Int64)))
    end

    @testset "BSON to Dict conversion" begin
        dict = Dict("a" => 1, "b" => false, "c" => "string", "d" => nothing)
        doc = Mongoc.BSON(dict)
        @test doc["a"] == 1
        @test doc["b"] == false
        @test doc["c"] == "string"
        @test doc["d"] == nothing
        @test dict == Mongoc.as_dict(doc)
        @test dict == Dict(doc)
        @test dict == Dict{String, Any}(doc)
        @test dict == convert(Dict, doc)
        @test dict == convert(Dict{String, Any}, doc)
    end

    @testset "Nested AbstractDict values" begin
        entries = ("first" => Int32(7), "second" => "two", "third" => false)
        immutable = Base.ImmutableDict{String, Any}()
        for entry in entries
            immutable = Base.ImmutableDict(immutable, entry)
        end
        wrappers = (
            value -> begin
                document = Mongoc.BSON()
                document[SubString("_child", 2)] = value
                document
            end,
            value -> Mongoc.BSON("child" => value),
            value -> Mongoc.BSON(Dict("child" => value)),
            value -> Mongoc.BSON("children" => [value]),
            value -> Mongoc.BSON("outer" => Dict("child" => value)),
        )
        for value in (Dict{String, Any}(entries), immutable)
            encoded = Mongoc.BSON(value)
            @test collect(keys(encoded)) == collect(keys(value))
            @test Mongoc.as_dict(encoded) == Dict(value)
            for wrap in wrappers
                @test Mongoc.as_json(wrap(value), canonical=true) ==
                    Mongoc.as_json(wrap(encoded), canonical=true)
            end
        end

        for value in (Dict{String, Any}(), Base.ImmutableDict{String, Any}())
            @test isempty(Mongoc.BSON("child" => value)["child"])
            @test Mongoc.as_json(Mongoc.BSON("child" => value)) ==
                Mongoc.as_json(Mongoc.BSON("child" => Mongoc.BSON()))
        end
        nested = Base.ImmutableDict("child" => Base.ImmutableDict("value" => Int32(1)))
        @test Mongoc.BSON("outer" => nested)["outer"] == Dict("child" => Dict("value" => 1))

        value = Dict("value" => 1)
        document = Mongoc.BSON("child" => value)
        value["value"] = 2
        @test document["child"]["value"] == 1

        # BSON subdocuments preserve native value types and an encoded snapshot.
        child = Mongoc.BSON(raw"""{"stamp":{"$timestamp":{"t":1,"i":2}}}""")
        expected = Mongoc.BSON(raw"""{"child":{"stamp":{"$timestamp":{"t":1,"i":2}}}}""")
        document = Mongoc.BSON("child" => child)
        @test Mongoc.as_json(document, canonical=true) == Mongoc.as_json(expected, canonical=true)
        child["extra"] = true
        @test Mongoc.as_json(document, canonical=true) == Mongoc.as_json(expected, canonical=true)
    end

    @testset "BSON Dict API" begin
        doc = Mongoc.BSON("a" => 1, "b" => false, "c" => "string", "d" => nothing)

        @test doc["a"] == 1
        @test doc["b"] == false
        @test doc["c"] == "string"
        @test doc["d"] == nothing

        for (key, value) in doc
            if key == "a"
                @test value == 1
            elseif key == "b"
                @test value == false
            elseif key == "c"
                @test value == "string"
            elseif key == "d"
                @test value == nothing
            else
                # test fails
                @test false
            end
        end
    end

    @testset "haskey agrees with getindex for keys with dots" begin
        doc = Mongoc.BSON("""{ "a" : { "b" : 1 }, "c.d" : 2 }""")
        for key in ["a", "a.b", "c", "c.d"]
            @test haskey(doc, key) == (get(doc, key, nothing) !== nothing)
        end
        @test haskey(doc, "c.d")
        @test !haskey(doc, "a.b")
        # has_field keeps libbson's dotted-path lookup
        @test Mongoc.has_field(doc, "a.b")
        @test !Mongoc.has_field(doc, "c.d")
    end

    @testset "A field named handle does not shadow the native handle" begin
        src = Mongoc.BSON("handle" => "source", "child" => Mongoc.BSON("x" => 1))
        dst = Mongoc.BSON("handle" => "destination")
        @test src.handle == "source"
        @test Mongoc.get_document(src, "child")["x"] == 1
        Mongoc.copy_field!(dst, "copy", src, "child")
        @test dst.handle == "destination"
        @test dst["copy"]["x"] == 1
    end

    @testset "BSON copy" begin
        @testset "exclude one key" begin
            src = Mongoc.BSON("hey" => "you", "out" => 1)
            dst = Mongoc.BSON()
            Mongoc.bson_copy_to_excluding_noinit(handle(src), handle(dst), "out")
            @test !haskey(dst, "out")
            @test dst["hey"] == "you"
        end

        @testset "no exclude keys" begin
            src = Mongoc.BSON("hey" => "you", "out" => 1)
            dst = Mongoc.BSON()
            Mongoc.bson_copy_to_noinit(handle(src), handle(dst))
            @test Mongoc.as_dict(src) == Mongoc.as_dict(dst)
        end
    end

    @testset "BSON Write to IO" begin

        @testset "write_bson closure" begin
            io = IOBuffer()

            Mongoc.bson_writer(io, initial_buffer_capacity=1) do writer
                Mongoc.write_bson(writer) do bson
                    bson["id"] = 10
                    bson["str"] = "aa"
                end
            end

            @test take!(io) == [0x1d,0x00,0x00,0x00,0x12,0x69,0x64,0x00,0x0a,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x02,0x73,0x74,0x72,0x00,0x03,0x00,0x00,0x00,0x61,0x61,0x00,0x00]
        end

        @testset "BSON copy single doc" begin
            src = Mongoc.BSON("id" => 10, "str" => "aa")

            io = IOBuffer()
            Mongoc.write_bson(io, src)

            @test take!(io) == [0x1d,0x00,0x00,0x00,0x12,0x69,0x64,0x00,0x0a,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x02,0x73,0x74,0x72,0x00,0x03,0x00,0x00,0x00,0x61,0x61,0x00,0x00]
        end

        @testset "BSON copy doc list" begin
            list = Vector{Mongoc.BSON}()

            let
                src = Mongoc.BSON("id" => 1, "name" => "1st")
                push!(list, src)
            end

            let
                src = Mongoc.BSON("id" => 2, "name" => "2nd")
                push!(list, src)
            end

            io = IOBuffer()
            Mongoc.write_bson(io, list)

            seekstart(io)
            vec_bson = Mongoc.read_bson(io)
            @test length(vec_bson) == 2

            let
                fst_bson = vec_bson[1]
                @test fst_bson["id"] == 1
                @test fst_bson["name"] == "1st"
            end

            let
                sec_bson = vec_bson[2]
                @test sec_bson["id"] == 2
                @test sec_bson["name"] == "2nd"
            end

            seekstart(io)
            reader = Mongoc.BSONReader(read(io))
            vec_bson_from_reader = collect(reader)

            let
                fst_bson = vec_bson_from_reader[1]
                @test fst_bson["id"] == 1
                @test fst_bson["name"] == "1st"
            end

            let
                sec_bson = vec_bson_from_reader[2]
                @test sec_bson["id"] == 2
                @test sec_bson["name"] == "2nd"
            end
        end

        @testset "read BSON from data" begin
            vec_bson = Mongoc.read_bson([0x1d,0x00,0x00,0x00,0x12,0x69,0x64,0x00,0x0a,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x02,0x73,0x74,0x72,0x00,0x03,0x00,0x00,0x00,0x61,0x61,0x00,0x00,0x00,0x00,0x00])
            @test length(vec_bson) == 1
            bson = vec_bson[1]
            @test bson["id"] == 10
            @test bson["str"] == "aa"
        end

        @testset "read/write BSON to/from File" begin
            filepath = joinpath(@__DIR__, "data.bson")
            isfile(filepath) && rm(filepath)

            list = Vector{Mongoc.BSON}()

            let
                src = Mongoc.BSON("id" => 1, "name" => "1st")
                push!(list, src)
            end

            let
                src = Mongoc.BSON("id" => 2, "name" => "2nd")
                push!(list, src)
            end

            try
                open(filepath, "w") do io
                    Mongoc.write_bson(io, list)
                end

                @test isfile(filepath)

                reader = Mongoc.BSONReader(filepath)
                for (i, bson) in enumerate(reader)
                    if i == 1
                        @test bson["id"] == 1
                        @test bson["name"] == "1st"
                    elseif i == 2
                        @test bson["id"] == 2
                        @test bson["name"] == "2nd"
                    else
                        error("Got document $i.")
                    end
                end
                Mongoc.destroy!(reader)

            finally
                if isfile(filepath)
                    try
                        rm(filepath)
                    catch err
                        @warn("Failed to remove test file $filepath: $(err.msg)")
                        stacktrace(catch_backtrace())
                    end
                end
            end
        end
    end

    @testset "BSONJSONReader" begin

        @testset "Iterate Reader" begin
            fp = joinpath(@__DIR__, "docs.json")
            @assert isfile(fp)
            reader = Mongoc.BSONJSONReader(fp)

            for (i, bson) in enumerate(reader)
                if i == 1
                    @test bson["num"] == 1
                    @test bson["str"] == "two"
                elseif i == 2
                    @test bson["num"] == 2
                    @test bson["str"] == "three"
                else
                    error("Got bson $i.")
                end
            end

            Mongoc.destroy!(reader)
        end

        @testset "read_bson_from_json" begin
            fp = joinpath(@__DIR__, "docs.json")
            @assert isfile(fp)

            for (i, bson) in enumerate(Mongoc.read_bson_from_json(fp))
                if i == 1
                    @test bson["num"] == 1
                    @test bson["str"] == "two"
                elseif i == 2
                    @test bson["num"] == 2
                    @test bson["str"] == "three"
                else
                    error("Got bson $i.")
                end
            end
        end
    end

    @testset "BSONError" begin
        err = Mongoc.BSONError(0x00000005, 0x00000101, (0x54, 0x6f, 0x74, 0x61, 0x6c, 0x20, 0x73, 0x69, 0x7a, 0x65, 0x20, 0x6f,
            0x66, 0x20, 0x61, 0x6c, 0x6c, 0x20, 0x74, 0x72, 0x61, 0x6e, 0x73, 0x61, 0x63, 0x74, 0x69, 0x6f, 0x6e, 0x20, 0x6f, 0x70, 0x65, 0x72, 0x61, 0x74,
            0x69, 0x6f, 0x6e, 0x73, 0x20, 0x6d, 0x75, 0x73, 0x74, 0x20, 0x62, 0x65, 0x20, 0x6c, 0x65, 0x73, 0x73, 0x20, 0x74, 0x68, 0x61, 0x6e, 0x20, 0x31,
            0x36, 0x37, 0x39, 0x33, 0x36, 0x30, 0x30, 0x2e, 0x20, 0x41, 0x63, 0x74, 0x75, 0x61, 0x6c, 0x20, 0x73, 0x69, 0x7a, 0x65, 0x20, 0x69, 0x73, 0x20,
            0x31, 0x36, 0x37, 0x39, 0x34, 0x31, 0x37, 0x34, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00))

        str = sprint(show, err)
        @test str == "BSONError: domain=5, code=257, message=Total size of all transaction operations must be less than 16793600. Actual size is 16794174"
        @test sprint(showerror, err) == str
    end

    @testset "serialize" begin

        @testset "BufferedBSON" begin
            bson = Mongoc.BSON("a" => 1)
            x = Mongoc.BufferedBSON(bson)
            bson_copy = Mongoc.BSON(x)
            @test bson_copy["a"] == 1
        end

        addprocs(1)
        @everywhere using Mongoc

        @testset "serialize BufferedBSON" begin
            f = @spawn Mongoc.BufferedBSON(Mongoc.BSON("a" => 1))
            bson = Mongoc.BSON(fetch(f))
            @test bson["a"] == 1
        end

        @testset "read/write single BSON" begin
            doc = Mongoc.BSON("a" => 1)
            io = IOBuffer()
            write(io, doc)
            seekstart(io)
            doc2 = read(io, Mongoc.BSON)
            @test doc2["a"] == 1
        end

        @testset "Serialize BSON" begin
            f = @spawn Mongoc.BSON("a" => 1)
            bson = fetch(f)
            @test bson["a"] == 1
        end
    end
end

@testset "Nested dicttype" begin
    nested = Mongoc.BSON("n" => Mongoc.BSON("m" => Mongoc.BSON("k" => 1)),
                         "arr" => [Mongoc.BSON("x" => Mongoc.BSON("y" => 2))])

    for D in (Dict, OrderedDict)
        d = Mongoc.as_dict(nested; dicttype = D)
        @test d isa D{String, Any}
        @test d["n"] isa D{String, Any}
        @test d["n"]["m"] isa D{String, Any}
        @test d["arr"][1] isa D{String, Any}
        @test d["arr"][1]["x"] isa D{String, Any}
    end

    d = Mongoc.as_dict(nested; dicttype = OrderedDict{String,Any})
    @test d isa OrderedDict{String,Any}
    @test d["n"]["m"] isa OrderedDict{String,Any}

    v = nested["n", OrderedDict{String,Any}]
    @test v isa OrderedDict{String,Any}
    @test v["m"] isa OrderedDict{String,Any}
    @test nested[:n, OrderedDict{String,Any}]["m"] isa OrderedDict{String,Any}
    @test nested["arr", OrderedDict{String,Any}][1]["x"] isa OrderedDict{String,Any}
    @test nested[1:2, OrderedDict{String,Any}][1]["m"] isa OrderedDict{String,Any}
end
