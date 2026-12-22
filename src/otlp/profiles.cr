module OTLP
  # `opentelemetry.proto.profiles.v1development.KeyValueAndUnit`.
  struct KeyValueAndUnit
    getter key_strindex : Int32
    getter value : AnyValue
    getter unit_strindex : Int32

    def initialize(
      @key_strindex : Int32 = 0,
      @value : AnyValue = AnyValue.new,
      @unit_strindex : Int32 = 0,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Stack` (v0.31+).
  struct ProfileStack
    getter location_indices : Array(Int32)

    def initialize(@location_indices : Array(Int32) = [] of Int32)
    end
  end

  # `opentelemetry.proto.profiles.v1development.ValueType`.
  struct ProfileValueType
    getter type_strindex : Int32
    getter unit_strindex : Int32
    getter aggregation_temporality : AggregationTemporality

    def initialize(
      @type_strindex : Int32 = 0,
      @unit_strindex : Int32 = 0,
      @aggregation_temporality : AggregationTemporality = AggregationTemporality::Unspecified,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Mapping`.
  struct ProfileMapping
    getter memory_start : UInt64
    getter memory_limit : UInt64
    getter file_offset : UInt64
    getter filename_strindex : Int32
    getter attribute_indices : Array(Int32)

    def initialize(
      @memory_start : UInt64 = 0_u64,
      @memory_limit : UInt64 = 0_u64,
      @file_offset : UInt64 = 0_u64,
      @filename_strindex : Int32 = 0,
      @attribute_indices : Array(Int32) = [] of Int32,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Line`.
  struct ProfileLine
    getter function_index : Int32
    getter line : Int64
    getter column : Int64

    def initialize(
      @function_index : Int32 = 0,
      @line : Int64 = 0_i64,
      @column : Int64 = 0_i64,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Location`.
  struct ProfileLocation
    getter mapping_index : Int32
    getter address : UInt64
    getter lines : Array(ProfileLine)
    getter attribute_indices : Array(Int32)

    def initialize(
      @mapping_index : Int32 = 0,
      @address : UInt64 = 0_u64,
      @lines : Array(ProfileLine) = [] of ProfileLine,
      @attribute_indices : Array(Int32) = [] of Int32,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Function`.
  struct ProfileFunction
    getter name_strindex : Int32
    getter system_name_strindex : Int32
    getter filename_strindex : Int32
    getter start_line : Int64

    def initialize(
      @name_strindex : Int32 = 0,
      @system_name_strindex : Int32 = 0,
      @filename_strindex : Int32 = 0,
      @start_line : Int64 = 0_i64,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Link`.
  struct ProfileLink
    getter trace_id : Bytes
    getter span_id : Bytes

    def initialize(@trace_id : Bytes = Bytes.empty, @span_id : Bytes = Bytes.empty)
    end

    def trace_id_hex : String
      OTLP.bytes_to_hex(@trace_id)
    end

    def span_id_hex : String
      OTLP.bytes_to_hex(@span_id)
    end
  end

  # `opentelemetry.proto.profiles.v1development.Sample`.
  struct ProfileSample
    getter stack_index : Int32
    getter values : Array(Int64)
    getter attribute_indices : Array(Int32)
    getter link_index : Int32
    getter timestamps_unix_nano : Array(UInt64)

    def initialize(
      @stack_index : Int32 = 0,
      @values : Array(Int64) = [] of Int64,
      @attribute_indices : Array(Int32) = [] of Int32,
      @link_index : Int32 = 0,
      @timestamps_unix_nano : Array(UInt64) = [] of UInt64,
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.Profile`.
  struct Profile
    getter sample_types : Array(ProfileValueType)
    getter samples : Array(ProfileSample)
    getter time_unix_nano : UInt64
    getter duration_nano : UInt64
    getter period_type : ProfileValueType?
    getter period : Int64
    getter profile_id : Bytes
    getter dropped_attributes_count : UInt32
    getter original_payload_format : String
    getter original_payload : Bytes
    getter attribute_indices : Array(Int32)

    def initialize(
      @sample_types : Array(ProfileValueType) = [] of ProfileValueType,
      @samples : Array(ProfileSample) = [] of ProfileSample,
      @time_unix_nano : UInt64 = 0_u64,
      @duration_nano : UInt64 = 0_u64,
      @period_type : ProfileValueType? = nil,
      @period : Int64 = 0_i64,
      @profile_id : Bytes = Bytes.empty,
      @dropped_attributes_count : UInt32 = 0_u32,
      @original_payload_format : String = "",
      @original_payload : Bytes = Bytes.empty,
      @attribute_indices : Array(Int32) = [] of Int32,
    )
    end

    def profile_id_hex : String
      OTLP.bytes_to_hex(@profile_id)
    end
  end

  # `opentelemetry.proto.profiles.v1development.ScopeProfiles`.
  struct ScopeProfiles
    getter scope : InstrumentationScope?
    getter profiles : Array(Profile)
    getter schema_url : String

    def initialize(
      @scope : InstrumentationScope? = nil,
      @profiles : Array(Profile) = [] of Profile,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.ResourceProfiles`.
  struct ResourceProfiles
    getter resource : Resource?
    getter scope_profiles : Array(ScopeProfiles)
    getter schema_url : String

    def initialize(
      @resource : Resource? = nil,
      @scope_profiles : Array(ScopeProfiles) = [] of ScopeProfiles,
      @schema_url : String = "",
    )
    end
  end

  # `opentelemetry.proto.profiles.v1development.ProfilesDictionary`.
  struct ProfilesDictionary
    getter mapping_table : Array(ProfileMapping)
    getter location_table : Array(ProfileLocation)
    getter function_table : Array(ProfileFunction)
    getter link_table : Array(ProfileLink)
    getter string_table : Array(String)
    getter attribute_table : Array(KeyValueAndUnit)
    getter stack_table : Array(ProfileStack)

    def initialize(
      @mapping_table : Array(ProfileMapping) = [] of ProfileMapping,
      @location_table : Array(ProfileLocation) = [] of ProfileLocation,
      @function_table : Array(ProfileFunction) = [] of ProfileFunction,
      @link_table : Array(ProfileLink) = [] of ProfileLink,
      @string_table : Array(String) = [] of String,
      @attribute_table : Array(KeyValueAndUnit) = [] of KeyValueAndUnit,
      @stack_table : Array(ProfileStack) = [] of ProfileStack,
    )
    end

    def string_at(index : Int32) : String
      (index >= 0 && index < @string_table.size) ? @string_table[index] : ""
    end

    def empty? : Bool
      @mapping_table.empty? &&
        @location_table.empty? &&
        @function_table.empty? &&
        @link_table.empty? &&
        @string_table.empty? &&
        @attribute_table.empty? &&
        @stack_table.empty?
    end
  end

  # `opentelemetry.proto.profiles.v1development.ProfilesData` /
  # `ExportProfilesServiceRequest`.
  struct ProfilesData
    getter resource_profiles : Array(ResourceProfiles)
    getter dictionary : ProfilesDictionary

    def initialize(
      @resource_profiles : Array(ResourceProfiles) = [] of ResourceProfiles,
      @dictionary : ProfilesDictionary = ProfilesDictionary.new,
    )
    end

    def to_proto : Bytes
      OTLP::Protobuf.encode_profiles(self)
    end

    def self.from_proto(data : Bytes) : ProfilesData
      OTLP::Protobuf.decode_profiles(data)
    end

    def to_otlp_json : String
      OTLP::JSON.encode_profiles(self)
    end

    def self.from_otlp_json(data : String | Bytes) : ProfilesData
      OTLP::JSON.decode_profiles(data)
    end
  end
end
