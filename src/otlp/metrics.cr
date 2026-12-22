module OTLP
  # `opentelemetry.proto.metrics.v1.AggregationTemporality`.
  enum AggregationTemporality
    Unspecified = 0
    Delta       = 1
    Cumulative  = 2
  end

  # `opentelemetry.proto.metrics.v1.Exemplar`.
  #
  # Losslessly distinguishes `Int64` (`as_int`, field 6, `sfixed64`) from
  # `Float64` (`as_double`, field 3, `double`).
  struct Exemplar
    getter filtered_attributes : Array(KeyValue)
    getter time_unix_nano : UInt64
    getter value : Int64 | Float64
    getter span_id : Bytes
    getter trace_id : Bytes

    def initialize(
      @filtered_attributes : Array(KeyValue) = [] of KeyValue,
      @time_unix_nano : UInt64 = 0_u64,
      @value : Int64 | Float64 = 0.0,
      @span_id : Bytes = Bytes.empty,
      @trace_id : Bytes = Bytes.empty,
    )
    end

    def trace_id_hex : String
      OTLP.bytes_to_hex(@trace_id)
    end

    def span_id_hex : String
      OTLP.bytes_to_hex(@span_id)
    end

    def ==(other : Exemplar) : Bool
      return false unless @time_unix_nano == other.time_unix_nano
      return false unless @span_id == other.span_id
      return false unless @trace_id == other.trace_id
      return false unless @filtered_attributes == other.filtered_attributes
      a = @value
      b = other.value
      case a
      when Int64
        b.is_a?(Int64) && a == b
      when Float64
        b.is_a?(Float64) && (a == b || (a.nan? && b.nan?))
      else
        false
      end
    end
  end

  # `opentelemetry.proto.metrics.v1.NumberDataPoint`.
  #
  # Losslessly distinguishes `Int64` (`as_int`, field 6, `sfixed64`) from
  # `Float64` (`as_double`, field 4, `double`).
  struct NumberDataPoint
    getter attributes : Array(KeyValue)
    getter start_time_unix_nano : UInt64
    getter time_unix_nano : UInt64
    getter value : Int64 | Float64
    getter exemplars : Array(Exemplar)
    getter flags : UInt32

    def initialize(
      @attributes : Array(KeyValue) = [] of KeyValue,
      @start_time_unix_nano : UInt64 = 0_u64,
      @time_unix_nano : UInt64 = 0_u64,
      @value : Int64 | Float64 = 0.0,
      @exemplars : Array(Exemplar) = [] of Exemplar,
      @flags : UInt32 = 0_u32,
    )
    end

    def ==(other : NumberDataPoint) : Bool
      return false unless @start_time_unix_nano == other.start_time_unix_nano
      return false unless @time_unix_nano == other.time_unix_nano
      return false unless @flags == other.flags
      return false unless @attributes == other.attributes
      return false unless @exemplars == other.exemplars
      a = @value
      b = other.value
      case a
      when Int64
        b.is_a?(Int64) && a == b
      when Float64
        b.is_a?(Float64) && (a == b || (a.nan? && b.nan?))
      else
        false
      end
    end
  end

  # `opentelemetry.proto.metrics.v1.HistogramDataPoint`.
  struct HistogramDataPoint
    getter attributes : Array(KeyValue)
    getter start_time_unix_nano : UInt64
    getter time_unix_nano : UInt64
    getter count : UInt64
    getter sum : Float64?
    getter bucket_counts : Array(UInt64)
    getter explicit_bounds : Array(Float64)
    getter exemplars : Array(Exemplar)
    getter flags : UInt32
    getter min : Float64?
    getter max : Float64?

    def initialize(
      @attributes : Array(KeyValue) = [] of KeyValue,
      @start_time_unix_nano : UInt64 = 0_u64,
      @time_unix_nano : UInt64 = 0_u64,
      @count : UInt64 = 0_u64,
      @sum : Float64? = nil,
      @bucket_counts : Array(UInt64) = [] of UInt64,
      @explicit_bounds : Array(Float64) = [] of Float64,
      @exemplars : Array(Exemplar) = [] of Exemplar,
      @flags : UInt32 = 0_u32,
      @min : Float64? = nil,
      @max : Float64? = nil,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.ExponentialHistogramDataPoint.Buckets`.
  struct ExponentialHistogramBuckets
    getter offset : Int32
    getter bucket_counts : Array(UInt64)

    def initialize(
      @offset : Int32 = 0,
      @bucket_counts : Array(UInt64) = [] of UInt64,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.ExponentialHistogramDataPoint`.
  struct ExponentialHistogramDataPoint
    getter attributes : Array(KeyValue)
    getter start_time_unix_nano : UInt64
    getter time_unix_nano : UInt64
    getter count : UInt64
    getter sum : Float64?
    getter scale : Int32
    getter zero_count : UInt64
    getter positive : ExponentialHistogramBuckets
    getter negative : ExponentialHistogramBuckets
    getter flags : UInt32
    getter exemplars : Array(Exemplar)
    getter min : Float64?
    getter max : Float64?
    getter zero_threshold : Float64

    def initialize(
      @attributes : Array(KeyValue) = [] of KeyValue,
      @start_time_unix_nano : UInt64 = 0_u64,
      @time_unix_nano : UInt64 = 0_u64,
      @count : UInt64 = 0_u64,
      @sum : Float64? = nil,
      @scale : Int32 = 0,
      @zero_count : UInt64 = 0_u64,
      @positive : ExponentialHistogramBuckets = ExponentialHistogramBuckets.new,
      @negative : ExponentialHistogramBuckets = ExponentialHistogramBuckets.new,
      @flags : UInt32 = 0_u32,
      @exemplars : Array(Exemplar) = [] of Exemplar,
      @min : Float64? = nil,
      @max : Float64? = nil,
      @zero_threshold : Float64 = 0.0,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.SummaryDataPoint.ValueAtQuantile`.
  struct QuantileValue
    getter quantile : Float64
    getter value : Float64

    def initialize(@quantile : Float64 = 0.0, @value : Float64 = 0.0)
    end
  end

  # `opentelemetry.proto.metrics.v1.SummaryDataPoint`.
  struct SummaryDataPoint
    getter attributes : Array(KeyValue)
    getter start_time_unix_nano : UInt64
    getter time_unix_nano : UInt64
    getter count : UInt64
    getter sum : Float64
    getter quantile_values : Array(QuantileValue)
    getter flags : UInt32

    def initialize(
      @attributes : Array(KeyValue) = [] of KeyValue,
      @start_time_unix_nano : UInt64 = 0_u64,
      @time_unix_nano : UInt64 = 0_u64,
      @count : UInt64 = 0_u64,
      @sum : Float64 = 0.0,
      @quantile_values : Array(QuantileValue) = [] of QuantileValue,
      @flags : UInt32 = 0_u32,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.Gauge`.
  struct Gauge
    getter data_points : Array(NumberDataPoint)

    def initialize(@data_points : Array(NumberDataPoint) = [] of NumberDataPoint)
    end
  end

  # `opentelemetry.proto.metrics.v1.Sum`.
  struct Sum
    getter data_points : Array(NumberDataPoint)
    getter aggregation_temporality : AggregationTemporality
    getter? is_monotonic : Bool

    def initialize(
      @data_points : Array(NumberDataPoint) = [] of NumberDataPoint,
      @aggregation_temporality : AggregationTemporality = AggregationTemporality::Unspecified,
      @is_monotonic : Bool = false,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.Histogram`.
  struct Histogram
    getter data_points : Array(HistogramDataPoint)
    getter aggregation_temporality : AggregationTemporality

    def initialize(
      @data_points : Array(HistogramDataPoint) = [] of HistogramDataPoint,
      @aggregation_temporality : AggregationTemporality = AggregationTemporality::Unspecified,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.ExponentialHistogram`.
  struct ExponentialHistogram
    getter data_points : Array(ExponentialHistogramDataPoint)
    getter aggregation_temporality : AggregationTemporality

    def initialize(
      @data_points : Array(ExponentialHistogramDataPoint) = [] of ExponentialHistogramDataPoint,
      @aggregation_temporality : AggregationTemporality = AggregationTemporality::Unspecified,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.Summary`.
  struct Summary
    getter data_points : Array(SummaryDataPoint)

    def initialize(@data_points : Array(SummaryDataPoint) = [] of SummaryDataPoint)
    end
  end

  alias MetricData = Gauge | Sum | Histogram | ExponentialHistogram | Summary

  # `opentelemetry.proto.metrics.v1.Metric`.
  struct Metric
    getter name : String
    getter description : String
    getter unit : String
    getter data : MetricData
    getter metadata : Array(KeyValue)

    def initialize(
      @name : String = "",
      @description : String = "",
      @unit : String = "",
      @data : MetricData = Gauge.new,
      @metadata : Array(KeyValue) = [] of KeyValue,
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.ScopeMetrics`.
  struct ScopeMetrics
    getter scope : InstrumentationScope?
    getter metrics : Array(Metric)
    getter schema_url : String

    def initialize(
      @scope : InstrumentationScope? = nil,
      @metrics : Array(Metric) = [] of Metric,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.ResourceMetrics`.
  struct ResourceMetrics
    getter resource : Resource?
    getter scope_metrics : Array(ScopeMetrics)
    getter schema_url : String

    def initialize(
      @resource : Resource? = nil,
      @scope_metrics : Array(ScopeMetrics) = [] of ScopeMetrics,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.metrics.v1.MetricsData` / `ExportMetricsServiceRequest`.
  struct MetricsData
    getter resource_metrics : Array(ResourceMetrics)

    def initialize(@resource_metrics : Array(ResourceMetrics) = [] of ResourceMetrics)
    end

    def to_proto : Bytes
      OTLP::Protobuf.encode_metrics(self)
    end

    def self.from_proto(data : Bytes) : MetricsData
      OTLP::Protobuf.decode_metrics(data)
    end

    def to_otlp_json : String
      OTLP::JSON.encode_metrics(self)
    end

    def self.from_otlp_json(data : String | Bytes) : MetricsData
      OTLP::JSON.decode_metrics(data)
    end
  end
end
