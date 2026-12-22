module OTLP
  # Bidirectional canonical OTLP/JSON codec following the OpenTelemetry Proto3
  # JSON mapping.
  #
  # - Encodes canonical camelCase field names, lowercase hex IDs, stringified
  #   64-bit integers, base64 `bytesValue` / `originalPayload`, and OTLP integer
  #   enum values.
  # - Decodes BOTH camelCase and snake_case field names, hex or base64 IDs,
  #   string or numeric 64-bit integers, string or numeric enum values, and
  #   both v0.31 `stackTable` and legacy `locationIndices` Profiles payloads.
  module JSON
    extend self

    # ------------------------------------------------------------------
    # Public API: Traces
    # ------------------------------------------------------------------

    def encode_traces(data : TracesData) : String
      ::JSON.build do |j|
        j.object do
          unless data.resource_spans.empty?
            j.field "resourceSpans" do
              j.array do
                data.resource_spans.each { |rs| write_resource_spans(j, rs) }
              end
            end
          end
        end
      end
    end

    def decode_traces(data : String | Bytes) : TracesData
      root = parse_root_object(data)
      rs_nodes = field_array(root, "resourceSpans", "resource_spans")
      resource_spans = rs_nodes.map { |node| parse_resource_spans(expect_object(node, "resourceSpans[]")) }
      TracesData.new(resource_spans)
    end

    # ------------------------------------------------------------------
    # Public API: Metrics
    # ------------------------------------------------------------------

    def encode_metrics(data : MetricsData) : String
      ::JSON.build do |j|
        j.object do
          unless data.resource_metrics.empty?
            j.field "resourceMetrics" do
              j.array do
                data.resource_metrics.each { |rm| write_resource_metrics(j, rm) }
              end
            end
          end
        end
      end
    end

    def decode_metrics(data : String | Bytes) : MetricsData
      root = parse_root_object(data)
      rm_nodes = field_array(root, "resourceMetrics", "resource_metrics")
      resource_metrics = rm_nodes.map { |node| parse_resource_metrics(expect_object(node, "resourceMetrics[]")) }
      MetricsData.new(resource_metrics)
    end

    # ------------------------------------------------------------------
    # Public API: Logs
    # ------------------------------------------------------------------

    def encode_logs(data : LogsData) : String
      ::JSON.build do |j|
        j.object do
          unless data.resource_logs.empty?
            j.field "resourceLogs" do
              j.array do
                data.resource_logs.each { |rl| write_resource_logs(j, rl) }
              end
            end
          end
        end
      end
    end

    def decode_logs(data : String | Bytes) : LogsData
      root = parse_root_object(data)
      rl_nodes = field_array(root, "resourceLogs", "resource_logs")
      resource_logs = rl_nodes.map { |node| parse_resource_logs(expect_object(node, "resourceLogs[]")) }
      LogsData.new(resource_logs)
    end

    # ------------------------------------------------------------------
    # Public API: Profiles
    # ------------------------------------------------------------------

    def encode_profiles(data : ProfilesData) : String
      ::JSON.build do |j|
        j.object do
          unless data.resource_profiles.empty?
            j.field "resourceProfiles" do
              j.array do
                data.resource_profiles.each { |rp| write_resource_profiles(j, rp) }
              end
            end
          end
          unless data.dictionary.empty?
            j.field "dictionary" { write_profiles_dictionary(j, data.dictionary) }
          end
        end
      end
    end

    def decode_profiles(data : String | Bytes) : ProfilesData
      root = parse_root_object(data)
      dict = if d_node = root["dictionary"]?
               d_node.raw.nil? ? ProfilesDictionary.new : parse_profiles_dictionary(expect_object(d_node, "dictionary"))
             else
               ProfilesDictionary.new
             end
      stack_table = dict.stack_table
      rp_nodes = field_array(root, "resourceProfiles", "resource_profiles")
      resource_profiles = rp_nodes.map { |node| parse_resource_profiles(expect_object(node, "resourceProfiles[]"), stack_table) }
      ProfilesData.new(resource_profiles, dict)
    end

    # ------------------------------------------------------------------
    # Public API: Export Responses
    # ------------------------------------------------------------------

    def encode_export_response(signal : Symbol, partial_success : ExportPartialSuccess? = nil) : String
      rejected_key, _ = export_rejected_keys(signal)
      return "{}" unless partial_success && !partial_success.empty?

      ::JSON.build do |j|
        j.object do
          j.field "partialSuccess" do
            j.object do
              if partial_success.rejected_count > 0
                j.field rejected_key, partial_success.rejected_count.to_s
              end
              unless partial_success.error_message.empty?
                j.field "errorMessage", partial_success.error_message
              end
            end
          end
        end
      end
    end

    def decode_export_response(signal : Symbol, data : String | Bytes) : ExportPartialSuccess?
      camel_key, snake_key = export_rejected_keys(signal)
      root = parse_root_object(data)
      ps_node = field_get(root, "partialSuccess", "partial_success")
      return nil unless ps_node && !ps_node.raw.nil?
      ps = expect_object(ps_node, "partialSuccess")
      rejected = parse_i64(field_get(ps, camel_key, snake_key))
      error_msg = parse_string(field_get(ps, "errorMessage", "error_message"))
      ExportPartialSuccess.new(rejected, error_msg)
    end

    # ------------------------------------------------------------------
    # Public API: google.rpc.Status
    # ------------------------------------------------------------------

    def encode_rpc_status(status : RpcStatus) : String
      ::JSON.build do |j|
        j.object do
          j.field "code", status.code
          j.field "message", status.message unless status.message.empty?
          unless status.details.empty?
            j.field "details" do
              j.array do
                status.details.each do |detail|
                  j.object do
                    j.field "@type", detail.type_url unless detail.type_url.empty?
                    j.field "value", Base64.strict_encode(detail.value) unless detail.value.empty?
                  end
                end
              end
            end
          end
        end
      end
    end

    def decode_rpc_status(data : String | Bytes) : RpcStatus
      root = parse_root_object(data)
      code = parse_i32(root["code"]?)
      message = parse_string(root["message"]?)
      details = [] of ::Protobuf::Any
      if d_node = root["details"]?
        unless d_node.raw.nil?
          arr = expect_array(d_node, "details")
          arr.each do |elem|
            obj = expect_object(elem, "details[]")
            type_url = parse_string(obj["@type"]? || obj["typeUrl"]? || obj["type_url"]?)
            val = if v_node = obj["value"]?
                    v_node.raw.nil? ? Bytes.empty : decode_base64(v_node, "details[].value")
                  else
                    Bytes.empty
                  end
            details << ::Protobuf::Any.new(type_url, val)
          end
        end
      end
      RpcStatus.new(code, message, details)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Parsing Primitives & Field Access
    # ------------------------------------------------------------------

    private def export_rejected_keys(signal : Symbol) : {String, String}
      case signal
      when :traces   then {"rejectedSpans", "rejected_spans"}
      when :metrics  then {"rejectedDataPoints", "rejected_data_points"}
      when :logs     then {"rejectedLogRecords", "rejected_log_records"}
      when :profiles then {"rejectedProfiles", "rejected_profiles"}
      else
        raise Error.new("Unsupported OTLP signal: #{signal.inspect} (expected :traces, :metrics, :logs, or :profiles)")
      end
    end

    private def parse_root_object(data : String | Bytes) : Hash(String, ::JSON::Any)
      str = data.is_a?(String) ? data : String.new(data)
      parsed = ::JSON.parse(str)
      expect_object(parsed, "root")
    rescue ex : ::JSON::ParseException
      raise Error.new("Failed to parse OTLP JSON payload: #{ex.message}", cause: ex)
    end

    private def expect_object(node : ::JSON::Any, context : String) : Hash(String, ::JSON::Any)
      node.as_h? || raise Error.new("Expected JSON object for #{context}, got #{node.raw.class}")
    end

    private def expect_array(node : ::JSON::Any, context : String) : Array(::JSON::Any)
      node.as_a? || raise Error.new("Expected JSON array for #{context}, got #{node.raw.class}")
    end

    @[AlwaysInline]
    private def field_get(obj : Hash(String, ::JSON::Any), camel : String, snake : String) : ::JSON::Any?
      obj[camel]? || obj[snake]?
    end

    private def field_array(obj : Hash(String, ::JSON::Any), camel : String, snake : String) : Array(::JSON::Any)
      node = field_get(obj, camel, snake)
      return [] of ::JSON::Any unless node && !node.raw.nil?
      expect_array(node, camel)
    end

    private def parse_string(node : ::JSON::Any?) : String
      return "" unless node
      return "" if node.raw.nil?
      node.as_s? || raise Error.new("Expected JSON string, got #{node.raw.class}")
    end

    private def parse_bool(node : ::JSON::Any?) : Bool
      return false unless node
      return false if node.raw.nil?
      val = node.as_bool?
      raise Error.new("Expected JSON boolean, got #{node.raw.class}") if val.nil?
      val
    end

    private def parse_i32(node : ::JSON::Any?) : Int32
      parse_i64(node).to_i32
    rescue ex : OverflowError
      raise Error.new("Integer overflow for Int32 field: #{ex.message}", cause: ex)
    end

    private def parse_u32(node : ::JSON::Any?) : UInt32
      parse_u64(node).to_u32
    rescue ex : OverflowError
      raise Error.new("Integer overflow for UInt32 field: #{ex.message}", cause: ex)
    end

    private def parse_i64(node : ::JSON::Any?) : Int64
      return 0_i64 unless node
      case raw = node.raw
      when Nil    then 0_i64
      when Int64  then raw
      when String then raw.to_i64? || raise Error.new("Invalid Int64 string: #{raw.inspect}")
      when Float64
        if raw.finite? && raw.trunc == raw
          raw.to_i64
        else
          raise Error.new("Invalid Int64 value: #{raw}")
        end
      else
        raise Error.new("Expected Int64 or string, got #{raw.class}")
      end
    rescue ex : OverflowError
      raise Error.new("Integer overflow for Int64 field: #{ex.message}", cause: ex)
    end

    private def parse_u64(node : ::JSON::Any?) : UInt64
      return 0_u64 unless node
      case raw = node.raw
      when Nil then 0_u64
      when Int64
        raise Error.new("Negative value for UInt64 field: #{raw}") if raw < 0
        raw.to_u64
      when String
        raw.to_u64? || raise Error.new("Invalid UInt64 string: #{raw.inspect}")
      when Float64
        if raw.finite? && raw >= 0 && raw.trunc == raw
          raw.to_u64
        else
          raise Error.new("Invalid UInt64 value: #{raw}")
        end
      else
        raise Error.new("Expected UInt64 or string, got #{raw.class}")
      end
    rescue ex : OverflowError
      raise Error.new("Integer overflow for UInt64 field: #{ex.message}", cause: ex)
    end

    private def parse_f64(node : ::JSON::Any?) : Float64
      return 0.0 unless node
      case raw = node.raw
      when Nil     then 0.0
      when Float64 then raw
      when Int64   then raw.to_f64
      when String
        case raw
        when "NaN"       then Float64::NAN
        when "Infinity"  then Float64::INFINITY
        when "-Infinity" then -Float64::INFINITY
        else
          raw.to_f64? || raise Error.new("Invalid Float64 string: #{raw.inspect}")
        end
      else
        raise Error.new("Expected Float64 or string, got #{raw.class}")
      end
    end

    private def parse_optional_f64(node : ::JSON::Any?) : Float64?
      return nil unless node && !node.raw.nil?
      parse_f64(node)
    end

    private def write_f64(j : ::JSON::Builder, value : Float64) : Nil
      if value.nan?
        j.string "NaN"
      elsif value.infinite?
        j.string(value > 0 ? "Infinity" : "-Infinity")
      else
        j.number value
      end
    end

    private def decode_base64(node : ::JSON::Any, context : String) : Bytes
      str = node.as_s? || raise Error.new("Expected base64 string for #{context}, got #{node.raw.class}")
      return Bytes.empty if str.empty?
      Base64.decode(str)
    rescue ex : Base64::Error
      raise Error.new("Invalid base64 value for #{context}: #{ex.message}", cause: ex)
    end

    private def all_hex?(str : String) : Bool
      str.each_byte.all? do |b|
        (b >= '0'.ord && b <= '9'.ord) ||
          (b >= 'a'.ord && b <= 'f'.ord) ||
          (b >= 'A'.ord && b <= 'F'.ord)
      end
    end

    # Decodes OTLP/JSON traceId/spanId/parentSpanId/profileId from lowercase or
    # uppercase hex, with standard Proto3 JSON base64 fallback.
    private def decode_id_bytes(node : ::JSON::Any?, expected_bytes : Int32) : Bytes
      return Bytes.empty unless node && !node.raw.nil?
      str = node.as_s? || raise Error.new("Expected string for ID field, got #{node.raw.class}")
      return Bytes.empty if str.empty?

      if str.bytesize == expected_bytes * 2 && all_hex?(str)
        return OTLP.hex_to_bytes(str)
      end

      # Try base64 fallback first if it decodes to expected_bytes (handles unpadded base64
      # that could otherwise happen to be even-length hex digits).
      begin
        decoded = Base64.decode(str)
        return decoded if decoded.size == expected_bytes
      rescue Base64::Error
      end

      if str.bytesize.even? && all_hex?(str)
        return OTLP.hex_to_bytes(str)
      end

      begin
        Base64.decode(str)
      rescue ex : Base64::Error
        raise Error.new("Invalid hex or base64 ID value: #{str.inspect}", cause: ex)
      end
    end

    # ------------------------------------------------------------------
    # Private Helpers: Enum Parsing
    # ------------------------------------------------------------------

    private def parse_span_kind(node : ::JSON::Any?) : SpanKind
      return SpanKind::Unspecified unless node && !node.raw.nil?
      case raw = node.raw
      when Int64
        SpanKind.from_value?(raw.to_i32) || SpanKind::Unspecified
      when String
        if n = raw.to_i32?
          return SpanKind.from_value?(n) || SpanKind::Unspecified
        end
        case raw.upcase
        when "SPAN_KIND_UNSPECIFIED", "UNSPECIFIED" then SpanKind::Unspecified
        when "SPAN_KIND_INTERNAL", "INTERNAL"       then SpanKind::Internal
        when "SPAN_KIND_SERVER", "SERVER"           then SpanKind::Server
        when "SPAN_KIND_CLIENT", "CLIENT"           then SpanKind::Client
        when "SPAN_KIND_PRODUCER", "PRODUCER"       then SpanKind::Producer
        when "SPAN_KIND_CONSUMER", "CONSUMER"       then SpanKind::Consumer
        else                                             SpanKind::Unspecified
        end
      else
        raise Error.new("Expected SpanKind enum or integer, got #{raw.class}")
      end
    end

    private def parse_status_code(node : ::JSON::Any?) : StatusCode
      return StatusCode::Unset unless node && !node.raw.nil?
      case raw = node.raw
      when Int64
        StatusCode.from_value?(raw.to_i32) || StatusCode::Unset
      when String
        if n = raw.to_i32?
          return StatusCode.from_value?(n) || StatusCode::Unset
        end
        case raw.upcase
        when "STATUS_CODE_UNSET", "UNSET" then StatusCode::Unset
        when "STATUS_CODE_OK", "OK"       then StatusCode::Ok
        when "STATUS_CODE_ERROR", "ERROR" then StatusCode::Error
        else                                   StatusCode::Unset
        end
      else
        raise Error.new("Expected StatusCode enum or integer, got #{raw.class}")
      end
    end

    private def parse_temporality(node : ::JSON::Any?) : AggregationTemporality
      return AggregationTemporality::Unspecified unless node && !node.raw.nil?
      case raw = node.raw
      when Int64
        AggregationTemporality.from_value?(raw.to_i32) || AggregationTemporality::Unspecified
      when String
        if n = raw.to_i32?
          return AggregationTemporality.from_value?(n) || AggregationTemporality::Unspecified
        end
        case raw.upcase
        when "AGGREGATION_TEMPORALITY_UNSPECIFIED", "UNSPECIFIED" then AggregationTemporality::Unspecified
        when "AGGREGATION_TEMPORALITY_DELTA", "DELTA"             then AggregationTemporality::Delta
        when "AGGREGATION_TEMPORALITY_CUMULATIVE", "CUMULATIVE"   then AggregationTemporality::Cumulative
        else                                                           AggregationTemporality::Unspecified
        end
      else
        raise Error.new("Expected AggregationTemporality enum or integer, got #{raw.class}")
      end
    end

    private def parse_severity_number(node : ::JSON::Any?) : SeverityNumber
      return SeverityNumber::Unspecified unless node && !node.raw.nil?
      case raw = node.raw
      when Int64
        SeverityNumber.from_value?(raw.to_i32) || SeverityNumber::Unspecified
      when String
        if n = raw.to_i32?
          return SeverityNumber.from_value?(n) || SeverityNumber::Unspecified
        end
        key = raw.upcase.lchop("SEVERITY_NUMBER_")
        case key
        when "UNSPECIFIED" then SeverityNumber::Unspecified
        when "TRACE"       then SeverityNumber::Trace
        when "TRACE2"      then SeverityNumber::Trace2
        when "TRACE3"      then SeverityNumber::Trace3
        when "TRACE4"      then SeverityNumber::Trace4
        when "DEBUG"       then SeverityNumber::Debug
        when "DEBUG2"      then SeverityNumber::Debug2
        when "DEBUG3"      then SeverityNumber::Debug3
        when "DEBUG4"      then SeverityNumber::Debug4
        when "INFO"        then SeverityNumber::Info
        when "INFO2"       then SeverityNumber::Info2
        when "INFO3"       then SeverityNumber::Info3
        when "INFO4"       then SeverityNumber::Info4
        when "WARN"        then SeverityNumber::Warn
        when "WARN2"       then SeverityNumber::Warn2
        when "WARN3"       then SeverityNumber::Warn3
        when "WARN4"       then SeverityNumber::Warn4
        when "ERROR"       then SeverityNumber::Error
        when "ERROR2"      then SeverityNumber::Error2
        when "ERROR3"      then SeverityNumber::Error3
        when "ERROR4"      then SeverityNumber::Error4
        when "FATAL"       then SeverityNumber::Fatal
        when "FATAL2"      then SeverityNumber::Fatal2
        when "FATAL3"      then SeverityNumber::Fatal3
        when "FATAL4"      then SeverityNumber::Fatal4
        else                    SeverityNumber::Unspecified
        end
      else
        raise Error.new("Expected SeverityNumber enum or integer, got #{raw.class}")
      end
    end

    # ------------------------------------------------------------------
    # Private Helpers: Common (AnyValue, KeyValue, Resource, Scope)
    # ------------------------------------------------------------------

    private def write_any_value(j : ::JSON::Builder, val : AnyValue) : Nil
      j.object do
        case raw = val.raw
        when Nil
          # Empty/unset AnyValue encodes as `{}`.
        when String
          j.field "stringValue", raw
        when Bool
          j.field "boolValue", raw
        when Int64
          j.field "intValue", raw.to_s
        when Float64
          j.field "doubleValue" { write_f64(j, raw) }
        when Bytes
          j.field "bytesValue", Base64.strict_encode(raw)
        when Array(AnyValue)
          j.field "arrayValue" do
            j.object do
              j.field "values" do
                j.array do
                  raw.each { |elem| write_any_value(j, elem) }
                end
              end
            end
          end
        when Hash(String, AnyValue)
          j.field "kvlistValue" do
            j.object do
              j.field "values" do
                j.array do
                  raw.each { |k, v| write_key_value(j, KeyValue.new(k, v)) }
                end
              end
            end
          end
        end
      end
    end

    private def parse_any_value(node : ::JSON::Any?) : AnyValue
      return AnyValue.new unless node && !node.raw.nil?
      obj = expect_object(node, "AnyValue")
      if sv = field_get(obj, "stringValue", "string_value")
        AnyValue.new(parse_string(sv))
      elsif bv = field_get(obj, "boolValue", "bool_value")
        AnyValue.new(parse_bool(bv))
      elsif iv = field_get(obj, "intValue", "int_value")
        AnyValue.new(parse_i64(iv))
      elsif dv = field_get(obj, "doubleValue", "double_value")
        AnyValue.new(parse_f64(dv))
      elsif by = field_get(obj, "bytesValue", "bytes_value")
        AnyValue.new(decode_base64(by, "AnyValue.bytesValue"))
      elsif av = field_get(obj, "arrayValue", "array_value")
        if av.raw.nil?
          AnyValue.new([] of AnyValue)
        else
          av_obj = expect_object(av, "AnyValue.arrayValue")
          vals = if vn = av_obj["values"]?
                   vn.raw.nil? ? [] of AnyValue : expect_array(vn, "arrayValue.values").map { |e| parse_any_value(e) }
                 else
                   [] of AnyValue
                 end
          AnyValue.new(vals)
        end
      elsif kv = field_get(obj, "kvlistValue", "kvlist_value")
        if kv.raw.nil?
          AnyValue.new({} of String => AnyValue)
        else
          kv_obj = expect_object(kv, "AnyValue.kvlistValue")
          h = {} of String => AnyValue
          if vn = kv_obj["values"]?
            unless vn.raw.nil?
              expect_array(vn, "kvlistValue.values").each do |entry|
                parsed = parse_key_value(expect_object(entry, "kvlistValue.values[]"))
                h[parsed.key] = parsed.value
              end
            end
          end
          AnyValue.new(h)
        end
      else
        AnyValue.new(nil)
      end
    end

    private def write_key_value(j : ::JSON::Builder, kv : KeyValue) : Nil
      j.object do
        j.field "key", kv.key
        j.field "value" { write_any_value(j, kv.value) }
      end
    end

    private def parse_key_value(obj : Hash(String, ::JSON::Any)) : KeyValue
      key = parse_string(obj["key"]?)
      val = parse_any_value(obj["value"]?)
      KeyValue.new(key, val)
    end

    private def write_attributes_field(j : ::JSON::Builder, name : String, attrs : Array(KeyValue)) : Nil
      return if attrs.empty?
      j.field name do
        j.array do
          attrs.each { |kv| write_key_value(j, kv) }
        end
      end
    end

    private def parse_attributes(obj : Hash(String, ::JSON::Any), camel : String = "attributes", snake : String = "attributes") : Array(KeyValue)
      field_array(obj, camel, snake).map { |e| parse_key_value(expect_object(e, "#{camel}[]")) }
    end

    private def write_entity_ref(j : ::JSON::Builder, ref : EntityRef) : Nil
      j.object do
        j.field "schemaUrl", ref.schema_url unless ref.schema_url.empty?
        j.field "type", ref.type unless ref.type.empty?
        unless ref.id_keys.empty?
          j.field "idKeys" do
            j.array { ref.id_keys.each { |k| j.string k } }
          end
        end
        unless ref.description_keys.empty?
          j.field "descriptionKeys" do
            j.array { ref.description_keys.each { |k| j.string k } }
          end
        end
      end
    end

    private def parse_entity_ref(obj : Hash(String, ::JSON::Any)) : EntityRef
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      type = parse_string(obj["type"]?)
      id_keys = field_array(obj, "idKeys", "id_keys").map { |e| parse_string(e) }
      desc_keys = field_array(obj, "descriptionKeys", "description_keys").map { |e| parse_string(e) }
      EntityRef.new(schema_url, type, id_keys, desc_keys)
    end

    private def write_resource(j : ::JSON::Builder, res : Resource) : Nil
      j.object do
        write_attributes_field(j, "attributes", res.attributes)
        j.field "droppedAttributesCount", res.dropped_attributes_count if res.dropped_attributes_count > 0
        unless res.entity_refs.empty?
          j.field "entityRefs" do
            j.array { res.entity_refs.each { |ref| write_entity_ref(j, ref) } }
          end
        end
      end
    end

    private def parse_optional_resource(obj : Hash(String, ::JSON::Any)) : Resource?
      node = obj["resource"]?
      return nil unless node && !node.raw.nil?
      r = expect_object(node, "resource")
      attrs = parse_attributes(r)
      dropped = parse_u32(field_get(r, "droppedAttributesCount", "dropped_attributes_count"))
      entity_refs = field_array(r, "entityRefs", "entity_refs").map { |e| parse_entity_ref(expect_object(e, "entityRefs[]")) }
      Resource.new(attrs, dropped, entity_refs)
    end

    private def write_scope(j : ::JSON::Builder, scope : InstrumentationScope) : Nil
      j.object do
        j.field "name", scope.name unless scope.name.empty?
        j.field "version", scope.version unless scope.version.empty?
        write_attributes_field(j, "attributes", scope.attributes)
        j.field "droppedAttributesCount", scope.dropped_attributes_count if scope.dropped_attributes_count > 0
      end
    end

    private def parse_optional_scope(obj : Hash(String, ::JSON::Any)) : InstrumentationScope?
      node = obj["scope"]?
      return nil unless node && !node.raw.nil?
      s = expect_object(node, "scope")
      name = parse_string(s["name"]?)
      version = parse_string(s["version"]?)
      attrs = parse_attributes(s)
      dropped = parse_u32(field_get(s, "droppedAttributesCount", "dropped_attributes_count"))
      InstrumentationScope.new(name, version, attrs, dropped)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Traces
    # ------------------------------------------------------------------

    private def write_resource_spans(j : ::JSON::Builder, rs : ResourceSpans) : Nil
      j.object do
        if res = rs.resource
          j.field "resource" { write_resource(j, res) }
        end
        unless rs.scope_spans.empty?
          j.field "scopeSpans" do
            j.array { rs.scope_spans.each { |ss| write_scope_spans(j, ss) } }
          end
        end
        j.field "schemaUrl", rs.schema_url unless rs.schema_url.empty?
      end
    end

    private def parse_resource_spans(obj : Hash(String, ::JSON::Any)) : ResourceSpans
      resource = parse_optional_resource(obj)
      scope_spans = field_array(obj, "scopeSpans", "scope_spans").map { |e| parse_scope_spans(expect_object(e, "scopeSpans[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ResourceSpans.new(resource, scope_spans, schema_url)
    end

    private def write_scope_spans(j : ::JSON::Builder, ss : ScopeSpans) : Nil
      j.object do
        if sc = ss.scope
          j.field "scope" { write_scope(j, sc) }
        end
        unless ss.spans.empty?
          j.field "spans" do
            j.array { ss.spans.each { |sp| write_span(j, sp) } }
          end
        end
        j.field "schemaUrl", ss.schema_url unless ss.schema_url.empty?
      end
    end

    private def parse_scope_spans(obj : Hash(String, ::JSON::Any)) : ScopeSpans
      scope = parse_optional_scope(obj)
      spans = field_array(obj, "spans", "spans").map { |e| parse_span(expect_object(e, "spans[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ScopeSpans.new(scope, spans, schema_url)
    end

    private def write_span(j : ::JSON::Builder, sp : Span) : Nil
      j.object do
        j.field "traceId", sp.trace_id_hex unless sp.trace_id.empty?
        j.field "spanId", sp.span_id_hex unless sp.span_id.empty?
        j.field "traceState", sp.trace_state unless sp.trace_state.empty?
        j.field "parentSpanId", sp.parent_span_id_hex unless sp.parent_span_id.empty?
        j.field "flags", sp.flags if sp.flags > 0
        j.field "name", sp.name unless sp.name.empty?
        j.field "kind", sp.kind.value unless sp.kind == SpanKind::Unspecified
        j.field "startTimeUnixNano", sp.start_time_unix_nano.to_s if sp.start_time_unix_nano > 0
        j.field "endTimeUnixNano", sp.end_time_unix_nano.to_s if sp.end_time_unix_nano > 0
        write_attributes_field(j, "attributes", sp.attributes)
        j.field "droppedAttributesCount", sp.dropped_attributes_count if sp.dropped_attributes_count > 0
        unless sp.events.empty?
          j.field "events" do
            j.array { sp.events.each { |ev| write_span_event(j, ev) } }
          end
        end
        j.field "droppedEventsCount", sp.dropped_events_count if sp.dropped_events_count > 0
        unless sp.links.empty?
          j.field "links" do
            j.array { sp.links.each { |lk| write_span_link(j, lk) } }
          end
        end
        j.field "droppedLinksCount", sp.dropped_links_count if sp.dropped_links_count > 0
        if st = sp.status
          j.field "status" do
            j.object do
              j.field "message", st.message unless st.message.empty?
              j.field "code", st.code.value unless st.code == StatusCode::Unset
            end
          end
        end
      end
    end

    private def parse_span(obj : Hash(String, ::JSON::Any)) : Span
      trace_id = decode_id_bytes(field_get(obj, "traceId", "trace_id"), 16)
      span_id = decode_id_bytes(field_get(obj, "spanId", "span_id"), 8)
      trace_state = parse_string(field_get(obj, "traceState", "trace_state"))
      parent_span_id = decode_id_bytes(field_get(obj, "parentSpanId", "parent_span_id"), 8)
      flags = parse_u32(obj["flags"]?)
      name = parse_string(obj["name"]?)
      kind = parse_span_kind(obj["kind"]?)
      start_ns = parse_u64(field_get(obj, "startTimeUnixNano", "start_time_unix_nano"))
      end_ns = parse_u64(field_get(obj, "endTimeUnixNano", "end_time_unix_nano"))
      attributes = parse_attributes(obj)
      dropped_attrs = parse_u32(field_get(obj, "droppedAttributesCount", "dropped_attributes_count"))
      events = field_array(obj, "events", "events").map { |e| parse_span_event(expect_object(e, "events[]")) }
      dropped_events = parse_u32(field_get(obj, "droppedEventsCount", "dropped_events_count"))
      links = field_array(obj, "links", "links").map { |e| parse_span_link(expect_object(e, "links[]")) }
      dropped_links = parse_u32(field_get(obj, "droppedLinksCount", "dropped_links_count"))
      status = if st_node = obj["status"]?
                 if st_node.raw.nil?
                   nil
                 else
                   st = expect_object(st_node, "Span.status")
                   SpanStatus.new(parse_string(st["message"]?), parse_status_code(st["code"]?))
                 end
               else
                 nil
               end

      Span.new(
        trace_id: trace_id,
        span_id: span_id,
        trace_state: trace_state,
        parent_span_id: parent_span_id,
        flags: flags,
        name: name,
        kind: kind,
        start_time_unix_nano: start_ns,
        end_time_unix_nano: end_ns,
        attributes: attributes,
        dropped_attributes_count: dropped_attrs,
        events: events,
        dropped_events_count: dropped_events,
        links: links,
        dropped_links_count: dropped_links,
        status: status,
      )
    end

    private def write_span_event(j : ::JSON::Builder, ev : SpanEvent) : Nil
      j.object do
        j.field "timeUnixNano", ev.time_unix_nano.to_s if ev.time_unix_nano > 0
        j.field "name", ev.name unless ev.name.empty?
        write_attributes_field(j, "attributes", ev.attributes)
        j.field "droppedAttributesCount", ev.dropped_attributes_count if ev.dropped_attributes_count > 0
      end
    end

    private def parse_span_event(obj : Hash(String, ::JSON::Any)) : SpanEvent
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      name = parse_string(obj["name"]?)
      attrs = parse_attributes(obj)
      dropped = parse_u32(field_get(obj, "droppedAttributesCount", "dropped_attributes_count"))
      SpanEvent.new(time_ns, name, attrs, dropped)
    end

    private def write_span_link(j : ::JSON::Builder, lk : SpanLink) : Nil
      j.object do
        j.field "traceId", lk.trace_id_hex unless lk.trace_id.empty?
        j.field "spanId", lk.span_id_hex unless lk.span_id.empty?
        j.field "traceState", lk.trace_state unless lk.trace_state.empty?
        write_attributes_field(j, "attributes", lk.attributes)
        j.field "droppedAttributesCount", lk.dropped_attributes_count if lk.dropped_attributes_count > 0
        j.field "flags", lk.flags if lk.flags > 0
      end
    end

    private def parse_span_link(obj : Hash(String, ::JSON::Any)) : SpanLink
      trace_id = decode_id_bytes(field_get(obj, "traceId", "trace_id"), 16)
      span_id = decode_id_bytes(field_get(obj, "spanId", "span_id"), 8)
      trace_state = parse_string(field_get(obj, "traceState", "trace_state"))
      attrs = parse_attributes(obj)
      dropped = parse_u32(field_get(obj, "droppedAttributesCount", "dropped_attributes_count"))
      flags = parse_u32(obj["flags"]?)
      SpanLink.new(trace_id, span_id, trace_state, attrs, dropped, flags)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Metrics
    # ------------------------------------------------------------------

    private def write_resource_metrics(j : ::JSON::Builder, rm : ResourceMetrics) : Nil
      j.object do
        if res = rm.resource
          j.field "resource" { write_resource(j, res) }
        end
        unless rm.scope_metrics.empty?
          j.field "scopeMetrics" do
            j.array { rm.scope_metrics.each { |sm| write_scope_metrics(j, sm) } }
          end
        end
        j.field "schemaUrl", rm.schema_url unless rm.schema_url.empty?
      end
    end

    private def parse_resource_metrics(obj : Hash(String, ::JSON::Any)) : ResourceMetrics
      resource = parse_optional_resource(obj)
      scope_metrics = field_array(obj, "scopeMetrics", "scope_metrics").map { |e| parse_scope_metrics(expect_object(e, "scopeMetrics[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ResourceMetrics.new(resource, scope_metrics, schema_url)
    end

    private def write_scope_metrics(j : ::JSON::Builder, sm : ScopeMetrics) : Nil
      j.object do
        if sc = sm.scope
          j.field "scope" { write_scope(j, sc) }
        end
        unless sm.metrics.empty?
          j.field "metrics" do
            j.array { sm.metrics.each { |m| write_metric(j, m) } }
          end
        end
        j.field "schemaUrl", sm.schema_url unless sm.schema_url.empty?
      end
    end

    private def parse_scope_metrics(obj : Hash(String, ::JSON::Any)) : ScopeMetrics
      scope = parse_optional_scope(obj)
      metrics = field_array(obj, "metrics", "metrics").map { |e| parse_metric(expect_object(e, "metrics[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ScopeMetrics.new(scope, metrics, schema_url)
    end

    private def write_metric(j : ::JSON::Builder, m : Metric) : Nil
      j.object do
        j.field "name", m.name unless m.name.empty?
        j.field "description", m.description unless m.description.empty?
        j.field "unit", m.unit unless m.unit.empty?
        case data = m.data
        when Gauge
          j.field "gauge" do
            j.object do
              unless data.data_points.empty?
                j.field "dataPoints" do
                  j.array { data.data_points.each { |dp| write_number_data_point(j, dp) } }
                end
              end
            end
          end
        when Sum
          j.field "sum" do
            j.object do
              unless data.data_points.empty?
                j.field "dataPoints" do
                  j.array { data.data_points.each { |dp| write_number_data_point(j, dp) } }
                end
              end
              unless data.aggregation_temporality == AggregationTemporality::Unspecified
                j.field "aggregationTemporality", data.aggregation_temporality.value
              end
              j.field "isMonotonic", true if data.is_monotonic?
            end
          end
        when Histogram
          j.field "histogram" do
            j.object do
              unless data.data_points.empty?
                j.field "dataPoints" do
                  j.array { data.data_points.each { |dp| write_histogram_data_point(j, dp) } }
                end
              end
              unless data.aggregation_temporality == AggregationTemporality::Unspecified
                j.field "aggregationTemporality", data.aggregation_temporality.value
              end
            end
          end
        when ExponentialHistogram
          j.field "exponentialHistogram" do
            j.object do
              unless data.data_points.empty?
                j.field "dataPoints" do
                  j.array { data.data_points.each { |dp| write_exp_histogram_data_point(j, dp) } }
                end
              end
              unless data.aggregation_temporality == AggregationTemporality::Unspecified
                j.field "aggregationTemporality", data.aggregation_temporality.value
              end
            end
          end
        when Summary
          j.field "summary" do
            j.object do
              unless data.data_points.empty?
                j.field "dataPoints" do
                  j.array { data.data_points.each { |dp| write_summary_data_point(j, dp) } }
                end
              end
            end
          end
        end
        write_attributes_field(j, "metadata", m.metadata)
      end
    end

    private def parse_metric(obj : Hash(String, ::JSON::Any)) : Metric
      name = parse_string(obj["name"]?)
      description = parse_string(obj["description"]?)
      unit = parse_string(obj["unit"]?)
      metadata = parse_attributes(obj, "metadata", "metadata")

      data : MetricData = if g = obj["gauge"]?
        g_obj = expect_object(g, "Metric.gauge")
        dps = field_array(g_obj, "dataPoints", "data_points").map { |e| parse_number_data_point(expect_object(e, "gauge.dataPoints[]")) }
        Gauge.new(dps)
      elsif s = obj["sum"]?
        s_obj = expect_object(s, "Metric.sum")
        dps = field_array(s_obj, "dataPoints", "data_points").map { |e| parse_number_data_point(expect_object(e, "sum.dataPoints[]")) }
        temp = parse_temporality(field_get(s_obj, "aggregationTemporality", "aggregation_temporality"))
        mono = parse_bool(field_get(s_obj, "isMonotonic", "is_monotonic"))
        Sum.new(dps, temp, mono)
      elsif h = obj["histogram"]?
        h_obj = expect_object(h, "Metric.histogram")
        dps = field_array(h_obj, "dataPoints", "data_points").map { |e| parse_histogram_data_point(expect_object(e, "histogram.dataPoints[]")) }
        temp = parse_temporality(field_get(h_obj, "aggregationTemporality", "aggregation_temporality"))
        Histogram.new(dps, temp)
      elsif eh = field_get(obj, "exponentialHistogram", "exponential_histogram")
        eh_obj = expect_object(eh, "Metric.exponentialHistogram")
        dps = field_array(eh_obj, "dataPoints", "data_points").map { |e| parse_exp_histogram_data_point(expect_object(e, "exponentialHistogram.dataPoints[]")) }
        temp = parse_temporality(field_get(eh_obj, "aggregationTemporality", "aggregation_temporality"))
        ExponentialHistogram.new(dps, temp)
      elsif sm = obj["summary"]?
        sm_obj = expect_object(sm, "Metric.summary")
        dps = field_array(sm_obj, "dataPoints", "data_points").map { |e| parse_summary_data_point(expect_object(e, "summary.dataPoints[]")) }
        Summary.new(dps)
      else
        Gauge.new
      end

      Metric.new(name, description, unit, data, metadata)
    end

    private def write_exemplar(j : ::JSON::Builder, ex : Exemplar) : Nil
      j.object do
        write_attributes_field(j, "filteredAttributes", ex.filtered_attributes)
        j.field "timeUnixNano", ex.time_unix_nano.to_s if ex.time_unix_nano > 0
        case v = ex.value
        when Int64
          j.field "asInt", v.to_s
        when Float64
          j.field "asDouble" { write_f64(j, v) }
        end
        j.field "spanId", ex.span_id_hex unless ex.span_id.empty?
        j.field "traceId", ex.trace_id_hex unless ex.trace_id.empty?
      end
    end

    private def parse_exemplar(obj : Hash(String, ::JSON::Any)) : Exemplar
      filtered = parse_attributes(obj, "filteredAttributes", "filtered_attributes")
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      value : Int64 | Float64 = if ai = field_get(obj, "asInt", "as_int")
        parse_i64(ai)
      elsif ad = field_get(obj, "asDouble", "as_double")
        parse_f64(ad)
      else
        0.0
      end
      span_id = decode_id_bytes(field_get(obj, "spanId", "span_id"), 8)
      trace_id = decode_id_bytes(field_get(obj, "traceId", "trace_id"), 16)
      Exemplar.new(filtered, time_ns, value, span_id, trace_id)
    end

    private def write_exemplars_field(j : ::JSON::Builder, exemplars : Array(Exemplar)) : Nil
      return if exemplars.empty?
      j.field "exemplars" do
        j.array { exemplars.each { |ex| write_exemplar(j, ex) } }
      end
    end

    private def parse_exemplars(obj : Hash(String, ::JSON::Any)) : Array(Exemplar)
      field_array(obj, "exemplars", "exemplars").map { |e| parse_exemplar(expect_object(e, "exemplars[]")) }
    end

    private def write_number_data_point(j : ::JSON::Builder, dp : NumberDataPoint) : Nil
      j.object do
        write_attributes_field(j, "attributes", dp.attributes)
        j.field "startTimeUnixNano", dp.start_time_unix_nano.to_s if dp.start_time_unix_nano > 0
        j.field "timeUnixNano", dp.time_unix_nano.to_s if dp.time_unix_nano > 0
        case v = dp.value
        when Int64
          j.field "asInt", v.to_s
        when Float64
          j.field "asDouble" { write_f64(j, v) }
        end
        write_exemplars_field(j, dp.exemplars)
        j.field "flags", dp.flags if dp.flags > 0
      end
    end

    private def parse_number_data_point(obj : Hash(String, ::JSON::Any)) : NumberDataPoint
      attrs = parse_attributes(obj)
      start_ns = parse_u64(field_get(obj, "startTimeUnixNano", "start_time_unix_nano"))
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      value : Int64 | Float64 = if ai = field_get(obj, "asInt", "as_int")
        parse_i64(ai)
      elsif ad = field_get(obj, "asDouble", "as_double")
        parse_f64(ad)
      else
        0.0
      end
      exemplars = parse_exemplars(obj)
      flags = parse_u32(obj["flags"]?)
      NumberDataPoint.new(attrs, start_ns, time_ns, value, exemplars, flags)
    end

    private def write_histogram_data_point(j : ::JSON::Builder, dp : HistogramDataPoint) : Nil
      j.object do
        write_attributes_field(j, "attributes", dp.attributes)
        j.field "startTimeUnixNano", dp.start_time_unix_nano.to_s if dp.start_time_unix_nano > 0
        j.field "timeUnixNano", dp.time_unix_nano.to_s if dp.time_unix_nano > 0
        j.field "count", dp.count.to_s if dp.count > 0
        if s = dp.sum
          j.field "sum" { write_f64(j, s) }
        end
        unless dp.bucket_counts.empty?
          j.field "bucketCounts" do
            j.array { dp.bucket_counts.each { |c| j.string c.to_s } }
          end
        end
        unless dp.explicit_bounds.empty?
          j.field "explicitBounds" do
            j.array { dp.explicit_bounds.each { |b| write_f64(j, b) } }
          end
        end
        write_exemplars_field(j, dp.exemplars)
        j.field "flags", dp.flags if dp.flags > 0
        if mn = dp.min
          j.field "min" { write_f64(j, mn) }
        end
        if mx = dp.max
          j.field "max" { write_f64(j, mx) }
        end
      end
    end

    private def parse_histogram_data_point(obj : Hash(String, ::JSON::Any)) : HistogramDataPoint
      attrs = parse_attributes(obj)
      start_ns = parse_u64(field_get(obj, "startTimeUnixNano", "start_time_unix_nano"))
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      count = parse_u64(obj["count"]?)
      sum = parse_optional_f64(obj["sum"]?)
      bucket_counts = field_array(obj, "bucketCounts", "bucket_counts").map { |v| parse_u64(v) }
      explicit_bounds = field_array(obj, "explicitBounds", "explicit_bounds").map { |v| parse_f64(v) }
      exemplars = parse_exemplars(obj)
      flags = parse_u32(obj["flags"]?)
      min = parse_optional_f64(obj["min"]?)
      max = parse_optional_f64(obj["max"]?)
      HistogramDataPoint.new(attrs, start_ns, time_ns, count, sum, bucket_counts, explicit_bounds, exemplars, flags, min, max)
    end

    private def write_exp_histogram_buckets(j : ::JSON::Builder, buckets : ExponentialHistogramBuckets) : Nil
      j.object do
        j.field "offset", buckets.offset if buckets.offset != 0
        unless buckets.bucket_counts.empty?
          j.field "bucketCounts" do
            j.array { buckets.bucket_counts.each { |c| j.string c.to_s } }
          end
        end
      end
    end

    private def parse_exp_histogram_buckets(node : ::JSON::Any?) : ExponentialHistogramBuckets
      return ExponentialHistogramBuckets.new unless node && !node.raw.nil?
      obj = expect_object(node, "ExponentialHistogramBuckets")
      offset = parse_i32(obj["offset"]?)
      counts = field_array(obj, "bucketCounts", "bucket_counts").map { |v| parse_u64(v) }
      ExponentialHistogramBuckets.new(offset, counts)
    end

    private def write_exp_histogram_data_point(j : ::JSON::Builder, dp : ExponentialHistogramDataPoint) : Nil
      j.object do
        write_attributes_field(j, "attributes", dp.attributes)
        j.field "startTimeUnixNano", dp.start_time_unix_nano.to_s if dp.start_time_unix_nano > 0
        j.field "timeUnixNano", dp.time_unix_nano.to_s if dp.time_unix_nano > 0
        j.field "count", dp.count.to_s if dp.count > 0
        if s = dp.sum
          j.field "sum" { write_f64(j, s) }
        end
        j.field "scale", dp.scale if dp.scale != 0
        j.field "zeroCount", dp.zero_count.to_s if dp.zero_count > 0
        if dp.positive.offset != 0 || !dp.positive.bucket_counts.empty?
          j.field "positive" { write_exp_histogram_buckets(j, dp.positive) }
        end
        if dp.negative.offset != 0 || !dp.negative.bucket_counts.empty?
          j.field "negative" { write_exp_histogram_buckets(j, dp.negative) }
        end
        j.field "flags", dp.flags if dp.flags > 0
        write_exemplars_field(j, dp.exemplars)
        if mn = dp.min
          j.field "min" { write_f64(j, mn) }
        end
        if mx = dp.max
          j.field "max" { write_f64(j, mx) }
        end
        if dp.zero_threshold != 0.0
          j.field "zeroThreshold" { write_f64(j, dp.zero_threshold) }
        end
      end
    end

    private def parse_exp_histogram_data_point(obj : Hash(String, ::JSON::Any)) : ExponentialHistogramDataPoint
      attrs = parse_attributes(obj)
      start_ns = parse_u64(field_get(obj, "startTimeUnixNano", "start_time_unix_nano"))
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      count = parse_u64(obj["count"]?)
      sum = parse_optional_f64(obj["sum"]?)
      scale = parse_i32(obj["scale"]?)
      zero_count = parse_u64(field_get(obj, "zeroCount", "zero_count"))
      positive = parse_exp_histogram_buckets(obj["positive"]?)
      negative = parse_exp_histogram_buckets(obj["negative"]?)
      flags = parse_u32(obj["flags"]?)
      exemplars = parse_exemplars(obj)
      min = parse_optional_f64(obj["min"]?)
      max = parse_optional_f64(obj["max"]?)
      zero_threshold = parse_f64(field_get(obj, "zeroThreshold", "zero_threshold"))
      ExponentialHistogramDataPoint.new(
        attrs, start_ns, time_ns, count, sum, scale, zero_count,
        positive, negative, flags, exemplars, min, max, zero_threshold,
      )
    end

    private def write_summary_data_point(j : ::JSON::Builder, dp : SummaryDataPoint) : Nil
      j.object do
        write_attributes_field(j, "attributes", dp.attributes)
        j.field "startTimeUnixNano", dp.start_time_unix_nano.to_s if dp.start_time_unix_nano > 0
        j.field "timeUnixNano", dp.time_unix_nano.to_s if dp.time_unix_nano > 0
        j.field "count", dp.count.to_s if dp.count > 0
        if dp.sum != 0.0
          j.field "sum" { write_f64(j, dp.sum) }
        end
        unless dp.quantile_values.empty?
          j.field "quantileValues" do
            j.array do
              dp.quantile_values.each do |qv|
                j.object do
                  j.field "quantile" { write_f64(j, qv.quantile) } if qv.quantile != 0.0
                  j.field "value" { write_f64(j, qv.value) } if qv.value != 0.0
                end
              end
            end
          end
        end
        j.field "flags", dp.flags if dp.flags > 0
      end
    end

    private def parse_summary_data_point(obj : Hash(String, ::JSON::Any)) : SummaryDataPoint
      attrs = parse_attributes(obj)
      start_ns = parse_u64(field_get(obj, "startTimeUnixNano", "start_time_unix_nano"))
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      count = parse_u64(obj["count"]?)
      sum = parse_f64(obj["sum"]?)
      qvs = field_array(obj, "quantileValues", "quantile_values").map do |e|
        qo = expect_object(e, "quantileValues[]")
        QuantileValue.new(parse_f64(qo["quantile"]?), parse_f64(qo["value"]?))
      end
      flags = parse_u32(obj["flags"]?)
      SummaryDataPoint.new(attrs, start_ns, time_ns, count, sum, qvs, flags)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Logs
    # ------------------------------------------------------------------

    private def write_resource_logs(j : ::JSON::Builder, rl : ResourceLogs) : Nil
      j.object do
        if res = rl.resource
          j.field "resource" { write_resource(j, res) }
        end
        unless rl.scope_logs.empty?
          j.field "scopeLogs" do
            j.array { rl.scope_logs.each { |sl| write_scope_logs(j, sl) } }
          end
        end
        j.field "schemaUrl", rl.schema_url unless rl.schema_url.empty?
      end
    end

    private def parse_resource_logs(obj : Hash(String, ::JSON::Any)) : ResourceLogs
      resource = parse_optional_resource(obj)
      scope_logs = field_array(obj, "scopeLogs", "scope_logs").map { |e| parse_scope_logs(expect_object(e, "scopeLogs[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ResourceLogs.new(resource, scope_logs, schema_url)
    end

    private def write_scope_logs(j : ::JSON::Builder, sl : ScopeLogs) : Nil
      j.object do
        if sc = sl.scope
          j.field "scope" { write_scope(j, sc) }
        end
        unless sl.log_records.empty?
          j.field "logRecords" do
            j.array { sl.log_records.each { |lr| write_log_record(j, lr) } }
          end
        end
        j.field "schemaUrl", sl.schema_url unless sl.schema_url.empty?
      end
    end

    private def parse_scope_logs(obj : Hash(String, ::JSON::Any)) : ScopeLogs
      scope = parse_optional_scope(obj)
      log_records = field_array(obj, "logRecords", "log_records").map { |e| parse_log_record(expect_object(e, "logRecords[]")) }
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ScopeLogs.new(scope, log_records, schema_url)
    end

    private def write_log_record(j : ::JSON::Builder, lr : LogRecord) : Nil
      j.object do
        j.field "timeUnixNano", lr.time_unix_nano.to_s if lr.time_unix_nano > 0
        j.field "observedTimeUnixNano", lr.observed_time_unix_nano.to_s if lr.observed_time_unix_nano > 0
        j.field "severityNumber", lr.severity_number.value unless lr.severity_number == SeverityNumber::Unspecified
        j.field "severityText", lr.severity_text unless lr.severity_text.empty?
        if body = lr.body
          j.field "body" { write_any_value(j, body) }
        end
        write_attributes_field(j, "attributes", lr.attributes)
        j.field "droppedAttributesCount", lr.dropped_attributes_count if lr.dropped_attributes_count > 0
        j.field "flags", lr.flags if lr.flags > 0
        j.field "traceId", lr.trace_id_hex unless lr.trace_id.empty?
        j.field "spanId", lr.span_id_hex unless lr.span_id.empty?
        j.field "eventName", lr.event_name unless lr.event_name.empty?
      end
    end

    private def parse_log_record(obj : Hash(String, ::JSON::Any)) : LogRecord
      time_ns = parse_u64(field_get(obj, "timeUnixNano", "time_unix_nano"))
      observed_ns = parse_u64(field_get(obj, "observedTimeUnixNano", "observed_time_unix_nano"))
      severity_number = parse_severity_number(field_get(obj, "severityNumber", "severity_number"))
      severity_text = parse_string(field_get(obj, "severityText", "severity_text"))
      body = if bn = obj["body"]?
               bn.raw.nil? ? nil : parse_any_value(bn)
             else
               nil
             end
      attrs = parse_attributes(obj)
      dropped = parse_u32(field_get(obj, "droppedAttributesCount", "dropped_attributes_count"))
      flags = parse_u32(obj["flags"]?)
      trace_id = decode_id_bytes(field_get(obj, "traceId", "trace_id"), 16)
      span_id = decode_id_bytes(field_get(obj, "spanId", "span_id"), 8)
      event_name = parse_string(field_get(obj, "eventName", "event_name"))

      LogRecord.new(
        time_unix_nano: time_ns,
        observed_time_unix_nano: observed_ns,
        severity_number: severity_number,
        severity_text: severity_text,
        body: body,
        attributes: attrs,
        dropped_attributes_count: dropped,
        flags: flags,
        trace_id: trace_id,
        span_id: span_id,
        event_name: event_name,
      )
    end

    # ------------------------------------------------------------------
    # Private Helpers: Profiles
    # ------------------------------------------------------------------

    private def write_profiles_dictionary(j : ::JSON::Builder, dict : ProfilesDictionary) : Nil
      j.object do
        unless dict.mapping_table.empty?
          j.field "mappingTable" do
            j.array do
              dict.mapping_table.each do |m|
                j.object do
                  j.field "memoryStart", m.memory_start.to_s if m.memory_start > 0
                  j.field "memoryLimit", m.memory_limit.to_s if m.memory_limit > 0
                  j.field "fileOffset", m.file_offset.to_s if m.file_offset > 0
                  j.field "filenameStrindex", m.filename_strindex if m.filename_strindex != 0
                  write_i32_array_field(j, "attributeIndices", m.attribute_indices)
                end
              end
            end
          end
        end
        unless dict.location_table.empty?
          j.field "locationTable" do
            j.array do
              dict.location_table.each do |loc|
                j.object do
                  j.field "mappingIndex", loc.mapping_index if loc.mapping_index != 0
                  j.field "address", loc.address.to_s if loc.address > 0
                  unless loc.lines.empty?
                    j.field "line" do
                      j.array do
                        loc.lines.each do |ln|
                          j.object do
                            j.field "functionIndex", ln.function_index if ln.function_index != 0
                            j.field "line", ln.line.to_s if ln.line != 0
                            j.field "column", ln.column.to_s if ln.column != 0
                          end
                        end
                      end
                    end
                  end
                  write_i32_array_field(j, "attributeIndices", loc.attribute_indices)
                end
              end
            end
          end
        end
        unless dict.function_table.empty?
          j.field "functionTable" do
            j.array do
              dict.function_table.each do |f|
                j.object do
                  j.field "nameStrindex", f.name_strindex if f.name_strindex != 0
                  j.field "systemNameStrindex", f.system_name_strindex if f.system_name_strindex != 0
                  j.field "filenameStrindex", f.filename_strindex if f.filename_strindex != 0
                  j.field "startLine", f.start_line.to_s if f.start_line != 0
                end
              end
            end
          end
        end
        unless dict.link_table.empty?
          j.field "linkTable" do
            j.array do
              dict.link_table.each do |lk|
                j.object do
                  j.field "traceId", lk.trace_id_hex unless lk.trace_id.empty?
                  j.field "spanId", lk.span_id_hex unless lk.span_id.empty?
                end
              end
            end
          end
        end
        unless dict.string_table.empty?
          j.field "stringTable" do
            j.array { dict.string_table.each { |s| j.string s } }
          end
        end
        unless dict.attribute_table.empty?
          j.field "attributeTable" do
            j.array do
              dict.attribute_table.each do |kvu|
                j.object do
                  j.field "keyStrindex", kvu.key_strindex if kvu.key_strindex != 0
                  unless kvu.value.empty?
                    j.field "value" { write_any_value(j, kvu.value) }
                  end
                  j.field "unitStrindex", kvu.unit_strindex if kvu.unit_strindex != 0
                end
              end
            end
          end
        end
        unless dict.stack_table.empty?
          j.field "stackTable" do
            j.array do
              dict.stack_table.each do |st|
                j.object do
                  write_i32_array_field(j, "locationIndices", st.location_indices)
                end
              end
            end
          end
        end
      end
    end

    private def parse_profiles_dictionary(obj : Hash(String, ::JSON::Any)) : ProfilesDictionary
      strings = field_array(obj, "stringTable", "string_table").map { |e| parse_string(e) }

      mappings = field_array(obj, "mappingTable", "mapping_table").map do |e|
        m = expect_object(e, "mappingTable[]")
        ProfileMapping.new(
          memory_start: parse_u64(field_get(m, "memoryStart", "memory_start")),
          memory_limit: parse_u64(field_get(m, "memoryLimit", "memory_limit")),
          file_offset: parse_u64(field_get(m, "fileOffset", "file_offset")),
          filename_strindex: parse_i32(field_get(m, "filenameStrindex", "filename_strindex")),
          attribute_indices: field_array(m, "attributeIndices", "attribute_indices").map { |v| parse_i32(v) },
        )
      end

      locations = field_array(obj, "locationTable", "location_table").map do |e|
        loc = expect_object(e, "locationTable[]")
        lines = field_array(loc, "line", "lines").map do |le|
          ln = expect_object(le, "locationTable[].line[]")
          ProfileLine.new(
            function_index: parse_i32(field_get(ln, "functionIndex", "function_index")),
            line: parse_i64(ln["line"]?),
            column: parse_i64(ln["column"]?),
          )
        end
        ProfileLocation.new(
          mapping_index: parse_i32(field_get(loc, "mappingIndex", "mapping_index")),
          address: parse_u64(loc["address"]?),
          lines: lines,
          attribute_indices: field_array(loc, "attributeIndices", "attribute_indices").map { |v| parse_i32(v) },
        )
      end

      functions = field_array(obj, "functionTable", "function_table").map do |e|
        f = expect_object(e, "functionTable[]")
        ProfileFunction.new(
          name_strindex: parse_i32(field_get(f, "nameStrindex", "name_strindex")),
          system_name_strindex: parse_i32(field_get(f, "systemNameStrindex", "system_name_strindex")),
          filename_strindex: parse_i32(field_get(f, "filenameStrindex", "filename_strindex")),
          start_line: parse_i64(field_get(f, "startLine", "start_line")),
        )
      end

      links = field_array(obj, "linkTable", "link_table").map do |e|
        lk = expect_object(e, "linkTable[]")
        ProfileLink.new(
          trace_id: decode_id_bytes(field_get(lk, "traceId", "trace_id"), 16),
          span_id: decode_id_bytes(field_get(lk, "spanId", "span_id"), 8),
        )
      end

      attributes = field_array(obj, "attributeTable", "attribute_table").map do |e|
        a = expect_object(e, "attributeTable[]")
        key_idx = if kn = field_get(a, "keyStrindex", "key_strindex")
                    parse_i32(kn)
                  elsif legacy_k = a["key"]?
                    intern_string(strings, parse_string(legacy_k))
                  else
                    0
                  end
        val = parse_any_value(a["value"]?)
        unit_idx = parse_i32(field_get(a, "unitStrindex", "unit_strindex"))
        KeyValueAndUnit.new(key_idx, val, unit_idx)
      end

      stacks = field_array(obj, "stackTable", "stack_table").map do |e|
        st = expect_object(e, "stackTable[]")
        ProfileStack.new(field_array(st, "locationIndices", "location_indices").map { |v| parse_i32(v) })
      end

      ProfilesDictionary.new(mappings, locations, functions, links, strings, attributes, stacks)
    end

    private def intern_string(strings : Array(String), value : String) : Int32
      strings << "" if strings.empty?
      return 0 if value.empty?
      if idx = strings.index(value)
        return idx
      end
      idx = strings.size
      strings << value
      idx
    end

    private def write_value_type(j : ::JSON::Builder, vt : ProfileValueType) : Nil
      j.object do
        j.field "typeStrindex", vt.type_strindex if vt.type_strindex != 0
        j.field "unitStrindex", vt.unit_strindex if vt.unit_strindex != 0
        unless vt.aggregation_temporality == AggregationTemporality::Unspecified
          j.field "aggregationTemporality", vt.aggregation_temporality.value
        end
      end
    end

    private def parse_value_type(obj : Hash(String, ::JSON::Any)) : ProfileValueType
      ProfileValueType.new(
        type_strindex: parse_i32(field_get(obj, "typeStrindex", "type_strindex")),
        unit_strindex: parse_i32(field_get(obj, "unitStrindex", "unit_strindex")),
        aggregation_temporality: parse_temporality(field_get(obj, "aggregationTemporality", "aggregation_temporality")),
      )
    end

    private def write_resource_profiles(j : ::JSON::Builder, rp : ResourceProfiles) : Nil
      j.object do
        if res = rp.resource
          j.field "resource" { write_resource(j, res) }
        end
        unless rp.scope_profiles.empty?
          j.field "scopeProfiles" do
            j.array { rp.scope_profiles.each { |sp| write_scope_profiles(j, sp) } }
          end
        end
        j.field "schemaUrl", rp.schema_url unless rp.schema_url.empty?
      end
    end

    private def parse_resource_profiles(obj : Hash(String, ::JSON::Any), stack_table : Array(ProfileStack)) : ResourceProfiles
      resource = parse_optional_resource(obj)
      scope_profiles = field_array(obj, "scopeProfiles", "scope_profiles").map do |e|
        parse_scope_profiles(expect_object(e, "scopeProfiles[]"), stack_table)
      end
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ResourceProfiles.new(resource, scope_profiles, schema_url)
    end

    private def write_scope_profiles(j : ::JSON::Builder, sp : ScopeProfiles) : Nil
      j.object do
        if sc = sp.scope
          j.field "scope" { write_scope(j, sc) }
        end
        unless sp.profiles.empty?
          j.field "profiles" do
            j.array { sp.profiles.each { |p| write_profile(j, p) } }
          end
        end
        j.field "schemaUrl", sp.schema_url unless sp.schema_url.empty?
      end
    end

    private def parse_scope_profiles(obj : Hash(String, ::JSON::Any), stack_table : Array(ProfileStack)) : ScopeProfiles
      scope = parse_optional_scope(obj)
      profiles = field_array(obj, "profiles", "profiles").map do |e|
        parse_profile(expect_object(e, "profiles[]"), stack_table)
      end
      schema_url = parse_string(field_get(obj, "schemaUrl", "schema_url"))
      ScopeProfiles.new(scope, profiles, schema_url)
    end

    private def write_profile(j : ::JSON::Builder, prof : Profile) : Nil
      j.object do
        unless prof.sample_types.empty?
          j.field "sampleType" do
            j.array { prof.sample_types.each { |vt| write_value_type(j, vt) } }
          end
        end
        unless prof.samples.empty?
          j.field "samples" do
            j.array { prof.samples.each { |s| write_profile_sample(j, s) } }
          end
        end
        j.field "timeUnixNano", prof.time_unix_nano.to_s if prof.time_unix_nano > 0
        j.field "durationNano", prof.duration_nano.to_s if prof.duration_nano > 0
        if pt = prof.period_type
          j.field "periodType" { write_value_type(j, pt) }
        end
        j.field "period", prof.period.to_s if prof.period != 0
        j.field "profileId", prof.profile_id_hex unless prof.profile_id.empty?
        j.field "droppedAttributesCount", prof.dropped_attributes_count if prof.dropped_attributes_count > 0
        j.field "originalPayloadFormat", prof.original_payload_format unless prof.original_payload_format.empty?
        j.field "originalPayload", Base64.strict_encode(prof.original_payload) unless prof.original_payload.empty?
        write_i32_array_field(j, "attributeIndices", prof.attribute_indices)
      end
    end

    private def write_profile_sample(j : ::JSON::Builder, samp : ProfileSample) : Nil
      j.object do
        j.field "stackIndex", samp.stack_index if samp.stack_index != 0
        unless samp.values.empty?
          j.field "values" do
            j.array { samp.values.each { |v| j.string v.to_s } }
          end
        end
        write_i32_array_field(j, "attributeIndices", samp.attribute_indices)
        j.field "linkIndex", samp.link_index if samp.link_index != 0
        unless samp.timestamps_unix_nano.empty?
          j.field "timestampsUnixNano" do
            j.array { samp.timestamps_unix_nano.each { |t| j.string t.to_s } }
          end
        end
      end
    end

    private def parse_profile(obj : Hash(String, ::JSON::Any), stack_table : Array(ProfileStack)) : Profile
      sample_types = [] of ProfileValueType
      if st_node = field_get(obj, "sampleType", "sample_type")
        if arr = st_node.as_a?
          arr.each { |e| sample_types << parse_value_type(expect_object(e, "sampleType[]")) }
        elsif h = st_node.as_h?
          sample_types << parse_value_type(h)
        elsif !st_node.raw.nil?
          raise Error.new("Expected array or object for Profile.sampleType, got #{st_node.raw.class}")
        end
      end

      legacy_loc_indices = field_array(obj, "locationIndices", "location_indices").map { |v| parse_i32(v) }
      sample_nodes = if sn = obj["samples"]? || obj["sample"]?
                       sn.raw.nil? ? [] of ::JSON::Any : expect_array(sn, "Profile.samples")
                     else
                       [] of ::JSON::Any
                     end
      samples = sample_nodes.map do |e|
        parse_profile_sample(expect_object(e, "Profile.samples[]"), legacy_loc_indices, stack_table)
      end

      time_node = obj["timeUnixNano"]? || obj["time_unix_nano"]? || obj["timeNanos"]? || obj["time_nanos"]?
      dur_node = obj["durationNano"]? || obj["duration_nano"]? || obj["durationNanos"]? || obj["duration_nanos"]?

      period_type = if pt = field_get(obj, "periodType", "period_type")
                      pt.raw.nil? ? nil : parse_value_type(expect_object(pt, "Profile.periodType"))
                    else
                      nil
                    end

      original_payload = if op = field_get(obj, "originalPayload", "original_payload")
                           op.raw.nil? ? Bytes.empty : decode_base64(op, "Profile.originalPayload")
                         else
                           Bytes.empty
                         end

      Profile.new(
        sample_types: sample_types,
        samples: samples,
        time_unix_nano: parse_u64(time_node),
        duration_nano: parse_u64(dur_node),
        period_type: period_type,
        period: parse_i64(obj["period"]?),
        profile_id: decode_id_bytes(field_get(obj, "profileId", "profile_id"), 16),
        dropped_attributes_count: parse_u32(field_get(obj, "droppedAttributesCount", "dropped_attributes_count")),
        original_payload_format: parse_string(field_get(obj, "originalPayloadFormat", "original_payload_format")),
        original_payload: original_payload,
        attribute_indices: field_array(obj, "attributeIndices", "attribute_indices").map { |v| parse_i32(v) },
      )
    end

    private def parse_profile_sample(
      obj : Hash(String, ::JSON::Any),
      legacy_loc_indices : Array(Int32),
      stack_table : Array(ProfileStack),
    ) : ProfileSample
      stack_index = if si = field_get(obj, "stackIndex", "stack_index")
                      parse_i32(si)
                    else
                      lstart = parse_i32(field_get(obj, "locationsStartIndex", "locations_start_index"))
                      llen = parse_i32(field_get(obj, "locationsLength", "locations_length"))
                      resolved_locs = if llen > 0 && !legacy_loc_indices.empty?
                                        slice_end = Math.min(lstart + llen, legacy_loc_indices.size)
                                        lstart < slice_end ? legacy_loc_indices[lstart...slice_end] : [] of Int32
                                      else
                                        field_array(obj, "locationIndex", "location_index").map { |v| parse_i32(v) }
                                      end
                      if resolved_locs.empty?
                        0
                      else
                        stack_table << ProfileStack.new if stack_table.empty?
                        idx = stack_table.size
                        stack_table << ProfileStack.new(resolved_locs)
                        idx
                      end
                    end

      val_node = obj["values"]? || obj["value"]?
      values = if val_node && !val_node.raw.nil?
                 expect_array(val_node, "ProfileSample.values").map { |v| parse_i64(v) }
               else
                 [] of Int64
               end

      attr_indices = field_array(obj, "attributeIndices", "attribute_indices").map { |v| parse_i32(v) }
      link_index = parse_i32(field_get(obj, "linkIndex", "link_index"))
      timestamps = field_array(obj, "timestampsUnixNano", "timestamps_unix_nano").map { |v| parse_u64(v) }

      ProfileSample.new(stack_index, values, attr_indices, link_index, timestamps)
    end

    private def write_i32_array_field(j : ::JSON::Builder, name : String, values : Array(Int32)) : Nil
      return if values.empty?
      j.field name do
        j.array { values.each { |v| j.number v } }
      end
    end
  end
end
