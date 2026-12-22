# otlp.cr

Bidirectional OpenTelemetry Protocol (OTLP) **Protobuf** and **JSON** codec for Crystal covering all four signals (**Traces**, **Metrics**, **Logs**, and **Profiles**), plus **Export responses** and **`google.rpc.Status`**.

- **Zero C dependencies** — built solely on [`Qard/protobuf.cr`](https://github.com/Qard/protobuf.cr) and the Crystal standard library (`json`, `base64`).
- **Spec-faithful hierarchical domain model** — lossless representation of `AnyValue` (including `Bytes`, nested `Array`/`Hash`, and unset vs empty string), `NumberDataPoint`/`Exemplar` `Int64` vs `Float64`, optional `min`/`max`/`sum`, ZigZag `ExponentialHistogram`, all `SeverityNumber` sub-levels, and OTLP Profiles `v1development` (v0.31 `stack_table` encode/decode + legacy `location_indices` decode).
- **Bidirectional OTLP/Protobuf & OTLP/JSON** — canonical camelCase JSON encoding (lowercase hex IDs, stringified 64-bit integers) with flexible decoding supporting camelCase & snake_case, hex & base64 IDs, and string & integer enums.

## Installation

Add the dependency to your `shard.yml`:

```yaml
dependencies:
  otlp:
    github: Qard/otlp.cr
    branch: main
```

Then run `shards install`.

## Usage

```crystal
require "otlp"

# Build a TracesData payload
trace_id = OTLP.hex_to_bytes("0102030405060708090a0b0c0d0e0f10")
span_id  = OTLP.hex_to_bytes("1122334455667788")

traces = OTLP::TracesData.new([
  OTLP::ResourceSpans.new(
    resource: OTLP::Resource.new([
      OTLP::KeyValue.new("service.name", "checkout"),
    ]),
    scope_spans: [
      OTLP::ScopeSpans.new(
        scope: OTLP::InstrumentationScope.new("checkout.http", "1.0.0"),
        spans: [
          OTLP::Span.new(
            trace_id: trace_id,
            span_id: span_id,
            name: "POST /orders",
            kind: OTLP::SpanKind::Server,
            start_time_unix_nano: 1_700_000_000_000_000_000_u64,
            end_time_unix_nano: 1_700_000_000_050_000_000_u64,
            attributes: [
              OTLP::KeyValue.new("http.response.status_code", 201_i64),
            ],
            status: OTLP::SpanStatus.new(code: OTLP::StatusCode::Ok),
          ),
        ],
      ),
    ],
  ),
])

# OTLP/Protobuf round-trip
proto_bytes = traces.to_proto
from_proto  = OTLP::TracesData.from_proto(proto_bytes)
from_proto == traces # => true

# OTLP/JSON round-trip
json_str  = traces.to_otlp_json
from_json = OTLP::TracesData.from_otlp_json(json_str)
from_json == traces # => true
```

### Codec Modules

Both `OTLP::Protobuf` and `OTLP::JSON` expose symmetric methods across all four signals, export responses, and `google.rpc.Status`:

| Operation | `OTLP::Protobuf` | `OTLP::JSON` |
| --- | --- | --- |
| Traces | `encode_traces` / `decode_traces` | `encode_traces` / `decode_traces` |
| Metrics | `encode_metrics` / `decode_metrics` | `encode_metrics` / `decode_metrics` |
| Logs | `encode_logs` / `decode_logs` | `encode_logs` / `decode_logs` |
| Profiles | `encode_profiles` / `decode_profiles` | `encode_profiles` / `decode_profiles` |
| Export responses | `encode_export_response` / `decode_export_response` | `encode_export_response` / `decode_export_response` |
| `google.rpc.Status` | `encode_rpc_status` / `decode_rpc_status` | `encode_rpc_status` / `decode_rpc_status` |

Convenience methods `#to_proto`, `.from_proto`, `#to_otlp_json`, and `.from_otlp_json` are also defined directly on `OTLP::TracesData`, `OTLP::MetricsData`, `OTLP::LogsData`, `OTLP::ProfilesData`, and `OTLP::RpcStatus`.

### Export Responses & `google.rpc.Status`

```crystal
partial = OTLP::ExportPartialSuccess.new(rejected_count: 3_i64, error_message: "invalid attributes")

proto_resp = OTLP::Protobuf.encode_export_response(:traces, partial)
OTLP::Protobuf.decode_export_response(:traces, proto_resp) # => partial

json_resp = OTLP::JSON.encode_export_response(:metrics, partial)
# => {"partialSuccess":{"rejectedDataPoints":"3","errorMessage":"invalid attributes"}}
OTLP::JSON.decode_export_response(:metrics, json_resp) # => partial

status = OTLP::RpcStatus.new(OTLP::RpcStatus::CODE_INVALID_ARGUMENT, "malformed payload")
OTLP::RpcStatus.from_proto(status.to_proto) == status         # => true
OTLP::RpcStatus.from_otlp_json(status.to_otlp_json) == status # => true
```

## Development

```sh
shards install
crystal tool format --check src spec interop/validate.cr
crystal spec
crystal spec -Dexecution_context
```

### Wire-Format Interop Validation (`opentelemetry-proto` 0.31)

A bidirectional interop harness in [`interop/`](interop/) builds a standalone Rust binary against the official [`opentelemetry-proto`](https://crates.io/crates/opentelemetry-proto) `0.31` crate (`prost` 0.14 + `with-serde`) and validates both **OTLP/Protobuf** and **OTLP/JSON** in both directions (Crystal → Rust and Rust → Crystal) across Traces, Metrics, Logs, Profiles (`v1development`), Export Responses, and `google.rpc.Status`.

Requires a Rust toolchain (`cargo`):

```sh
crystal run interop/validate.cr
```

## License

MIT — see [LICENSE](LICENSE).
