require "./spec_helper"

private def build_full_traces_data : OTLP::TracesData
  all_any_values = [
    OTLP::KeyValue.new("str.normal", "hello"),
    OTLP::KeyValue.new("str.empty", ""),
    OTLP::KeyValue.new("val.unset", OTLP::AnyValue.empty),
    OTLP::KeyValue.new("bool.true", true),
    OTLP::KeyValue.new("bool.false", false),
    OTLP::KeyValue.new("int.pos", 42_i64),
    OTLP::KeyValue.new("int.zero", 0_i64),
    OTLP::KeyValue.new("int.neg", -9_000_000_000_000_i64),
    OTLP::KeyValue.new("double.val", 3.14159),
    OTLP::KeyValue.new("double.zero", 0.0),
    OTLP::KeyValue.new("bytes.raw", Bytes[0x00, 0x01, 0xFE, 0xFF]),
    OTLP::KeyValue.new("bytes.empty", Bytes.empty),
    OTLP::KeyValue.new("arr.nested", [
      OTLP::AnyValue.new("x"),
      OTLP::AnyValue.new(7_i64),
      OTLP::AnyValue.empty,
      OTLP::AnyValue.new([OTLP::AnyValue.new(true), OTLP::AnyValue.new(Bytes[0xAB])]),
    ]),
    OTLP::KeyValue.new("arr.empty", [] of OTLP::AnyValue),
    OTLP::KeyValue.new("kv.nested", {
      "inner.str" => OTLP::AnyValue.new("v"),
      "inner.map" => OTLP::AnyValue.new({"deep" => OTLP::AnyValue.new(99_i64)}),
    }),
    OTLP::KeyValue.new("kv.empty", {} of String => OTLP::AnyValue),
  ]

  span1 = OTLP::Span.new(
    trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
    span_id: OTLP.hex_to_bytes("aabbccddeeff0011"),
    trace_state: "vendor1=val1,vendor2=val2",
    parent_span_id: OTLP.hex_to_bytes("1122334455667788"),
    flags: 0x101_u32,
    name: "gen_ai.chat",
    kind: OTLP::SpanKind::Client,
    start_time_unix_nano: 1_700_000_000_000_000_000_u64,
    end_time_unix_nano: 1_700_000_000_250_000_000_u64,
    attributes: all_any_values,
    dropped_attributes_count: 2_u32,
    events: [
      OTLP::SpanEvent.new(
        time_unix_nano: 1_700_000_000_100_000_000_u64,
        name: "exception",
        attributes: [OTLP::KeyValue.new("exception.type", "RateLimitError")],
        dropped_attributes_count: 1_u32,
      ),
    ],
    dropped_events_count: 1_u32,
    links: [
      OTLP::SpanLink.new(
        trace_id: OTLP.hex_to_bytes("ffeeddccbbaa99887766554433221100"),
        span_id: OTLP.hex_to_bytes("9988776655443322"),
        trace_state: "linked=1",
        attributes: [OTLP::KeyValue.new("link.role", "retry")],
        dropped_attributes_count: 2_u32,
        flags: 0x01_u32,
      ),
    ],
    dropped_links_count: 3_u32,
    status: OTLP::SpanStatus.new(message: "rate limit exceeded", code: OTLP::StatusCode::Error),
  )

  span2 = OTLP::Span.new(
    trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
    span_id: OTLP.hex_to_bytes("2233445566778899"),
    name: "db.query",
    kind: OTLP::SpanKind::Internal,
    start_time_unix_nano: 1_700_000_000_010_000_000_u64,
    end_time_unix_nano: 1_700_000_000_020_000_000_u64,
    status: nil,
  )

  OTLP::TracesData.new([
    OTLP::ResourceSpans.new(
      resource: OTLP::Resource.new(
        attributes: [
          OTLP::KeyValue.new("service.name", "llm-gateway"),
          OTLP::KeyValue.new("process.pid", 4242_i64),
        ],
        dropped_attributes_count: 1_u32,
        entity_refs: [
          OTLP::EntityRef.new(
            schema_url: "https://opentelemetry.io/schemas/1.28.0",
            type: "service",
            id_keys: ["service.name"],
            description_keys: ["process.pid"],
          ),
        ],
      ),
      scope_spans: [
        OTLP::ScopeSpans.new(
          scope: OTLP::InstrumentationScope.new(
            name: "acme.ai",
            version: "1.2.3",
            attributes: [OTLP::KeyValue.new("scope.flag", true)],
            dropped_attributes_count: 1_u32,
          ),
          spans: [span1],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
        OTLP::ScopeSpans.new(
          scope: OTLP::InstrumentationScope.new("acme.db", "0.9.0"),
          spans: [span2],
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
    OTLP::ResourceSpans.new(
      resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "worker")]),
      scope_spans: [
        OTLP::ScopeSpans.new(spans: [
          OTLP::Span.new(
            trace_id: OTLP.hex_to_bytes("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
            span_id: OTLP.hex_to_bytes("bbbbbbbbbbbbbbbb"),
            name: "job.run",
            kind: OTLP::SpanKind::Consumer,
            status: OTLP::SpanStatus.new(code: OTLP::StatusCode::Ok),
          ),
        ]),
      ],
    ),
  ])
end

describe "OTLP Traces" do
  it "round-trips full TracesData through Protobuf, OTLP/JSON, and cross-format" do
    original = build_full_traces_data

    # Protobuf round-trip
    proto = original.to_proto
    from_proto = OTLP::TracesData.from_proto(proto)
    from_proto.should eq(original)

    # Check convenience hex getters
    s0 = from_proto.resource_spans[0].scope_spans[0].spans[0]
    s0.trace_id_hex.should eq("0102030405060708090a0b0c0d0e0f10")
    s0.span_id_hex.should eq("aabbccddeeff0011")
    s0.parent_span_id_hex.should eq("1122334455667788")

    # OTLP/JSON round-trip
    json_str = original.to_otlp_json
    parsed = JSON.parse(json_str)
    json_span = parsed["resourceSpans"][0]["scopeSpans"][0]["spans"][0]
    json_span["traceId"].as_s.should eq("0102030405060708090a0b0c0d0e0f10")
    json_span["startTimeUnixNano"].as_s.should eq("1700000000000000000")

    from_json = OTLP::TracesData.from_otlp_json(json_str)
    from_json.should eq(original)

    # Cross-format equivalence
    OTLP::TracesData.from_otlp_json(from_proto.to_otlp_json).should eq(original)
    OTLP::TracesData.from_proto(from_json.to_proto).should eq(original)
  end

  it "decodes OTLP/JSON with snake_case keys, string enums, numeric timestamps, and base64 IDs" do
    tid = OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10")
    sid = OTLP.hex_to_bytes("aabbccddeeff0011")
    psid = OTLP.hex_to_bytes("1122334455667788")

    payload = <<-JSON
    {
      "resource_spans": [{
        "resource": {
          "attributes": [{"key": "service.name", "value": {"string_value": "interop-svc"}}],
          "dropped_attributes_count": 2
        },
        "schema_url": "https://opentelemetry.io/schemas/1.28.0",
        "scope_spans": [{
          "scope": {"name": "s", "version": "1.0"},
          "spans": [{
            "trace_id": "#{Base64.strict_encode(tid)}",
            "span_id": "#{Base64.strict_encode(sid)}",
            "parent_span_id": "#{Base64.strict_encode(psid)}",
            "name": "rpc.call",
            "kind": "SPAN_KIND_SERVER",
            "start_time_unix_nano": 1700000000000000000,
            "end_time_unix_nano": 1700000000005000000,
            "status": {"code": "STATUS_CODE_ERROR", "message": "boom"}
          }]
        }]
      }]
    }
    JSON

    decoded = OTLP::JSON.decode_traces(payload)
    sp = decoded.resource_spans[0].scope_spans[0].spans[0]
    sp.trace_id.should eq(tid)
    sp.span_id.should eq(sid)
    sp.parent_span_id.should eq(psid)
    sp.kind.should eq(OTLP::SpanKind::Server)
    sp.start_time_unix_nano.should eq(1_700_000_000_000_000_000_u64)
    sp.end_time_unix_nano.should eq(1_700_000_000_005_000_000_u64)
    sp.status.should eq(OTLP::SpanStatus.new("boom", OTLP::StatusCode::Error))
  end

  it "round-trips IEEE 754 NaN, Infinity, and -Infinity in AnyValue across Protobuf and OTLP/JSON" do
    traces = OTLP::TracesData.new([
      OTLP::ResourceSpans.new(
        scope_spans: [
          OTLP::ScopeSpans.new(
            spans: [
              OTLP::Span.new(
                name: "special-floats",
                attributes: [
                  OTLP::KeyValue.new("nan", Float64::NAN),
                  OTLP::KeyValue.new("pos_inf", Float64::INFINITY),
                  OTLP::KeyValue.new("neg_inf", -Float64::INFINITY),
                ],
              ),
            ],
          ),
        ],
      ),
    ])

    from_proto = OTLP::TracesData.from_proto(traces.to_proto)
    from_proto.should eq(traces)

    from_json = OTLP::TracesData.from_otlp_json(traces.to_otlp_json.to_slice)
    from_json.should eq(traces)

    attrs = from_json.resource_spans[0].scope_spans[0].spans[0].attributes
    attrs[0].value.as_f64.nan?.should be_true
    attrs[1].value.as_f64.should eq(Float64::INFINITY)
    attrs[2].value.as_f64.should eq(-Float64::INFINITY)
  end
end
