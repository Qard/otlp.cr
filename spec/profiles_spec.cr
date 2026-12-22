require "./spec_helper"

private def build_full_profiles_data : OTLP::ProfilesData
  dict = OTLP::ProfilesDictionary.new(
    mapping_table: [
      OTLP::ProfileMapping.new,
      OTLP::ProfileMapping.new(
        memory_start: 0x1000_u64,
        memory_limit: 0x5000_u64,
        file_offset: 0x100_u64,
        filename_strindex: 7,
        attribute_indices: [1],
      ),
    ],
    location_table: [
      OTLP::ProfileLocation.new,
      OTLP::ProfileLocation.new(
        mapping_index: 1,
        address: 0x1234_u64,
        lines: [OTLP::ProfileLine.new(function_index: 1, line: 42_i64, column: 8_i64)],
        attribute_indices: [1],
      ),
      OTLP::ProfileLocation.new(
        mapping_index: 1,
        address: 0x2345_u64,
        lines: [OTLP::ProfileLine.new(function_index: 2, line: 100_i64, column: 1_i64)],
      ),
    ],
    function_table: [
      OTLP::ProfileFunction.new,
      OTLP::ProfileFunction.new(name_strindex: 3, system_name_strindex: 3, filename_strindex: 5, start_line: 30_i64),
      OTLP::ProfileFunction.new(name_strindex: 4, system_name_strindex: 4, filename_strindex: 5, start_line: 90_i64),
    ],
    link_table: [
      OTLP::ProfileLink.new,
      OTLP::ProfileLink.new(
        trace_id: OTLP.hex_to_bytes("abcdef0123456789abcdef0123456789"),
        span_id: OTLP.hex_to_bytes("1122334455667788"),
      ),
    ],
    string_table: ["", "cpu", "nanoseconds", "pg_query", "handle_order", "order.cr", "thread.name", "/usr/bin/app", "ns"],
    attribute_table: [
      OTLP::KeyValueAndUnit.new,
      OTLP::KeyValueAndUnit.new(key_strindex: 6, value: OTLP::AnyValue.new("worker-1"), unit_strindex: 8),
    ],
    stack_table: [
      OTLP::ProfileStack.new,
      OTLP::ProfileStack.new([1, 2]),
    ],
  )

  profile = OTLP::Profile.new(
    sample_types: [
      OTLP::ProfileValueType.new(
        type_strindex: 1,
        unit_strindex: 2,
        aggregation_temporality: OTLP::AggregationTemporality::Delta,
      ),
    ],
    samples: [
      OTLP::ProfileSample.new(
        stack_index: 1,
        values: [42_000_000_i64, 12_i64],
        attribute_indices: [1],
        link_index: 1,
        timestamps_unix_nano: [1_700_000_050_000_000_000_u64],
      ),
    ],
    time_unix_nano: 1_700_000_050_000_000_000_u64,
    duration_nano: 10_000_000_000_u64,
    period_type: OTLP::ProfileValueType.new(type_strindex: 1, unit_strindex: 2),
    period: 10_000_000_i64,
    profile_id: OTLP.hex_to_bytes("00112233445566778899aabbccddeeff"),
    dropped_attributes_count: 1_u32,
    original_payload_format: "pprof",
    original_payload: Bytes[0x1F, 0x8B, 0x08],
    attribute_indices: [1],
  )

  OTLP::ProfilesData.new(
    resource_profiles: [
      OTLP::ResourceProfiles.new(
        resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "order-engine")]),
        scope_profiles: [
          OTLP::ScopeProfiles.new(
            scope: OTLP::InstrumentationScope.new("ebpf.profiler", "0.31.0"),
            profiles: [profile],
            schema_url: "https://opentelemetry.io/schemas/1.28.0",
          ),
        ],
        schema_url: "https://opentelemetry.io/schemas/1.28.0",
      ),
    ],
    dictionary: dict,
  )
end

