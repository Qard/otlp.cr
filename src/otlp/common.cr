module OTLP
  # Converts a hexadecimal string (lowercase or uppercase) into raw `Bytes`.
  # Returns `Bytes.empty` for an empty string. Raises `OTLP::Error` on invalid
  # hex characters or odd length.
  def self.hex_to_bytes(hex : String) : Bytes
    return Bytes.empty if hex.empty?
    if hex.bytesize.odd?
      raise Error.new("Invalid hex string length (must be even): #{hex.bytesize}")
    end
    hex.hexbytes
  rescue ex : ArgumentError
    raise Error.new("Invalid hex string: #{ex.message}", cause: ex)
  end

  # Converts raw `Bytes` into a lowercase hexadecimal string.
  def self.bytes_to_hex(bytes : Bytes) : String
    bytes.empty? ? "" : bytes.hexstring
  end

  # Lossless tagged representation of `opentelemetry.proto.common.v1.AnyValue`.
  #
  # Explicitly distinguishes:
  # - unset / empty `AnyValue` (`raw == nil`)
  # - empty string (`AnyValue.new("")`, wire field 1)
  # - empty bytes (`AnyValue.new(Bytes.empty)`, wire field 7)
  # - `Int64` (`int_value`, wire field 3) vs `Float64` (`double_value`, wire field 4)
  struct AnyValue
    alias Raw = String | Bool | Int64 | Float64 | Bytes | Array(AnyValue) | Hash(String, AnyValue) | Nil

    getter raw : Raw

    def initialize(@raw : Raw = nil)
    end

    def initialize(value : Int32)
      @raw = value.to_i64
    end

    def initialize(value : Float32)
      @raw = value.to_f64
    end

    def self.empty : AnyValue
      new(nil)
    end

    def empty? : Bool
      @raw.nil?
    end

    def as_s? : String?
      @raw.as?(String)
    end

    def as_s : String
      @raw.as(String)
    end

    def as_bool? : Bool?
      @raw.as?(Bool)
    end

    def as_bool : Bool
      @raw.as(Bool)
    end

    def as_i64? : Int64?
      @raw.as?(Int64)
    end

    def as_i64 : Int64
      @raw.as(Int64)
    end

    def as_f64? : Float64?
      @raw.as?(Float64)
    end

    def as_f64 : Float64
      @raw.as(Float64)
    end

    def as_bytes? : Bytes?
      @raw.as?(Bytes)
    end

    def as_bytes : Bytes
      @raw.as(Bytes)
    end

    def as_a? : Array(AnyValue)?
      @raw.as?(Array(AnyValue))
    end

    def as_a : Array(AnyValue)
      @raw.as(Array(AnyValue))
    end

    def as_h? : Hash(String, AnyValue)?
      @raw.as?(Hash(String, AnyValue))
    end

    def as_h : Hash(String, AnyValue)
      @raw.as(Hash(String, AnyValue))
    end

    def ==(other : AnyValue) : Bool
      a = @raw
      b = other.raw
      case a
      when Nil
        b.nil?
      when String
        b.is_a?(String) && a == b
      when Bool
        b.is_a?(Bool) && a == b
      when Int64
        b.is_a?(Int64) && a == b
      when Float64
        b.is_a?(Float64) && (a == b || (a.nan? && b.nan?))
      when Bytes
        b.is_a?(Bytes) && a == b
      when Array(AnyValue)
        b.is_a?(Array(AnyValue)) && a == b
      when Hash(String, AnyValue)
        b.is_a?(Hash(String, AnyValue)) && a == b
      else
        false
      end
    end

    def hash(hasher)
      case v = @raw
      when Nil
        hasher = 0_u8.hash(hasher)
      when String
        hasher = 1_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Bool
        hasher = 2_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Int64
        hasher = 3_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Float64
        hasher = 4_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Bytes
        hasher = 5_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Array(AnyValue)
        hasher = 6_u8.hash(hasher)
        hasher = v.hash(hasher)
      when Hash(String, AnyValue)
        hasher = 7_u8.hash(hasher)
        hasher = v.hash(hasher)
      end
      hasher
    end
  end

  # `opentelemetry.proto.common.v1.KeyValue`.
  struct KeyValue
    getter key : String
    getter value : AnyValue

    def initialize(@key : String, @value : AnyValue = AnyValue.new)
    end

    def initialize(@key : String, value : AnyValue::Raw | Int32 | Float32)
      @value = AnyValue.new(value)
    end
  end

  # `opentelemetry.proto.common.v1.EntityRef`.
  struct EntityRef
    getter schema_url : String
    getter type : String
    getter id_keys : Array(String)
    getter description_keys : Array(String)

    def initialize(
      @schema_url : String = "",
      @type : String = "",
      @id_keys : Array(String) = [] of String,
      @description_keys : Array(String) = [] of String,
    )
    end
  end

  # `opentelemetry.proto.resource.v1.Resource`.
  struct Resource
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32
    getter entity_refs : Array(EntityRef)

    def initialize(
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
      @entity_refs : Array(EntityRef) = [] of EntityRef,
    )
    end

    def attribute(key : String) : AnyValue?
      @attributes.each do |kv|
        return kv.value if kv.key == key
      end
      nil
    end
  end

  # `opentelemetry.proto.common.v1.InstrumentationScope`.
  struct InstrumentationScope
    getter name : String
    getter version : String
    getter attributes : Array(KeyValue)
    getter dropped_attributes_count : UInt32

    def initialize(
      @name : String = "",
      @version : String = "",
      @attributes : Array(KeyValue) = [] of KeyValue,
      @dropped_attributes_count : UInt32 = 0_u32,
    )
    end
  end

  # OTLP `Export*ServiceResponse.partial_success` payload.
  struct ExportPartialSuccess
    getter rejected_count : Int64
    getter error_message : String

    def initialize(@rejected_count : Int64 = 0_i64, @error_message : String = "")
    end

    def empty? : Bool
      @rejected_count <= 0_i64 && @error_message.empty?
    end
  end

  # `google.rpc.Status` representation for OTLP/HTTP & OTLP/gRPC error responses.
  struct RpcStatus
    CODE_OK                  =  0
    CODE_CANCELLED           =  1
    CODE_UNKNOWN             =  2
    CODE_INVALID_ARGUMENT    =  3
    CODE_DEADLINE_EXCEEDED   =  4
    CODE_NOT_FOUND           =  5
    CODE_ALREADY_EXISTS      =  6
    CODE_PERMISSION_DENIED   =  7
    CODE_RESOURCE_EXHAUSTED  =  8
    CODE_FAILED_PRECONDITION =  9
    CODE_ABORTED             = 10
    CODE_OUT_OF_RANGE        = 11
    CODE_UNIMPLEMENTED       = 12
    CODE_INTERNAL            = 13
    CODE_UNAVAILABLE         = 14
    CODE_DATA_LOSS           = 15
    CODE_UNAUTHENTICATED     = 16

    getter code : Int32
    getter message : String
    getter details : Array(::Protobuf::Any)

    def initialize(
      @code : Int32 = 0,
      @message : String = "",
      @details : Array(::Protobuf::Any) = [] of ::Protobuf::Any,
    )
    end

    def to_proto : Bytes
      OTLP::Protobuf.encode_rpc_status(self)
    end

    def self.from_proto(data : Bytes) : RpcStatus
      OTLP::Protobuf.decode_rpc_status(data)
    end

    def to_otlp_json : String
      OTLP::JSON.encode_rpc_status(self)
    end

    def self.from_otlp_json(data : String | Bytes) : RpcStatus
      OTLP::JSON.decode_rpc_status(data)
    end
  end
end
