require "./spec_helper"

describe "OTLP Common, Export Responses, and RpcStatus" do
  describe "hex helpers" do
    it "round-trips hex strings and raw bytes" do
      bytes = OTLP.hex_to_bytes("0102030405060708090A0b0c0d0e0f10")
      bytes.size.should eq(16)
      OTLP.bytes_to_hex(bytes).should eq("0102030405060708090a0b0c0d0e0f10")
      OTLP.hex_to_bytes("").should eq(Bytes.empty)
      OTLP.bytes_to_hex(Bytes.empty).should eq("")
    end

    it "raises OTLP::Error on invalid hex" do
      expect_raises(OTLP::Error) { OTLP.hex_to_bytes("abc") }
      expect_raises(OTLP::Error) { OTLP.hex_to_bytes("zzzz") }
    end
  end

  describe OTLP::AnyValue do
    it "preserves distinct variants and provides typed accessors" do
      empty = OTLP::AnyValue.empty
      empty_str = OTLP::AnyValue.new("")
      empty_bytes = OTLP::AnyValue.new(Bytes.empty)
      int_val = OTLP::AnyValue.new(1_i64)
      float_val = OTLP::AnyValue.new(1.0)
      bool_false = OTLP::AnyValue.new(false)
      raw_bytes = OTLP::AnyValue.new(Bytes[0xDE, 0xAD, 0xBE, 0xEF])
      arr_val = OTLP::AnyValue.new([OTLP::AnyValue.new("a"), OTLP::AnyValue.new(42_i64)])
      hash_val = OTLP::AnyValue.new({"k" => OTLP::AnyValue.new(true)})

      empty.empty?.should be_true
      empty_str.empty?.should be_false
      empty_bytes.empty?.should be_false

      empty.should_not eq(empty_str)
      empty.should_not eq(empty_bytes)
      empty_str.should_not eq(empty_bytes)
      int_val.should_not eq(float_val)
      bool_false.should_not eq(empty)

      empty_str.as_s?.should eq("")
      empty_str.as_i64?.should be_nil
      bool_false.as_bool?.should eq(false)
      int_val.as_i64?.should eq(1_i64)
      float_val.as_f64?.should eq(1.0)
      raw_bytes.as_bytes?.should eq(Bytes[0xDE, 0xAD, 0xBE, 0xEF])
      arr_val.as_a?.should eq([OTLP::AnyValue.new("a"), OTLP::AnyValue.new(42_i64)])
      hash_val.as_h?.should eq({"k" => OTLP::AnyValue.new(true)})
    end
  end

  describe "Export responses" do
    signals = {
      :traces   => {"rejectedSpans", "rejected_spans"},
      :metrics  => {"rejectedDataPoints", "rejected_data_points"},
      :logs     => {"rejectedLogRecords", "rejected_log_records"},
      :profiles => {"rejectedProfiles", "rejected_profiles"},
    }

    signals.each do |signal, (camel_key, snake_key)|
      it "round-trips Protobuf and OTLP/JSON export responses for :#{signal}" do
        # Full success (nil)
        proto_empty = OTLP::Protobuf.encode_export_response(signal, nil)
        proto_empty.should eq(Bytes.empty)
        OTLP::Protobuf.decode_export_response(signal, proto_empty).should be_nil

        json_empty = OTLP::JSON.encode_export_response(signal, nil)
        json_empty.should eq("{}")
        OTLP::JSON.decode_export_response(signal, json_empty).should be_nil

        # Partial success
        ps = OTLP::ExportPartialSuccess.new(rejected_count: 7_i64, error_message: "rate limited")

        proto_wire = OTLP::Protobuf.encode_export_response(signal, ps)
        OTLP::Protobuf.decode_export_response(signal, proto_wire).should eq(ps)

        json_wire = OTLP::JSON.encode_export_response(signal, ps)
        parsed = JSON.parse(json_wire)
        parsed["partialSuccess"][camel_key].as_s.should eq("7")
        parsed["partialSuccess"]["errorMessage"].as_s.should eq("rate limited")
        OTLP::JSON.decode_export_response(signal, json_wire).should eq(ps)

        # Snake_case decode interop
        snake_json = %({"partial_success":{"#{snake_key}":7,"error_message":"rate limited"}})
        OTLP::JSON.decode_export_response(signal, snake_json).should eq(ps)
      end
    end
  end

  describe OTLP::RpcStatus do
    it "round-trips Protobuf and OTLP/JSON with Protobuf::Any details and cross-format equivalence" do
      detail = Protobuf::Any.new(
        "type.googleapis.com/google.rpc.RetryInfo",
        Bytes[0x0A, 0x02, 0x08, 0x05],
      )
      status = OTLP::RpcStatus.new(
        code: OTLP::RpcStatus::CODE_RESOURCE_EXHAUSTED,
        message: "quota exceeded",
        details: [detail],
      )

      proto = status.to_proto
      from_proto = OTLP::RpcStatus.from_proto(proto)
      from_proto.should eq(status)

      json_str = status.to_otlp_json
      from_json = OTLP::RpcStatus.from_otlp_json(json_str)
      from_json.should eq(status)

      # Cross-format
      OTLP::RpcStatus.from_otlp_json(from_proto.to_otlp_json).should eq(status)
      OTLP::RpcStatus.from_proto(from_json.to_proto).should eq(status)
    end
  end
end