describe "OTLP Profiles (v1development)" do
  it "round-trips full v0.31 ProfilesData through Protobuf, OTLP/JSON, and cross-format" do
    original = build_full_profiles_data

    proto = original.to_proto
    from_proto = OTLP::ProfilesData.from_proto(proto)
    from_proto.should eq(original)

    prof = from_proto.resource_profiles[0].scope_profiles[0].profiles[0]
    prof.profile_id_hex.should eq("00112233445566778899aabbccddeeff")
    from_proto.dictionary.link_table[1].trace_id_hex.should eq("abcdef0123456789abcdef0123456789")
    from_proto.dictionary.string_at(3).should eq("pg_query")

    json_str = original.to_otlp_json
    from_json = OTLP::ProfilesData.from_otlp_json(json_str)
    from_json.should eq(original)

    # Cross-format equivalence
    OTLP::ProfilesData.from_otlp_json(from_proto.to_otlp_json).should eq(original)
    OTLP::ProfilesData.from_proto(from_json.to_proto).should eq(original)
  end

  it "decodes legacy pre-v0.31 Protobuf profiles (location_indices + legacy KeyValue attribute_table) into stack_table" do
    # Construct legacy wire payload manually with ::Protobuf::FastWriter
    wire = Protobuf.encode_fast do |w|
      w.write_message(1) do       # ResourceProfiles
        w.write_message(2) do     # ScopeProfiles
          w.write_message(2) do   # Profile (legacy field numbers)
            w.write_message(1) do # sample_type
              w.write_int32_field(1, 1)
              w.write_int32_field(2, 2)
            end
            w.write_message(2) do                           # Sample (legacy)
              w.write_int32_field(1, 0, emit_default: true) # locations_start_index = 0
              w.write_int32_field(2, 2)                     # locations_length = 2
              w.write_packed_int64_field(3, [99_000_i64])   # value
              w.write_packed_int32_field(4, [0])            # attribute_indices
              w.write_int32_field(5, 1)                     # link_index
              w.write_packed_uint64_field(6, [1_700_000_060_000_000_000_u64])
            end
            w.write_packed_int32_field(3, [1, 2])                  # legacy location_indices
            w.write_uint64_field(4, 1_700_000_060_000_000_000_u64) # legacy time_nanos
            w.write_uint64_field(5, 5_000_000_000_u64)             # legacy duration_nanos
            w.write_message(6) do                                  # legacy period_type
              w.write_int32_field(1, 1)
              w.write_int32_field(2, 2)
            end
            w.write_int64_field(7, 1_000_000_i64)                                          # legacy period
            w.write_bytes_field(10, OTLP.hex_to_bytes("11223344556677889900aabbccddeeff")) # legacy profile_id
          end
        end
      end
      w.write_message(2) do    # ProfilesDictionary
        w.write_message(2) { } # location_table[0]
        w.write_message(2) { w.write_uint64_field(2, 0x1000_u64) }
        w.write_message(2) { w.write_uint64_field(2, 0x2000_u64) }
        w.write_message(4) { } # link_table[0]
        w.write_message(4) do
          w.write_bytes_field(1, OTLP.hex_to_bytes("deadbeefdeadbeefdeadbeefdeadbeef"))
          w.write_bytes_field(2, OTLP.hex_to_bytes("1111222233334444"))
        end
        ["", "cpu", "nanoseconds"].each { |s| w.write_string_field(5, s, emit_empty: true) }
        # Legacy KeyValue in attribute_table (field 1 is string key, not int32 key_strindex)
        w.write_message(6) do
          w.write_string_field(1, "thread.name")
          w.write_message(2) { w.write_string_field(1, "main-thread") }
        end
      end
    end

    decoded = OTLP::Protobuf.decode_profiles(wire)
    prof = decoded.resource_profiles[0].scope_profiles[0].profiles[0]
    prof.time_unix_nano.should eq(1_700_000_060_000_000_000_u64)
    prof.duration_nano.should eq(5_000_000_000_u64)
    prof.period.should eq(1_000_000_i64)
    prof.profile_id_hex.should eq("11223344556677889900aabbccddeeff")
    prof.samples.size.should eq(1)
    samp = prof.samples[0]
    samp.values.should eq([99_000_i64])
    samp.link_index.should eq(1)
    decoded.dictionary.stack_table[samp.stack_index].location_indices.should eq([1, 2])
    attr = decoded.dictionary.attribute_table[0]
    decoded.dictionary.string_at(attr.key_strindex).should eq("thread.name")
    attr.value.should eq(OTLP::AnyValue.new("main-thread"))

    # Re-encoding produces valid v0.31 wire format that round-trips identically
    reencoded = decoded.to_proto
    OTLP::ProfilesData.from_proto(reencoded).should eq(decoded)
  end

  it "decodes legacy pre-v0.31 OTLP/JSON profiles (locationIndices + locationsStartIndex/Length)" do
    payload = <<-JSON
    {
      "dictionary": {
        "stringTable": ["", "cpu", "nanoseconds", "main", "compute"],
        "functionTable": [
          {"nameStrindex": 0},
          {"nameStrindex": 3},
          {"nameStrindex": 4}
        ],
        "locationTable": [
          {"address": "0"},
          {"address": "4096", "line": [{"functionIndex": 1, "line": "10"}]},
          {"address": "8192", "line": [{"functionIndex": 2, "line": "42"}]}
        ],
        "linkTable": [
          {},
          {"traceId": "deadbeefdeadbeefdeadbeefdeadbeef", "spanId": "1111222233334444"}
        ],
        "attributeTable": [
          {"key": "env", "value": {"stringValue": "prod"}}
        ]
      },
      "resourceProfiles": [{
        "resource": {"attributes": [{"key": "service.name", "value": {"stringValue": "json-svc"}}]},
        "scopeProfiles": [{
          "profiles": [{
            "sampleType": [{"typeStrindex": 1, "unitStrindex": 2}],
            "locationIndices": [1, 2],
            "timeNanos": "1700000060000000000",
            "durationNanos": "5000000000",
            "sample": [{
              "locationsStartIndex": 0,
              "locationsLength": 2,
              "value": ["99000"],
              "linkIndex": 1
            }]
          }]
        }]
      }]
    }
    JSON

    decoded = OTLP::JSON.decode_profiles(payload)
    prof = decoded.resource_profiles[0].scope_profiles[0].profiles[0]
    prof.time_unix_nano.should eq(1_700_000_060_000_000_000_u64)
    prof.duration_nano.should eq(5_000_000_000_u64)
    samp = prof.samples[0]
    samp.values.should eq([99_000_i64])
    decoded.dictionary.stack_table[samp.stack_index].location_indices.should eq([1, 2])
    decoded.dictionary.string_at(decoded.dictionary.attribute_table[0].key_strindex).should eq("env")

    # Re-encode to v0.31 Protobuf & JSON and verify lossless round-trip
    OTLP::ProfilesData.from_proto(decoded.to_proto).should eq(decoded)
    OTLP::ProfilesData.from_otlp_json(decoded.to_otlp_json).should eq(decoded)
  end

  it "decodes v0.31 Protobuf profiles containing tag 7 comment_strindices without corrupting period or subsequent fields" do
    wire = Protobuf.encode_fast do |w|
      w.write_message(1) do     # ResourceProfiles
        w.write_message(2) do   # ScopeProfiles
          w.write_message(2) do # Profile (v0.31)
            w.write_message(1) do
              w.write_int32_field(1, 1)
              w.write_int32_field(2, 2)
            end
            w.write_message(2) do # Sample (v0.31)
              w.write_int32_field(1, 1)
              w.write_packed_int64_field(2, [42_i64])
            end
            w.write_fixed64_field(3, 1_710_000_500_000_000_000_u64)
            w.write_uint64_field(4, 5_000_000_000_u64)
            w.write_int64_field(6, 1_000_000_i64)
            w.write_packed_int32_field(7, [3]) # v0.31 comment_strindices (tag 7, WIRE_LEN)
            w.write_bytes_field(8, OTLP.hex_to_bytes("aabbccddeeff00112233445566778899"))
            w.write_uint32_field(9, 2_u32)
            w.write_string_field(10, "jfr")
          end
        end
      end
      w.write_message(2) do # ProfilesDictionary
        ["", "cpu", "nanoseconds", "perf comment"].each { |s| w.write_string_field(5, s, emit_empty: true) }
        w.write_message(7) { } # stack_table[0]
        w.write_message(7) { w.write_packed_int32_field(1, [1]) }
      end
    end

    decoded = OTLP::Protobuf.decode_profiles(wire)
    prof = decoded.resource_profiles[0].scope_profiles[0].profiles[0]
    prof.period.should eq(1_000_000_i64)
    prof.profile_id_hex.should eq("aabbccddeeff00112233445566778899")
    prof.dropped_attributes_count.should eq(2_u32)
    prof.original_payload_format.should eq("jfr")
    prof.samples[0].stack_index.should eq(1)
    prof.samples[0].values.should eq([42_i64])
  end
end
