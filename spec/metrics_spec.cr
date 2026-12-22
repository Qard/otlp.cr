require "./spec_helper"

private def build_full_metrics_data : OTLP::MetricsData
  ex_double = OTLP::Exemplar.new(
    filtered_attributes: [OTLP::KeyValue.new("http.route", "/pay")],
    time_unix_nano: 1_700_000_000_500_000_000_u64,
    value: 0.42,
    span_id: OTLP.hex_to_bytes("1122334455667788"),
    trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
  )
  ex_int = OTLP::Exemplar.new(
    filtered_attributes: [OTLP::KeyValue.new("retry", true)],
    time_unix_nano: 1_700_000_000_600_000_000_u64,
    value: -7_i64,
    span_id: OTLP.hex_to_bytes("aabbccddeeff0011"),
    trace_id: OTLP.hex_to_bytes("ffeeddccbbaa99887766554433221100"),
  )
  ex_zero_int = OTLP::Exemplar.new(
    time_unix_nano: 1_700_000_000_700_000_000_u64,
    value: 0_i64,
  )

  gauge = OTLP::Metric.new(
    name: "system.cpu.utilization",
    description: "CPU usage",
    unit: "1",
    data: OTLP::Gauge.new([
      OTLP::NumberDataPoint.new(
        attributes: [OTLP::KeyValue.new("cpu", 0_i64)],
        start_time_unix_nano: 1_700_000_000_000_000_000_u64,
        time_unix_nano: 1_700_000_001_000_000_000_u64,
        value: 0.73,
        exemplars: [ex_double, ex_int],
        flags: 1_u32,
      ),
      OTLP::NumberDataPoint.new(
        attributes: [OTLP::KeyValue.new("cpu", 1_i64)],
        time_unix_nano: 1_700_000_001_000_000_000_u64,
        value: 0.0,
      ),
    ]),
    metadata: [OTLP::KeyValue.new("owner", "infra")],
  )

  sum = OTLP::Metric.new(
    name: "http.server.requests",
    description: "Total requests",
    unit: "{request}",
    data: OTLP::Sum.new(
      data_points: [
        OTLP::NumberDataPoint.new(
          attributes: [OTLP::KeyValue.new("method", "GET")],
          start_time_unix_nano: 1_700_000_000_000_000_000_u64,
          time_unix_nano: 1_700_000_001_000_000_000_u64,
          value: 42_i64,
          exemplars: [ex_zero_int],
        ),
        OTLP::NumberDataPoint.new(
          attributes: [OTLP::KeyValue.new("method", "HEAD")],
          time_unix_nano: 1_700_000_001_000_000_000_u64,
          value: 0_i64,
        ),
      ],
      aggregation_temporality: OTLP::AggregationTemporality::Cumulative,
      is_monotonic: true,
    ),
  )

  histogram = OTLP::Metric.new(
    name: "http.server.request.duration",
    unit: "s",
    data: OTLP::Histogram.new(
      data_points: [
        OTLP::HistogramDataPoint.new(
          attributes: [OTLP::KeyValue.new("status", 200_i64)],
          start_time_unix_nano: 1_700_000_000_000_000_000_u64,
          time_unix_nano: 1_700_000_001_000_000_000_u64,
          count: 10_u64,
          sum: 1.5,
          bucket_counts: [2_u64, 5_u64, 3_u64],
          explicit_bounds: [0.05, 0.25],
          exemplars: [ex_double],
          flags: 0_u32,
          min: 0.0,
          max: 0.9,
        ),
        # Point with optional sum/min/max omitted (nil)
        OTLP::HistogramDataPoint.new(
          time_unix_nano: 1_700_000_002_000_000_000_u64,
          count: 0_u64,
          sum: nil,
          min: nil,
          max: nil,
        ),
      ],
      aggregation_temporality: OTLP::AggregationTemporality::Delta,
    ),
  )

  exp_histogram = OTLP::Metric.new(
    name: "http.server.duration.exp",
    description: "Exponential latency histogram",
    unit: "s",
    data: OTLP::ExponentialHistogram.new(
      data_points: [
        OTLP::ExponentialHistogramDataPoint.new(
          attributes: [OTLP::KeyValue.new("method", "POST")],
          start_time_unix_nano: 1_700_000_000_000_000_000_u64,
          time_unix_nano: 1_700_000_001_000_000_000_u64,
          count: 15_u64,
          sum: 4.75,
          scale: -2,
          zero_count: 2_u64,
          positive: OTLP::ExponentialHistogramBuckets.new(offset: -5, bucket_counts: [1_u64, 4_u64, 6_u64]),
          negative: OTLP::ExponentialHistogramBuckets.new(offset: -3, bucket_counts: [2_u64]),
          flags: 1_u32,
          exemplars: [ex_double],
          min: 0.01,
          max: 1.8,
          zero_threshold: 0.001,
        ),
      ],
      aggregation_temporality: OTLP::AggregationTemporality::Delta,
    ),
    metadata: [OTLP::KeyValue.new("owner", "payments-team")],
  )

  summary = OTLP::Metric.new(
    name: "rpc.latency.summary",
    unit: "ms",
    data: OTLP::Summary.new([
      OTLP::SummaryDataPoint.new(
        attributes: [OTLP::KeyValue.new("rpc.service", "Billing")],
        start_time_unix_nano: 1_700_000_000_000_000_000_u64,
        time_unix_nano: 1_700_000_001_000_000_000_u64,
        count: 100_u64,
        sum: 2500.0,
        quantile_values: [
          OTLP::QuantileValue.new(0.5, 20.0),
          OTLP::QuantileValue.new(0.99, 120.5),
        ],
        flags: 2_u32,
      ),
    ]),
  )

  OTLP::MetricsData.new([
    OTLP::ResourceMetrics.new(
      resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "checkout")]),
      scope_metrics: [
        OTLP::ScopeMetrics.new(
          scope: OTLP::InstrumentationScope.new("checkout.metrics", "2.1.0"),
          metrics: [gauge, sum, histogram, exp_histogram, summary],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
  ])
