module OTLP
  # `opentelemetry.proto.logs.v1.SeverityNumber`.
  enum SeverityNumber
    Unspecified =  0
    Trace       =  1
    Trace2      =  2
    Trace3      =  3
    Trace4      =  4
    Debug       =  5
    Debug2      =  6
    Debug3      =  7
    Debug4      =  8
    Info        =  9
    Info2       = 10
    Info3       = 11
    Info4       = 12
    Warn        = 13
    Warn2       = 14
    Warn3       = 15
    Warn4       = 16
    Error       = 17
    Error2      = 18
    Error3      = 19
    Error4      = 20
    Fatal       = 21
    Fatal2      = 22
    Fatal3      = 23
    Fatal4      = 24
  end

  # `opentelemetry.proto.logs.v1.LogRecord`.
  struct LogRecord
    getter time_unix_nano : UInt64
    getter observed_time_unix_nano : UInt64
    getter severity_number : SeverityNumber
    getter severity_text : String
    getter body : AnyValue?
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32
    getter flags : UInt32
    getter trace_id : Bytes
    getter span_id : Bytes
    getter event_name : String

    def initialize(
      @time_unix_nano : UInt64 = 0_u64,
      @observed_time_unix_nano : UInt64 = 0_u64,
      @severity_number : SeverityNumber = SeverityNumber::Unspecified,
      @severity_text : String = "",
      @body : AnyValue? = nil,
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
      @flags : UInt32 = 0_u32,
      @trace_id : Bytes = Bytes.empty,
      @span_id : Bytes = Bytes.empty,
      @event_name : String = "",
    )
    end

    def trace_id_hex : String
      OTLP.bytes_to_hex(@trace_id)
    end

    def span_id_hex : String
      OTLP.bytes_to_hex(@span_id)
    end
  end

  # `opentelemetry.proto.logs.v1.ScopeLogs`.
  struct ScopeLogs
    getter scope : InstrumentationScope?
    getter log_records : Array(LogRecord)
    getter schema_url : String

    def initialize(
      @scope : InstrumentationScope? = nil,
      @log_records : Array(LogRecord) = [] of LogRecord,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.logs.v1.ResourceLogs`.
  struct ResourceLogs
    getter resource : Resource?
    getter scope_logs : Array(ScopeLogs)
    getter schema_url : String

    def initialize(
      @resource : Resource? = nil,
      @scope_logs : Array(ScopeLogs) = [] of ScopeLogs,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.logs.v1.LogsData` / `ExportLogsServiceRequest`.
  struct LogsData
    getter resource_logs : Array(ResourceLogs)

    def initialize(@resource_logs : Array(ResourceLogs) = [] of ResourceLogs)
    end

    def to_proto : Bytes
      OTLP::Protobuf.encode_logs(self)
    end

    def self.from_proto(data : Bytes) : LogsData
      OTLP::Protobuf.decode_logs(data)
    end

    def to_otlp_json : String
      OTLP::JSON.encode_logs(self)
    end

    def self.from_otlp_json(data : String | Bytes) : LogsData
      OTLP::JSON.decode_logs(data)
    end
  end
end
