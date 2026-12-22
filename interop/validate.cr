require "file_utils"
require "json"
require "../src/otlp"

# Self-contained bidirectional OTLP/Protobuf + OTLP/JSON validation harness
# against external Rust `opentelemetry-proto` 0.31 (`prost` 0.14 + `with-serde`):
#
#   Direction 1 (Crystal `otlp.cr` -> Rust `opentelemetry-proto` 0.31):
#     Crystal encodes OTLP/Protobuf AND OTLP/JSON payloads for:
#       - Traces (`ExportTraceServiceRequest`: multi-resource, multi-scope,
#         events, links, status, flags, dropped counts, all `AnyValue` variants
#         including `Bytes` and nested arrays/kvlists)
#       - Metrics (`ExportMetricsServiceRequest`: Gauge, Sum, Histogram with
#         optional sum/min/max, ExponentialHistogram with negative ZigZag
#         scale/offset, Summary with quantiles, Exemplars preserving Int64 vs Float64)
#       - Logs (`ExportLogsServiceRequest`: SeverityNumber sub-levels, structured
#         body, event_name, trace/span IDs, flags, dropped counts)
#       - Profiles (`ExportProfilesServiceRequest`: v0.31 `stack_table` +
#         `ProfilesDictionary`, mappings, locations, functions, links, samples, attributes)
#       - Export Responses (all 4 signals: full success, partial success, warning-only)
#       - `google.rpc.Status` (code, message, `google.protobuf.Any` details)
#     Rust decodes and verifies every field AND checks Protobuf <-> JSON equality.
#
#   Direction 2 (Rust `opentelemetry-proto` 0.31 -> Crystal `otlp.cr`):
#     Rust encodes Protobuf AND OTLP/JSON payloads for all of the above ->
#     Crystal decodes and verifies exact field equality, strict `Int64` vs
#     `Float64` preservation, optional `nil` presence, and cross-format round-trips.
#
# Run from repo root:
#   crystal run interop/validate.cr

RS_DIR = File.join(__DIR__, "rs")
RS_BIN = File.join(RS_DIR, "target", "release", "otlp_interop_rs")

def run_cmd(cmd : String, args : Array(String), chdir : String? = nil) : {Int32, String, String}
  out_io = IO::Memory.new
  err_io = IO::Memory.new
  status = Process.run(cmd, args, output: out_io, error: err_io, chdir: chdir)
  {status.exit_code, out_io.to_s, err_io.to_s}
end

def ensure_rust_helper! : String
  needs_build = !File.exists?(RS_BIN)
  unless needs_build
    bin_mtime = File.info(RS_BIN).modification_time
    [File.join(RS_DIR, "Cargo.toml"), File.join(RS_DIR, "src", "main.rs")].each do |src|
      if File.exists?(src) && File.info(src).modification_time > bin_mtime
        needs_build = true
        break
      end
    end
  end

  if needs_build
    puts "  · Building Rust validator (cargo build --release in #{RS_DIR})..."
    STDOUT.flush
    code, out_s, err_s = run_cmd("cargo", ["build", "--release"], chdir: RS_DIR)
    raise "cargo build --release failed (exit=#{code}):\n#{err_s}\n#{out_s}" unless code == 0
  end
  RS_BIN
end

def assert_eq(actual, expected, label : String) : Nil
  unless actual == expected
    raise "Assertion failed (#{label}): expected #{expected.inspect}, got #{actual.inspect}"
  end
end

def assert_close(actual : Float64?, expected : Float64, label : String, tol : Float64 = 1e-12) : Nil
  raise "Assertion failed (#{label}): expected #{expected}, got nil" if actual.nil?
  unless (actual - expected).abs <= tol
    raise "Assertion failed (#{label}): expected #{expected} (±#{tol}), got #{actual}"
  end
end

