module OTLP
  # `opentelemetry.proto.trace.v1.Span.SpanKind`.
  enum SpanKind
    Unspecified = 0
    Internal    = 1
    Server      = 2
    Client      = 3
    Producer    = 4
    Consumer    = 5
  end

  # `opentelemetry.proto.trace.v1.Status.StatusCode`.
  enum StatusCode
    Unset = 0
    Ok    = 1
    Error = 2
  end

  # `opentelemetry.proto.trace.v1.Status`.
  struct SpanStatus
    getter message : String
    getter code : StatusCode

    def initialize(@message : String = "", @code : StatusCode = StatusCode::Unset)
    end
  end

  # `opentelemetry.proto.trace.v1.Span.Event`.
  struct SpanEvent
    getter time_unix_nano : UInt64
    getter name : String
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32

    def initialize(
      @time_unix_nano : UInt64 = 0_u64,
      @name : String = "",
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
    )
    end
  end

  # `opentelemetry.proto.trace.v1.Span.Link`.
  struct SpanLink
    getter trace_id : Bytes
    getter span_id : Bytes
    getter trace_state : String
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32
    getter flags : UInt32

    def initialize(
      @trace_id : Bytes = Bytes.empty,
      @span_id : Bytes = Bytes.empty,
      @trace_state : String = "",
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
      @flags : UInt32 = 0_u32,
    )
    end

    def trace_id_hex : String
      OTLP.bytes_to_hex(@trace_id)
    end

    def span_id_hex : String
      OTLP.bytes_to_hex(@span_id)
    end
  end

  # `opentelemetry.proto.trace.v1.Span`.
  struct Span
    getter trace_id : Bytes
    getter span_id : Bytes
    getter trace_state : String
    getter parent_span_id : Bytes
    getter flags : UInt32
    getter name : String
    getter kind : SpanKind
    getter start_time_unix_nano : UInt64
    getter end_time_unix_nano : UInt64
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32
    getter events : Array(SpanEvent)
    getter dropped_events_count : UInt32
    getter links : Array(SpanLink)
    getter dropped_links_count : UInt32
    getter status : SpanStatus?

    def initialize(
      @trace_id : Bytes = Bytes.empty,
      @span_id : Bytes = Bytes.empty,
      @trace_state : String = "",
      @parent_span_id : Bytes = Bytes.empty,
      @flags : UInt32 = 0_u32,
      @name : String = "",
      @kind : SpanKind = SpanKind::Unspecified,
      @start_time_unix_nano : UInt64 = 0_u64,
      @end_time_unix_nano : UInt64 = 0_u64,
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
      @events : Array(SpanEvent) = [] of SpanEvent,
      @dropped_events_count : UInt32 = 0_u32,
      @links : Array(SpanLink) = [] of SpanLink,
      @dropped_links_count : UInt32 = 0_u32,
      @status : SpanStatus? = nil,
    )
    end

    def trace_id_hex : String
      OTLP.bytes_to_hex(@trace_id)
    end

    def span_id_hex : String
      OTLP.bytes_to_hex(@span_id)
    end

    def parent_span_id_hex : String
      OTLP.bytes_to_hex(@parent_span_id)
    end
  end

  # `opentelemetry.proto.trace.v1.ScopeSpans`.
  struct ScopeSpans
    getter scope : InstrumentationScope?
    getter spans : Array(Span)
    getter schema_url : String

    def initialize(
      @scope : InstrumentationScope? = nil,
      @spans : Array(Span) = [] of Span,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.trace.v1.ResourceSpans`.
  struct ResourceSpans
    getter resource : Resource?
    getter scope_spans : Array(ScopeSpans)
    getter schema_url : String

    def initialize(
      @resource : Resource? = nil,
      @scope_spans : Array(ScopeSpans) = [] of ScopeSpans,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.trace.v1.TracesData` / `ExportTraceServiceRequest`.
  struct TracesData
    getter resource_spans : Array(ResourceSpans)

    def initialize(@resource_spans : Array(ResourceSpans) = [] of ResourceSpans)
    end

    def to_proto : Bytes
      OTLP::Protobuf.encode_traces(self)
    end

    def self.from_proto(data : Bytes) : TracesData
      OTLP::Protobuf.decode_traces(data)
    end

    def to_otlp_json : String
      OTLP::JSON.encode_traces(self)
    end

    def self.from_otlp_json(data : String | Bytes) : TracesData
      OTLP::JSON.decode_traces(data)
    end
  end
end