end

describe "OTLP Metrics" do
  it "round-trips all 5 metric types through Protobuf, OTLP/JSON, and cross-format preserving Int64 vs Float64 and optional presence" do
    original = build_full_metrics_data

    # Protobuf round-trip
    proto = original.to_proto
    from_proto = OTLP::MetricsData.from_proto(proto)
    from_proto.should eq(original)

    # Verify strict Int64 vs Float64 preservation on NumberDataPoint and Exemplar
    metrics = from_proto.resource_metrics[0].scope_metrics[0].metrics
    gauge_dps = metrics[0].data.as(OTLP::Gauge).data_points
    gauge_dps[0].value.should be_a(Float64)
    gauge_dps[0].exemplars[0].value.should be_a(Float64)
    gauge_dps[0].exemplars[1].value.should be_a(Int64)
    gauge_dps[0].exemplars[1].value.should eq(-7_i64)

    sum_dps = metrics[1].data.as(OTLP::Sum).data_points
    sum_dps[0].value.should be_a(Int64)
    sum_dps[1].value.should be_a(Int64)
    sum_dps[0].exemplars[0].value.should be_a(Int64)

    hist_dps = metrics[2].data.as(OTLP::Histogram).data_points
    hist_dps[0].min.should eq(0.0)
    hist_dps[1].sum.should be_nil
    hist_dps[1].min.should be_nil
    hist_dps[1].max.should be_nil

    # OTLP/JSON round-trip
    json_str = original.to_otlp_json
    from_json = OTLP::MetricsData.from_otlp_json(json_str)
    from_json.should eq(original)

    # Cross-format equivalence
    OTLP::MetricsData.from_otlp_json(from_proto.to_otlp_json).should eq(original)
    OTLP::MetricsData.from_proto(from_json.to_proto).should eq(original)
  end

  it "decodes OTLP/JSON with snake_case and string temporality enums" do
    payload = <<-JSON
    {
      "resource_metrics": [{
        "scope_metrics": [{
          "metrics": [{
            "name": "jobs.completed",
            "sum": {
              "aggregation_temporality": "AGGREGATION_TEMPORALITY_DELTA",
              "is_monotonic": true,
              "data_points": [{
                "time_unix_nano": "1700000001000000000",
                "as_int": "123"
              }]
            }
          }]
        }]
      }]
    }
    JSON

    decoded = OTLP::JSON.decode_metrics(payload)
    sum = decoded.resource_metrics[0].scope_metrics[0].metrics[0].data.as(OTLP::Sum)
    sum.aggregation_temporality.should eq(OTLP::AggregationTemporality::Delta)
    sum.is_monotonic?.should be_true
    sum.data_points[0].value.should eq(123_i64)
    sum.data_points[0].value.should be_a(Int64)
  end

  it "decodes unpacked repeated fields in Protobuf and handles special floats and UInt64::MAX" do
    # Build a HistogramDataPoint with unpacked bucket_counts (field 6, WIRE_FIXED64)
    # and unpacked explicit_bounds (field 7, WIRE_FIXED64).
    wire = Protobuf.encode_fast do |w|
      w.write_message(1) do     # ResourceMetrics
        w.write_message(2) do   # ScopeMetrics
          w.write_message(2) do # Metric
            w.write_string_field(1, "unpacked.hist")
            w.write_message(9) do   # Histogram
              w.write_message(1) do # HistogramDataPoint
                w.write_fixed64_field(3, UInt64::MAX)
                w.write_fixed64_field(4, 3_u64)
                w.write_fixed64_field(6, 1_u64)
                w.write_fixed64_field(6, 2_u64)
                w.write_double_field(7, 0.5)
                w.write_double_field(7, Float64::INFINITY)
              end
            end
          end
        end
      end
    end

    decoded = OTLP::Protobuf.decode_metrics(wire)
    dp = decoded.resource_metrics[0].scope_metrics[0].metrics[0].data.as(OTLP::Histogram).data_points[0]
    dp.time_unix_nano.should eq(UInt64::MAX)
    dp.bucket_counts.should eq([1_u64, 2_u64])
    dp.explicit_bounds.should eq([0.5, Float64::INFINITY])

    # Round-trip through OTLP/JSON (including Bytes input)
    json_bytes = decoded.to_otlp_json.to_slice
    from_json = OTLP::MetricsData.from_otlp_json(json_bytes)
    from_json.should eq(decoded)
  end

  it "round-trips empty payloads across all 4 signals and RpcStatus" do
    OTLP::TracesData.from_proto(OTLP::TracesData.new.to_proto).should eq(OTLP::TracesData.new)
    OTLP::TracesData.from_otlp_json(OTLP::TracesData.new.to_otlp_json.to_slice).should eq(OTLP::TracesData.new)

    OTLP::MetricsData.from_proto(OTLP::MetricsData.new.to_proto).should eq(OTLP::MetricsData.new)
    OTLP::MetricsData.from_otlp_json(OTLP::MetricsData.new.to_otlp_json.to_slice).should eq(OTLP::MetricsData.new)

    OTLP::LogsData.from_proto(OTLP::LogsData.new.to_proto).should eq(OTLP::LogsData.new)
    OTLP::LogsData.from_otlp_json(OTLP::LogsData.new.to_otlp_json.to_slice).should eq(OTLP::LogsData.new)

    OTLP::ProfilesData.from_proto(OTLP::ProfilesData.new.to_proto).should eq(OTLP::ProfilesData.new)
    OTLP::ProfilesData.from_otlp_json(OTLP::ProfilesData.new.to_otlp_json.to_slice).should eq(OTLP::ProfilesData.new)

    OTLP::RpcStatus.from_proto(OTLP::RpcStatus.new.to_proto).should eq(OTLP::RpcStatus.new)
    OTLP::RpcStatus.from_otlp_json(OTLP::RpcStatus.new.to_otlp_json.to_slice).should eq(OTLP::RpcStatus.new)
  end
end
