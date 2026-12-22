require "./spec_helper"

private def build_full_logs_data : OTLP::LogsData
  OTLP::LogsData.new([
    OTLP::ResourceLogs.new(
      resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "audit")]),
      scope_logs: [
        OTLP::ScopeLogs.new(
          scope: OTLP::InstrumentationScope.new("audit.events", "2.0"),
          log_records: [
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_001_000_000_000_u64,
              observed_time_unix_nano: 1_700_000_001_000_500_000_u64,
              severity_number: OTLP::SeverityNumber::Warn3,
              severity_text: "WARN3",
              body: OTLP::AnyValue.new({
                "attempts" => OTLP::AnyValue.new(5_i64),
                "locked"   => OTLP::AnyValue.new(true),
                "payload"  => OTLP::AnyValue.new(Bytes[0xCA, 0xFE]),
              }),
              attributes: [
                OTLP::KeyValue.new("user.id", "u-123"),
                OTLP::KeyValue.new("empty.str", ""),
              ],
              dropped_attributes_count: 4_u32,
              flags: 1_u32,
              trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
              span_id: OTLP.hex_to_bytes("1122334455667788"),
              event_name: "user.login.failed",
            ),
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_002_000_000_000_u64,
              severity_number: OTLP::SeverityNumber::Fatal4,
              body: OTLP::AnyValue.new("crash"),
            ),
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_003_000_000_000_u64,
              severity_number: OTLP::SeverityNumber::Trace,
              body: nil,
            ),
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_004_000_000_000_u64,
              severity_number: OTLP::SeverityNumber::Info2,
              body: OTLP::AnyValue.empty,
            ),
          ],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
  ])
end

describe "OTLP Logs" do
  it "round-trips LogsData through Protobuf, OTLP/JSON, and cross-format" do
    original = build_full_logs_data

    proto = original.to_proto
    from_proto = OTLP::LogsData.from_proto(proto)
    from_proto.should eq(original)

    r0 = from_proto.resource_logs[0].scope_logs[0].log_records[0]
    r0.trace_id_hex.should eq("0102030405060708090a0b0c0d0e0f10")
    r0.span_id_hex.should eq("1122334455667788")

    json_str = original.to_otlp_json
    from_json = OTLP::LogsData.from_otlp_json(json_str)
    from_json.should eq(original)

    # Cross-format equivalence
    OTLP::LogsData.from_otlp_json(from_proto.to_otlp_json).should eq(original)
    OTLP::LogsData.from_proto(from_json.to_proto).should eq(original)
  end

  it "decodes all SeverityNumber string names and snake_case keys in OTLP/JSON" do
    payload = <<-JSON
    {
      "resource_logs": [{
        "scope_logs": [{
          "log_records": [
            {"severity_number": "SEVERITY_NUMBER_TRACE2", "body": {"string_value": "t2"}},
            {"severity_number": "SEVERITY_NUMBER_DEBUG4", "body": {"string_value": "d4"}},
            {"severity_number": "SEVERITY_NUMBER_WARN3", "event_name": "evt", "body": {"string_value": "w3"}},
            {"severity_number": "SEVERITY_NUMBER_ERROR2", "body": {"string_value": "e2"}},
            {"severity_number": "SEVERITY_NUMBER_FATAL4", "body": {"string_value": "f4"}}
          ]
        }]
      }]
    }
    JSON

    decoded = OTLP::JSON.decode_logs(payload)
    recs = decoded.resource_logs[0].scope_logs[0].log_records
    recs.map(&.severity_number).should eq([
      OTLP::SeverityNumber::Trace2,
      OTLP::SeverityNumber::Debug4,
      OTLP::SeverityNumber::Warn3,
      OTLP::SeverityNumber::Error2,
      OTLP::SeverityNumber::Fatal4,
    ])
    recs[2].event_name.should eq("evt")
  end
end