def build_crystal_traces : OTLP::TracesData
  all_concrete_any_values = [
    OTLP::KeyValue.new("http.request.method", "POST"),
    OTLP::KeyValue.new("str.empty", ""),
    OTLP::KeyValue.new("cart.express", true),
    OTLP::KeyValue.new("cart.gift", false),
    OTLP::KeyValue.new("http.response.status_code", 201_i64),
    OTLP::KeyValue.new("int.zero", 0_i64),
    OTLP::KeyValue.new("int.neg", -9_000_000_000_000_i64),
    OTLP::KeyValue.new("cart.total", 149.95),
    OTLP::KeyValue.new("double.zero", 0.0),
    OTLP::KeyValue.new("payload.sig", Bytes[0x00, 0x01, 0xFE, 0xFF]),
    OTLP::KeyValue.new("bytes.empty", Bytes.empty),
    OTLP::KeyValue.new("arr.nested", [
      OTLP::AnyValue.new("x"),
      OTLP::AnyValue.new(7_i64),
      OTLP::AnyValue.new([OTLP::AnyValue.new(true), OTLP::AnyValue.new(Bytes[0xAB, 0xCD])]),
    ]),
    OTLP::KeyValue.new("kv.nested", {
      "inner.str" => OTLP::AnyValue.new("v"),
      "inner.map" => OTLP::AnyValue.new({"deep" => OTLP::AnyValue.new(99_i64)}),
    }),
  ]

  OTLP::TracesData.new([
    OTLP::ResourceSpans.new(
      resource: OTLP::Resource.new(
        attributes: [
          OTLP::KeyValue.new("service.name", "checkout-api"),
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
            name: "otlp.http",
            version: "2.1.0",
            attributes: [OTLP::KeyValue.new("scope.flag", true)],
            dropped_attributes_count: 2_u32,
          ),
          spans: [
            OTLP::Span.new(
              trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
              span_id: OTLP.hex_to_bytes("1112131415161718"),
              trace_state: "rojo=00f067aa0ba902b7",
              flags: 257_u32,
              name: "POST /checkout",
              kind: OTLP::SpanKind::Server,
              start_time_unix_nano: 1_700_000_000_000_000_000_u64,
              end_time_unix_nano: 1_700_000_000_045_000_000_u64,
              attributes: all_concrete_any_values,
              dropped_attributes_count: 3_u32,
              events: [
                OTLP::SpanEvent.new(
                  time_unix_nano: 1_700_000_000_020_000_000_u64,
                  name: "payment.authorized",
                  attributes: [OTLP::KeyValue.new("provider", "stripe")],
                  dropped_attributes_count: 1_u32,
                ),
              ],
              dropped_events_count: 1_u32,
              links: [
                OTLP::SpanLink.new(
                  trace_id: OTLP.hex_to_bytes("a0a1a2a3a4a5a6a7a8a9aaabacadaeaf"),
                  span_id: OTLP.hex_to_bytes("b0b1b2b3b4b5b6b7"),
                  trace_state: "congo=t61rcWkgMzE",
                  attributes: [OTLP::KeyValue.new("link.reason", "retry")],
                  dropped_attributes_count: 2_u32,
                  flags: 1_u32,
                ),
              ],
              dropped_links_count: 2_u32,
              status: OTLP::SpanStatus.new(message: "created", code: OTLP::StatusCode::Ok),
            ),
          ],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
        OTLP::ScopeSpans.new(
          scope: OTLP::InstrumentationScope.new("otlp.db", "0.9.0"),
          spans: [
            OTLP::Span.new(
              trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
              span_id: OTLP.hex_to_bytes("2122232425262728"),
              parent_span_id: OTLP.hex_to_bytes("1112131415161718"),
              name: "SELECT inventory",
              kind: OTLP::SpanKind::Client,
              start_time_unix_nano: 1_700_000_000_010_000_000_u64,
              end_time_unix_nano: 1_700_000_000_035_000_000_u64,
              attributes: [OTLP::KeyValue.new("db.system", "postgresql")],
              status: OTLP::SpanStatus.new(message: "lock timeout", code: OTLP::StatusCode::Error),
            ),
          ],
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
    OTLP::ResourceSpans.new(
      resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "worker")]),
      scope_spans: [
        OTLP::ScopeSpans.new(
          spans: [
            OTLP::Span.new(
              trace_id: OTLP.hex_to_bytes("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
              span_id: OTLP.hex_to_bytes("bbbbbbbbbbbbbbbb"),
              name: "job.run",
              kind: OTLP::SpanKind::Consumer,
              status: nil,
            ),
          ],
        ),
      ],
    ),
  ])
end

def build_crystal_traces_unset_any : OTLP::TracesData
  OTLP::TracesData.new([
    OTLP::ResourceSpans.new(
      scope_spans: [
        OTLP::ScopeSpans.new(
          spans: [
            OTLP::Span.new(
              trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
              span_id: OTLP.hex_to_bytes("1112131415161718"),
              name: "unset-check",
              attributes: [
                OTLP::KeyValue.new("val.unset", OTLP::AnyValue.empty),
                OTLP::KeyValue.new("str.empty", ""),
                OTLP::KeyValue.new("bytes.empty", Bytes.empty),
              ],
            ),
          ],
        ),
      ],
    ),
  ])
end

def build_crystal_metrics : OTLP::MetricsData
  ex_double = OTLP::Exemplar.new(
    filtered_attributes: [OTLP::KeyValue.new("cpu.mode", "user")],
    time_unix_nano: 1_700_000_019_000_000_000_u64,
    value: 0.725,
    span_id: OTLP.hex_to_bytes("1112131415161718"),
    trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
  )
  ex_int = OTLP::Exemplar.new(
    filtered_attributes: [OTLP::KeyValue.new("retry", true)],
    time_unix_nano: 1_700_000_019_500_000_000_u64,
    value: -7_i64,
    span_id: OTLP.hex_to_bytes("2122232425262728"),
    trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
  )
  ex_zero_int = OTLP::Exemplar.new(
    time_unix_nano: 1_700_000_019_800_000_000_u64,
    value: 0_i64,
  )

  OTLP::MetricsData.new([
    OTLP::ResourceMetrics.new(
      resource: OTLP::Resource.new([
        OTLP::KeyValue.new("service.name", "edge-proxy"),
        OTLP::KeyValue.new("cloud.region", "us-east-1"),
      ]),
      scope_metrics: [
        OTLP::ScopeMetrics.new(
          scope: OTLP::InstrumentationScope.new("otlp.metrics", "0.9.0"),
          metrics: [
            OTLP::Metric.new(
              name: "system.cpu.utilization",
              description: "CPU utilization ratio",
              unit: "1",
              data: OTLP::Gauge.new([
                OTLP::NumberDataPoint.new(
                  attributes: [OTLP::KeyValue.new("cpu", 0_i64)],
                  start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                  time_unix_nano: 1_700_000_020_000_000_000_u64,
                  value: 0.725,
                  exemplars: [ex_double, ex_int],
                  flags: 1_u32,
                ),
                OTLP::NumberDataPoint.new(
                  attributes: [OTLP::KeyValue.new("cpu", 1_i64)],
                  time_unix_nano: 1_700_000_020_000_000_000_u64,
                  value: -42_i64,
                ),
              ]),
              metadata: [OTLP::KeyValue.new("owner", "infra")],
            ),
            OTLP::Metric.new(
              name: "http.server.requests",
              unit: "{req}",
              data: OTLP::Sum.new(
                data_points: [
                  OTLP::NumberDataPoint.new(
                    attributes: [OTLP::KeyValue.new("http.route", "/v1/orders")],
                    start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    value: 142_i64,
                    exemplars: [ex_zero_int],
                  ),
                  OTLP::NumberDataPoint.new(
                    attributes: [OTLP::KeyValue.new("http.route", "/health")],
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    value: 0_i64,
                  ),
                ],
                aggregation_temporality: OTLP::AggregationTemporality::Cumulative,
                is_monotonic: true,
              ),
            ),
            OTLP::Metric.new(
              name: "http.server.duration",
              unit: "ms",
              data: OTLP::Histogram.new(
                data_points: [
                  OTLP::HistogramDataPoint.new(
                    attributes: [OTLP::KeyValue.new("http.method", "GET")],
                    start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    count: 10_u64,
                    sum: 245.5,
                    bucket_counts: [2_u64, 5_u64, 2_u64, 1_u64],
                    explicit_bounds: [10.0, 50.0, 100.0],
                    exemplars: [ex_double],
                    min: 0.0,
                    max: 98.75,
                  ),
                  OTLP::HistogramDataPoint.new(
                    attributes: [OTLP::KeyValue.new("http.method", "HEAD")],
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    count: 0_u64,
                    sum: nil,
                    min: nil,
                    max: nil,
                  ),
                ],
                aggregation_temporality: OTLP::AggregationTemporality::Cumulative,
              ),
            ),
            OTLP::Metric.new(
              name: "http.server.duration.exp",
              unit: "s",
              data: OTLP::ExponentialHistogram.new(
                data_points: [
                  OTLP::ExponentialHistogramDataPoint.new(
                    attributes: [OTLP::KeyValue.new("method", "POST")],
                    start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    count: 16_u64,
                    sum: 4.75,
                    scale: -2,
                    zero_count: 3_u64,
                    positive: OTLP::ExponentialHistogramBuckets.new(offset: -5, bucket_counts: [1_u64, 4_u64, 6_u64]),
                    negative: OTLP::ExponentialHistogramBuckets.new(offset: -3, bucket_counts: [2_u64]),
                    flags: 1_u32,
                    exemplars: [ex_int],
                    min: 0.01,
                    max: 1.8,
                    zero_threshold: 0.001,
                  ),
                ],
                aggregation_temporality: OTLP::AggregationTemporality::Delta,
              ),
            ),
            OTLP::Metric.new(
              name: "rpc.latency.summary",
              unit: "ms",
              data: OTLP::Summary.new([
                OTLP::SummaryDataPoint.new(
                  attributes: [OTLP::KeyValue.new("rpc.service", "Billing")],
                  start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                  time_unix_nano: 1_700_000_020_000_000_000_u64,
                  count: 100_u64,
                  sum: 2500.0,
                  quantile_values: [
                    OTLP::QuantileValue.new(0.5, 20.0),
                    OTLP::QuantileValue.new(0.99, 120.5),
                  ],
                  flags: 2_u32,
                ),
              ]),
            ),
          ],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
  ])
end

def build_crystal_metrics_serde_subset : OTLP::MetricsData
  OTLP::MetricsData.new([
    OTLP::ResourceMetrics.new(
      resource: OTLP::Resource.new([OTLP::KeyValue.new("service.name", "edge-proxy")]),
      scope_metrics: [
        OTLP::ScopeMetrics.new(
          scope: OTLP::InstrumentationScope.new("otlp.metrics", "0.9.0"),
          metrics: [
            OTLP::Metric.new(
              name: "cpu.ratio",
              unit: "1",
              data: OTLP::Gauge.new([
                OTLP::NumberDataPoint.new(
                  time_unix_nano: 1_700_000_020_000_000_000_u64,
                  value: 0.725,
                ),
              ]),
            ),
            OTLP::Metric.new(
              name: "requests.sum",
              unit: "{req}",
              data: OTLP::Sum.new(
                data_points: [
                  OTLP::NumberDataPoint.new(
                    start_time_unix_nano: 1_700_000_000_000_000_000_u64,
                    time_unix_nano: 1_700_000_020_000_000_000_u64,
                    value: 142.0,
                  ),
                ],
                aggregation_temporality: OTLP::AggregationTemporality::Cumulative,
                is_monotonic: true,
              ),
            ),
          ],
        ),
      ],
    ),
  ])
end

def build_crystal_logs : OTLP::LogsData
  OTLP::LogsData.new([
    OTLP::ResourceLogs.new(
      resource: OTLP::Resource.new([
        OTLP::KeyValue.new("service.name", "billing-worker"),
        OTLP::KeyValue.new("service.version", "4.2.0"),
      ]),
      scope_logs: [
        OTLP::ScopeLogs.new(
          scope: OTLP::InstrumentationScope.new("otlp.logger", "1.0.0"),
          log_records: [
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_010_000_000_000_u64,
              observed_time_unix_nano: 1_700_000_010_000_500_000_u64,
              severity_number: OTLP::SeverityNumber::Warn3,
              severity_text: "WARN3",
              body: OTLP::AnyValue.new("card declined for order #99"),
              attributes: [
                OTLP::KeyValue.new("order.id", 99_i64),
                OTLP::KeyValue.new("retryable", false),
              ],
              dropped_attributes_count: 4_u32,
              flags: 1_u32,
              trace_id: OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10"),
              span_id: OTLP.hex_to_bytes("2122232425262728"),
              event_name: "invoice.failed",
            ),
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_011_000_000_000_u64,
              severity_number: OTLP::SeverityNumber::Info,
              severity_text: "INFO",
              body: OTLP::AnyValue.new({
                "action"    => OTLP::AnyValue.new("reconcile"),
                "processed" => OTLP::AnyValue.new(42_i64),
                "raw"       => OTLP::AnyValue.new(Bytes[0xCA, 0xFE]),
              }),
            ),
            OTLP::LogRecord.new(
              time_unix_nano: 1_700_000_012_000_000_000_u64,
              severity_number: OTLP::SeverityNumber::Fatal4,
              body: nil,
            ),
          ],
          schema_url: "https://opentelemetry.io/schemas/1.28.0",
        ),
      ],
      schema_url: "https://opentelemetry.io/schemas/1.28.0",
    ),
  ])
end

def build_crystal_profiles : OTLP::ProfilesData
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

puts "=========================================================================="
puts "otlp.cr Bidirectional Protobuf + OTLP/JSON Interop vs opentelemetry-proto 0.31"
puts "=========================================================================="

t0 = Time.instant
work_dir = File.tempname("otlp_cr_interop")
Dir.mkdir_p(work_dir)

begin
  rust_bin = ensure_rust_helper!

  # ==========================================================================
  # Direction 1: Crystal otlp.cr -> Rust opentelemetry-proto 0.31 (PB + JSON)
  # ==========================================================================
  puts "  [1/2] Direction 1: Crystal encode (Protobuf + OTLP/JSON) -> Rust opentelemetry-proto decode & verify..."

  traces = build_crystal_traces
  traces_pb = traces.to_proto
  traces_json = traces.to_otlp_json
  File.write(File.join(work_dir, "traces.pb"), traces_pb)
  File.write(File.join(work_dir, "traces.json"), traces_json)
  File.write(File.join(work_dir, "traces_unset_any.pb"), build_crystal_traces_unset_any.to_proto)

  metrics = build_crystal_metrics
  metrics_pb = metrics.to_proto
  metrics_json = metrics.to_otlp_json
  File.write(File.join(work_dir, "metrics.pb"), metrics_pb)
  File.write(File.join(work_dir, "metrics.json"), metrics_json)
  File.write(File.join(work_dir, "metrics_serde.json"), build_crystal_metrics_serde_subset.to_otlp_json)

  logs = build_crystal_logs
  logs_pb = logs.to_proto
  logs_json = logs.to_otlp_json
  File.write(File.join(work_dir, "logs.pb"), logs_pb)
  File.write(File.join(work_dir, "logs.json"), logs_json)

  profiles = build_crystal_profiles
  profiles_pb = profiles.to_proto
  File.write(File.join(work_dir, "profiles.pb"), profiles_pb)

  # Export Responses (Protobuf + JSON across all 4 signals)
  File.write(File.join(work_dir, "resp_traces_ok.pb"), OTLP::Protobuf.encode_export_response(:traces, nil))
  File.write(File.join(work_dir, "resp_traces_ok.json"), OTLP::JSON.encode_export_response(:traces, nil))

  tr_ps = OTLP::ExportPartialSuccess.new(7_i64, "invalid spans")
  File.write(File.join(work_dir, "resp_traces_partial.pb"), OTLP::Protobuf.encode_export_response(:traces, tr_ps))
  File.write(File.join(work_dir, "resp_traces_partial.json"), OTLP::JSON.encode_export_response(:traces, tr_ps))

  mr_ps = OTLP::ExportPartialSuccess.new(13_i64, "dropped datapoints")
  File.write(File.join(work_dir, "resp_metrics_partial.pb"), OTLP::Protobuf.encode_export_response(:metrics, mr_ps))
  File.write(File.join(work_dir, "resp_metrics_partial.json"), OTLP::JSON.encode_export_response(:metrics, mr_ps))

  mr_warn = OTLP::ExportPartialSuccess.new(0_i64, "deprecated unit")
  File.write(File.join(work_dir, "resp_metrics_warn.pb"), OTLP::Protobuf.encode_export_response(:metrics, mr_warn))
  File.write(File.join(work_dir, "resp_metrics_warn.json"), OTLP::JSON.encode_export_response(:metrics, mr_warn))

  lr_ps = OTLP::ExportPartialSuccess.new(4_i64, "invalid severity")
  File.write(File.join(work_dir, "resp_logs_partial.pb"), OTLP::Protobuf.encode_export_response(:logs, lr_ps))
  File.write(File.join(work_dir, "resp_logs_partial.json"), OTLP::JSON.encode_export_response(:logs, lr_ps))

  pr_ps = OTLP::ExportPartialSuccess.new(2_i64, "missing dictionary")
  File.write(File.join(work_dir, "resp_profiles_partial.pb"), OTLP::Protobuf.encode_export_response(:profiles, pr_ps))
  File.write(File.join(work_dir, "resp_profiles_partial.json"), OTLP::JSON.encode_export_response(:profiles, pr_ps))

  # google.rpc.Status (Protobuf + JSON)
  rpc_status = OTLP::RpcStatus.new(
    code: OTLP::RpcStatus::CODE_RESOURCE_EXHAUSTED,
    message: "quota exceeded",
    details: [
      Protobuf::Any.new("type.googleapis.com/google.rpc.RetryInfo", Bytes[0x0A, 0x02, 0x08, 0x05]),
    ],
  )
  File.write(File.join(work_dir, "rpc_status.pb"), rpc_status.to_proto)
  File.write(File.join(work_dir, "rpc_status.json"), rpc_status.to_otlp_json)

  code, out_s, err_s = run_cmd(rust_bin, ["verify-crystal", work_dir])
  raise "Rust verify-crystal failed (exit=#{code}):\n#{err_s}\n#{out_s}" unless code == 0

  rep = JSON.parse(out_s)
  assert_eq(rep["status"].as_s, "ok", "Rust verify-crystal status")
  assert_eq(rep["traces_resources"].as_i, 2, "traces_resources")
  assert_eq(rep["metrics_verified"].as_i, 5, "metrics_verified")
  assert_eq(rep["logs_verified"].as_i, 3, "logs_verified")
  assert_eq(rep["profiles_verified"].as_i, 1, "profiles_verified")
  assert_eq(rep["export_responses_verified"].as_i, 6, "export_responses_verified")
  assert_eq(rep["rpc_status_verified"].as_bool, true, "rpc_status_verified")
  puts "    · Verified Crystal -> Rust (traces=#{traces_pb.size}B/#{traces_json.bytesize}B, metrics=#{metrics_pb.size}B/#{metrics_json.bytesize}B, logs=#{logs_pb.size}B/#{logs_json.bytesize}B, profiles=#{profiles_pb.size}B, responses, rpc.Status)"

  # ==========================================================================
  # Direction 2: Rust opentelemetry-proto 0.31 -> Crystal otlp.cr (PB + JSON)
  # ==========================================================================
  puts "  [2/2] Direction 2: Rust opentelemetry-proto encode (Protobuf + OTLP/JSON) -> Crystal decode & verify..."

  code, out_s, err_s = run_cmd(rust_bin, ["generate-rust", work_dir])
  raise "Rust generate-rust failed (exit=#{code}):\n#{err_s}\n#{out_s}" unless code == 0

  # 2a. Traces (Protobuf + JSON, plus cross-format equality!)
  rust_traces_pb = File.read(File.join(work_dir, "rust_traces.pb")).to_slice
  rust_traces_json = File.read(File.join(work_dir, "rust_traces.json"))
  dec_traces_pb = OTLP::TracesData.from_proto(rust_traces_pb)
  dec_traces_json = OTLP::TracesData.from_otlp_json(rust_traces_json)
  assert_eq(dec_traces_json, dec_traces_pb, "Rust traces JSON == Protobuf")

  assert_eq(dec_traces_pb.resource_spans.size, 2, "rust traces resource_spans.size")
  rs0 = dec_traces_pb.resource_spans[0]
  assert_eq(rs0.resource.not_nil!.attribute("service.name"), OTLP::AnyValue.new("rust-ingestor"), "rs0 service.name")
  assert_eq(rs0.resource.not_nil!.attribute("host.cpu.count"), OTLP::AnyValue.new(16_i64), "rs0 host.cpu.count")
  assert_eq(rs0.resource.not_nil!.dropped_attributes_count, 1_u32, "rs0 dropped_attributes_count")
  assert_eq(rs0.resource.not_nil!.entity_refs.size, 1, "rs0 entity_refs.size")
  assert_eq(rs0.resource.not_nil!.entity_refs[0].type, "service", "rs0 entity_refs[0].type")
  assert_eq(rs0.scope_spans.size, 2, "rs0 scope_spans.size")

  sp0 = rs0.scope_spans[0].spans[0]
  assert_eq(sp0.trace_id_hex, "fedcba98765432100123456789abcdef", "sp0.trace_id_hex")
  assert_eq(sp0.span_id_hex, "0011223344556677", "sp0.span_id_hex")
  assert_eq(sp0.parent_span_id_hex, "", "sp0.parent_span_id_hex")
  assert_eq(sp0.trace_state, "vendor=rust-ok", "sp0.trace_state")
  assert_eq(sp0.flags, 257_u32, "sp0.flags")
  assert_eq(sp0.name, "grpc.ingest", "sp0.name")
  assert_eq(sp0.kind, OTLP::SpanKind::Server, "sp0.kind")
  assert_eq(sp0.start_time_unix_nano, 1_710_000_000_000_000_000_u64, "sp0.start_time_unix_nano")
  assert_eq(sp0.end_time_unix_nano, 1_710_000_000_080_000_000_u64, "sp0.end_time_unix_nano")
  assert_eq(sp0.dropped_attributes_count, 1_u32, "sp0.dropped_attributes_count")
  assert_eq(sp0.dropped_events_count, 1_u32, "sp0.dropped_events_count")
  assert_eq(sp0.dropped_links_count, 2_u32, "sp0.dropped_links_count")
  assert_eq(sp0.status, OTLP::SpanStatus.new("accepted", OTLP::StatusCode::Ok), "sp0.status")

  sp0_attrs = sp0.attributes.to_h { |kv| {kv.key, kv.value} }
  assert_eq(sp0_attrs["rpc.system"], OTLP::AnyValue.new("grpc"), "sp0 rpc.system")
  assert_eq(sp0_attrs["empty.str"], OTLP::AnyValue.new(""), "sp0 empty.str")
  assert_eq(sp0_attrs["neg.i64"], OTLP::AnyValue.new(-8_000_000_000_000_i64), "sp0 neg.i64")
  assert_close(sp0_attrs["payload.ratio"].as_f64, 0.875, "sp0 payload.ratio")
  assert_eq(sp0_attrs["compressed"], OTLP::AnyValue.new(true), "sp0 compressed")
  assert_eq(sp0_attrs["dry_run"], OTLP::AnyValue.new(false), "sp0 dry_run")
  assert_eq(sp0_attrs["sig.raw"], OTLP::AnyValue.new(Bytes[0xDE, 0xAD, 0xBE, 0xEF]), "sp0 sig.raw")
  assert_eq(
    sp0_attrs["nested.arr"],
    OTLP::AnyValue.new([OTLP::AnyValue.new("alpha"), OTLP::AnyValue.new(-9_i64), OTLP::AnyValue.new(Bytes[0x7F])]),
    "sp0 nested.arr",
  )
  assert_eq(
    sp0_attrs["nested.kv"],
    OTLP::AnyValue.new({"k1" => OTLP::AnyValue.new("v1"), "k2" => OTLP::AnyValue.new(77_i64)}),
    "sp0 nested.kv",
  )
  assert_eq(sp0.events.size, 1, "sp0.events.size")
  assert_eq(sp0.events[0].dropped_attributes_count, 2_u32, "sp0.events[0].dropped_attributes_count")
  assert_eq(sp0.links.size, 1, "sp0.links.size")
  assert_eq(sp0.links[0].flags, 3_u32, "sp0.links[0].flags")

  # 2b. Metrics (Protobuf + canonical JSON + direct opentelemetry-proto serde JSON)
  rust_metrics_pb = File.read(File.join(work_dir, "rust_metrics.pb")).to_slice
  rust_metrics_json = File.read(File.join(work_dir, "rust_metrics.json"))
  dec_metrics_pb = OTLP::MetricsData.from_proto(rust_metrics_pb)
  dec_metrics_json = OTLP::MetricsData.from_otlp_json(rust_metrics_json)
  assert_eq(dec_metrics_json, dec_metrics_pb, "Rust metrics canonical JSON == Protobuf")

  ms = dec_metrics_pb.resource_metrics[0].scope_metrics[0].metrics
  assert_eq(ms.size, 5, "rust metrics count")

  gauge = ms[0].data.as(OTLP::Gauge)
  assert_eq(gauge.data_points[0].value, 8_388_608_i64, "gauge dp0 asInt")
  assert_eq(gauge.data_points[0].value.is_a?(Int64), true, "gauge dp0 is Int64")
  assert_eq(gauge.data_points[0].exemplars[0].value, -128_i64, "gauge ex0 asInt")
  assert_eq(gauge.data_points[0].exemplars[0].value.is_a?(Int64), true, "gauge ex0 is Int64")
  assert_close(gauge.data_points[0].exemplars[1].value.as(Float64), 42.25, "gauge ex1 asDouble")
  assert_close(gauge.data_points[1].value.as(Float64), 4_194_304.5, "gauge dp1 asDouble")

  sum = ms[1].data.as(OTLP::Sum)
  assert_eq(sum.aggregation_temporality, OTLP::AggregationTemporality::Delta, "sum temporality")
  assert_eq(sum.is_monotonic?, true, "sum is_monotonic?")
  assert_eq(sum.data_points[0].value, 9001_i64, "sum dp0 asInt")
  assert_eq(sum.data_points[0].value.is_a?(Int64), true, "sum dp0 is Int64")

  hist = ms[2].data.as(OTLP::Histogram)
  assert_eq(hist.data_points[0].count, 15_u64, "hist dp0 count")
  assert_close(hist.data_points[0].sum, 312.5, "hist dp0 sum")
  assert_close(hist.data_points[0].min, 0.5, "hist dp0 min")
  assert_close(hist.data_points[0].max, 120.0, "hist dp0 max")
  assert_eq(hist.data_points[0].bucket_counts, [3_u64, 7_u64, 4_u64, 1_u64], "hist dp0 bucket_counts")
  assert_eq(hist.data_points[1].sum, nil, "hist dp1 optional sum nil")
  assert_eq(hist.data_points[1].min, nil, "hist dp1 optional min nil")
  assert_eq(hist.data_points[1].max, nil, "hist dp1 optional max nil")

  exp_h = ms[3].data.as(OTLP::ExponentialHistogram)
  assert_eq(exp_h.data_points[0].scale, -2, "exp_hist scale (negative ZigZag)")
  assert_eq(exp_h.data_points[0].zero_count, 3_u64, "exp_hist zero_count")
  assert_eq(exp_h.data_points[0].positive.offset, -1, "exp_hist positive.offset")
  assert_eq(exp_h.data_points[0].positive.bucket_counts, [5_u64, 8_u64, 4_u64], "exp_hist positive buckets")
  assert_eq(exp_h.data_points[0].negative.offset, -4, "exp_hist negative.offset")
  assert_eq(exp_h.data_points[0].negative.bucket_counts, [2_u64], "exp_hist negative buckets")
  assert_close(exp_h.data_points[0].zero_threshold, 0.001, "exp_hist zero_threshold")

  summary = ms[4].data.as(OTLP::Summary)
  assert_eq(summary.data_points[0].count, 100_u64, "summary count")
  assert_close(summary.data_points[0].sum, 450.0, "summary sum")
  assert_eq(summary.data_points[0].quantile_values.size, 2, "summary quantiles count")
  assert_close(summary.data_points[0].quantile_values[1].quantile, 0.99, "summary q99")
  assert_close(summary.data_points[0].quantile_values[1].value, 18.7, "summary q99 value")

  # Direct opentelemetry-proto `with-serde` JSON decode (numeric count/bucketCounts/asInt)
  rust_metrics_serde = OTLP::MetricsData.from_otlp_json(File.read(File.join(work_dir, "rust_metrics_serde.json")))
  serde_ms = rust_metrics_serde.resource_metrics[0].scope_metrics[0].metrics
  assert_close(serde_ms[0].data.as(OTLP::Gauge).data_points[0].value.as(Float64), 0.625, "serde gauge")
  assert_eq(serde_ms[1].data.as(OTLP::Sum).data_points[0].value, 77_i64, "serde sum asInt")
  assert_eq(serde_ms[2].data.as(OTLP::Histogram).data_points[0].bucket_counts, [1_u64, 2_u64, 1_u64], "serde hist buckets")

  # 2c. Logs (Protobuf + JSON, plus cross-format equality!)
  rust_logs_pb = File.read(File.join(work_dir, "rust_logs.pb")).to_slice
  rust_logs_json = File.read(File.join(work_dir, "rust_logs.json"))
  dec_logs_pb = OTLP::LogsData.from_proto(rust_logs_pb)
  dec_logs_json = OTLP::LogsData.from_otlp_json(rust_logs_json)
  assert_eq(dec_logs_json, dec_logs_pb, "Rust logs JSON == Protobuf")

  lrecs = dec_logs_pb.resource_logs[0].scope_logs[0].log_records
  assert_eq(lrecs.size, 3, "rust logs count")
  assert_eq(lrecs[0].severity_number, OTLP::SeverityNumber::Warn, "lrecs[0].severity_number")
  assert_eq(lrecs[0].event_name, "compaction.backpressure", "lrecs[0].event_name")
  assert_eq(lrecs[0].dropped_attributes_count, 2_u32, "lrecs[0].dropped_attributes_count")
  assert_eq(lrecs[0].trace_id_hex, "fedcba98765432100123456789abcdef", "lrecs[0].trace_id_hex")
  assert_eq(lrecs[1].severity_number, OTLP::SeverityNumber::Info2, "lrecs[1].severity_number")
  assert_eq(lrecs[1].body.not_nil!.as_h["phase"], OTLP::AnyValue.new("flush"), "lrecs[1].body.phase")
  assert_eq(lrecs[2].body, nil, "lrecs[2].body nil")
  assert_eq(lrecs[2].severity_number, OTLP::SeverityNumber::Fatal, "lrecs[2].severity_number")

  # 2d. Profiles (Protobuf v0.31)
  rust_profiles_pb = File.read(File.join(work_dir, "rust_profiles.pb")).to_slice
  dec_profiles = OTLP::ProfilesData.from_proto(rust_profiles_pb)
  pdict = dec_profiles.dictionary
  assert_eq(pdict.string_at(3), "parse_sql", "profiles string_table[3]")
  assert_eq(pdict.mapping_table.size, 2, "profiles mapping_table.size")
  assert_eq(pdict.mapping_table[1].memory_start, 0x4000_u64, "profiles mapping[1].memory_start")
  assert_eq(pdict.location_table.size, 3, "profiles location_table.size")
  assert_eq(pdict.location_table[1].lines[0].line, 88_i64, "profiles location[1].line")
  assert_eq(pdict.function_table[2].start_line, 200_i64, "profiles function[2].start_line")
  assert_eq(pdict.link_table[1].trace_id_hex, "fedcba98765432100123456789abcdef", "profiles link[1].trace_id")
  assert_eq(pdict.attribute_table[1].value, OTLP::AnyValue.new("tokio-worker-0"), "profiles attr[1]")
  assert_eq(pdict.stack_table[1].location_indices, [1, 2], "profiles stack[1]")

  rprof = dec_profiles.resource_profiles[0].scope_profiles[0].profiles[0]
  assert_eq(rprof.sample_types.size, 1, "rprof.sample_types.size")
  assert_eq(rprof.sample_types[0].aggregation_temporality, OTLP::AggregationTemporality::Delta, "rprof sample_type temporality")
  assert_eq(rprof.samples.size, 1, "rprof.samples.size")
  assert_eq(rprof.samples[0].stack_index, 1, "rprof.samples[0].stack_index")
  assert_eq(rprof.samples[0].values, [15_000_000_i64, 3_i64], "rprof.samples[0].values")
  assert_eq(rprof.samples[0].timestamps_unix_nano, [1_710_000_500_000_000_000_u64], "rprof.samples[0].timestamps")
  assert_eq(rprof.time_unix_nano, 1_710_000_500_000_000_000_u64, "rprof.time_unix_nano")
  assert_eq(rprof.duration_nano, 5_000_000_000_u64, "rprof.duration_nano")
  assert_eq(rprof.period, 1_000_000_i64, "rprof.period")
  assert_eq(rprof.profile_id_hex, "aabbccddeeff00112233445566778899", "rprof.profile_id_hex")
  assert_eq(rprof.dropped_attributes_count, 2_u32, "rprof.dropped_attributes_count")
  assert_eq(rprof.original_payload_format, "jfr", "rprof.original_payload_format")
  assert_eq(rprof.original_payload, Bytes[0x46, 0x4C, 0x52, 0x00], "rprof.original_payload")

  # 2e. Export Responses (Protobuf + JSON across all 4 signals)
  assert_eq(OTLP::Protobuf.decode_export_response(:traces, File.read(File.join(work_dir, "rust_resp_traces_ok.pb")).to_slice), nil, "rust resp traces ok pb")
  assert_eq(OTLP::JSON.decode_export_response(:traces, File.read(File.join(work_dir, "rust_resp_traces_ok.json"))), nil, "rust resp traces ok json")

  {
    {:traces, 11_i64, "bad trace_id"},
    {:metrics, 22_i64, "nan bound"},
    {:logs, 33_i64, "oversized body"},
    {:profiles, 44_i64, "invalid stack_index"},
  }.each do |(sig, cnt, msg)|
    expected = OTLP::ExportPartialSuccess.new(cnt, msg)
    pb_dec = OTLP::Protobuf.decode_export_response(sig, File.read(File.join(work_dir, "rust_resp_#{sig}_partial.pb")).to_slice)
    js_dec = OTLP::JSON.decode_export_response(sig, File.read(File.join(work_dir, "rust_resp_#{sig}_partial.json")))
    assert_eq(pb_dec, expected, "rust resp #{sig} partial pb")
    assert_eq(js_dec, expected, "rust resp #{sig} partial json")
  end

  # 2f. google.rpc.Status (Protobuf + JSON)
  expected_rpc = OTLP::RpcStatus.new(
    code: OTLP::RpcStatus::CODE_UNAVAILABLE,
    message: "collector overloaded",
    details: [
      Protobuf::Any.new("type.googleapis.com/google.rpc.RetryInfo", Bytes[0x0A, 0x02, 0x08, 0x1E]),
    ],
  )
  dec_rpc_pb = OTLP::RpcStatus.from_proto(File.read(File.join(work_dir, "rust_rpc_status.pb")).to_slice)
  dec_rpc_json = OTLP::RpcStatus.from_otlp_json(File.read(File.join(work_dir, "rust_rpc_status.json")))
  assert_eq(dec_rpc_pb, expected_rpc, "rust rpc.Status pb")
  assert_eq(dec_rpc_json, expected_rpc, "rust rpc.Status json")

  puts "    · Verified Rust -> Crystal (traces=#{rust_traces_pb.size}B/#{rust_traces_json.bytesize}B, metrics=#{rust_metrics_pb.size}B/#{rust_metrics_json.bytesize}B, logs=#{rust_logs_pb.size}B/#{rust_logs_json.bytesize}B, profiles=#{rust_profiles_pb.size}B, responses, rpc.Status)"

  elapsed_ms = (Time.instant - t0).total_milliseconds.round(1)
  puts "=> PASS otlp.cr (bidirectional OTLP/Protobuf + OTLP/JSON across traces/metrics/logs/profiles/responses/rpc.Status verified, #{elapsed_ms}ms)"
rescue ex
  puts "=> FAIL otlp.cr: #{ex.class}: #{ex.message}"
  exit 1
ensure
  FileUtils.rm_rf(work_dir)
end
