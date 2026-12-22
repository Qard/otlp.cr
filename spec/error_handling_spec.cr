require "./spec_helper"

describe "OTLP Error Handling" do
  describe "Protobuf malformed and truncated inputs" do
    truncated_len = Bytes[0x0A, 0x50, 0x01, 0x02]
    invalid_wire = Bytes[0x0F] # field 1, wire type 7 (invalid)
    truncated_varint = Bytes[0x08, 0x80]

    it "raises OTLP::Error on malformed Traces, Metrics, Logs, Profiles, Export responses, and RpcStatus" do
      [truncated_len, invalid_wire, truncated_varint].each do |bad|
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_traces(bad) }
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_metrics(bad) }
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_logs(bad) }
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_profiles(bad) }
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_export_response(:traces, bad) }
        expect_raises(OTLP::Error) { OTLP::Protobuf.decode_rpc_status(bad) }
      end
    end

    it "raises OTLP::Error on invalid signal symbol for export responses" do
      expect_raises(OTLP::Error) { OTLP::Protobuf.encode_export_response(:unknown) }
      expect_raises(OTLP::Error) { OTLP::Protobuf.decode_export_response(:unknown, Bytes.empty) }
      expect_raises(OTLP::Error) { OTLP::JSON.encode_export_response(:unknown) }
      expect_raises(OTLP::Error) { OTLP::JSON.decode_export_response(:unknown, "{}") }
    end
  end

  describe "OTLP/JSON malformed inputs" do
    it "raises OTLP::Error on invalid JSON syntax or non-object roots" do
      ["", "{bad", "[]", "123", %("hello")].each do |bad|
        expect_raises(OTLP::Error) { OTLP::JSON.decode_traces(bad) }
        expect_raises(OTLP::Error) { OTLP::JSON.decode_metrics(bad) }
        expect_raises(OTLP::Error) { OTLP::JSON.decode_logs(bad) }
        expect_raises(OTLP::Error) { OTLP::JSON.decode_profiles(bad) }
        expect_raises(OTLP::Error) { OTLP::JSON.decode_export_response(:logs, bad) }
        expect_raises(OTLP::Error) { OTLP::JSON.decode_rpc_status(bad) }
      end
    end

    it "raises OTLP::Error on invalid field types, malformed integers, or invalid base64/hex" do
      expect_raises(OTLP::Error) do
        OTLP::JSON.decode_traces(%({"resourceSpans":"not-an-array"}))
      end
      expect_raises(OTLP::Error) do
        OTLP::JSON.decode_traces(%({"resourceSpans":[{"scopeSpans":[{"spans":[{"startTimeUnixNano":"not-a-number"}]}]}]}))
      end
      expect_raises(OTLP::Error) do
        OTLP::JSON.decode_traces(%({"resourceSpans":[{"scopeSpans":[{"spans":[{"traceId":"!!!not-hex-or-base64!!!"}]}]}]}))
      end
      expect_raises(OTLP::Error) do
        OTLP::JSON.decode_logs(%({"resourceLogs":[{"scopeLogs":[{"logRecords":[{"body":{"bytesValue":"***"}}]}]}]}))
      end
    end
  end
end
