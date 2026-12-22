module OTLP
  # Bidirectional OTLP/Protobuf wire codec built on `::Protobuf::FastWriter`
  # and `::Protobuf::SliceReader`.
  module Protobuf
    extend self

    # ------------------------------------------------------------------
    # Public API: Traces
    # ------------------------------------------------------------------

    def encode_traces(data : TracesData) : Bytes
      ::Protobuf.encode_fast do |w|
        data.resource_spans.each do |rs|
          w.write_message(1, 2) { encode_resource_spans(w, rs) }
        end
      end
    end

    def decode_traces(bytes : Bytes) : TracesData
      return TracesData.new if bytes.empty?
      resource_spans = [] of ResourceSpans
      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          if fn == 1 && wt == ::Protobuf::WIRE_LEN
            resource_spans << decode_resource_spans(r.read_sub_reader)
          else
            r.skip_field(wt, fn)
          end
        end
      end
      TracesData.new(resource_spans)
    end

    # ------------------------------------------------------------------
    # Public API: Metrics
    # ------------------------------------------------------------------

    def encode_metrics(data : MetricsData) : Bytes
      ::Protobuf.encode_fast do |w|
        data.resource_metrics.each do |rm|
          w.write_message(1, 2) { encode_resource_metrics(w, rm) }
        end
      end
    end

    def decode_metrics(bytes : Bytes) : MetricsData
      return MetricsData.new if bytes.empty?
      resource_metrics = [] of ResourceMetrics
      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          if fn == 1 && wt == ::Protobuf::WIRE_LEN
            resource_metrics << decode_resource_metrics(r.read_sub_reader)
          else
            r.skip_field(wt, fn)
          end
        end
      end
      MetricsData.new(resource_metrics)
    end

    # ------------------------------------------------------------------
    # Public API: Logs
    # ------------------------------------------------------------------

    def encode_logs(data : LogsData) : Bytes
      ::Protobuf.encode_fast do |w|
        data.resource_logs.each do |rl|
          w.write_message(1, 2) { encode_resource_logs(w, rl) }
        end
      end
    end

    def decode_logs(bytes : Bytes) : LogsData
      return LogsData.new if bytes.empty?
      resource_logs = [] of ResourceLogs
      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          if fn == 1 && wt == ::Protobuf::WIRE_LEN
            resource_logs << decode_resource_logs(r.read_sub_reader)
          else
            r.skip_field(wt, fn)
          end
        end
      end
      LogsData.new(resource_logs)
    end

    # ------------------------------------------------------------------
    # Public API: Profiles (v1development, v0.31 stack_table + legacy decode)
    # ------------------------------------------------------------------

    def encode_profiles(data : ProfilesData) : Bytes
      ::Protobuf.encode_fast do |w|
        data.resource_profiles.each do |rp|
          w.write_message(1, 2) { encode_resource_profiles(w, rp) }
        end
        unless data.dictionary.empty?
          w.write_message(2, 2) { encode_profiles_dictionary(w, data.dictionary) }
        end
      end
    end

    def decode_profiles(bytes : Bytes) : ProfilesData
      return ProfilesData.new if bytes.empty?
      resource_blobs = [] of Bytes
      dict_blob : Bytes? = nil

      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesData.resource_profiles")
            resource_blobs << r.read_slice
          when 2
            expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesData.dictionary")
            dict_blob = r.read_slice
          else
            r.skip_field(wt, fn)
          end
        end

        dict = dict_blob ? decode_profiles_dictionary(::Protobuf::SliceReader.new(dict_blob)) : ProfilesDictionary.new
        has_stack_table = !dict.stack_table.empty?
        stack_table = dict.stack_table

        resource_profiles = Array(ResourceProfiles).new(resource_blobs.size)
        resource_blobs.each do |rb|
          resource_profiles << decode_resource_profiles(::Protobuf::SliceReader.new(rb), has_stack_table, stack_table)
        end

        ProfilesData.new(resource_profiles, dict)
      end
    end

    # ------------------------------------------------------------------
    # Public API: Export Responses
    # ------------------------------------------------------------------

    def encode_export_response(signal : Symbol, partial_success : ExportPartialSuccess? = nil) : Bytes
      validate_signal!(signal)
      return Bytes.empty unless partial_success && !partial_success.empty?

      ::Protobuf.encode_fast do |w|
        w.write_message(1) do
          w.write_int64_field(1, partial_success.rejected_count) if partial_success.rejected_count > 0
          w.write_string_field(2, partial_success.error_message) unless partial_success.error_message.empty?
        end
      end
    end

    def decode_export_response(signal : Symbol, data : Bytes) : ExportPartialSuccess?
      validate_signal!(signal)
      return nil if data.empty?

      partial : ExportPartialSuccess? = nil
      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(data)
        r.each_field do |fn, wt|
          if fn == 1 && wt == ::Protobuf::WIRE_LEN
            rejected = 0_i64
            error_msg = ""
            sub = r.read_sub_reader
            sub.each_field do |sfn, swt|
              case sfn
              when 1 then rejected = sub.read_int64
              when 2 then error_msg = sub.read_string
              else        sub.skip_field(swt, sfn)
              end
            end
            partial = ExportPartialSuccess.new(rejected, error_msg)
          else
            r.skip_field(wt, fn)
          end
        end
      end
      partial
    end

    # ------------------------------------------------------------------
    # Public API: google.rpc.Status
    # ------------------------------------------------------------------

    def encode_rpc_status(status : RpcStatus) : Bytes
      ::Protobuf.encode_fast do |w|
        w.write_int32_field(1, status.code)
        w.write_string_field(2, status.message)
        status.details.each do |detail|
          w.write_message(3) { detail.encode_to(w) }
        end
      end
    end

    def decode_rpc_status(data : Bytes) : RpcStatus
      return RpcStatus.new if data.empty?
      code = 0
      message = ""
      details = [] of ::Protobuf::Any

      wrap_proto_errors do
        r = ::Protobuf::SliceReader.new(data)
        r.each_field do |fn, wt|
          case fn
          when 1 then code = r.read_int32
          when 2 then message = r.read_string
          when 3
            expect_wire_type(wt, ::Protobuf::WIRE_LEN, "RpcStatus.details")
            details << ::Protobuf::Any.decode_from(r.read_sub_reader)
          else
            r.skip_field(wt, fn)
          end
        end
      end

      RpcStatus.new(code, message, details)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Validation & Error Wrapping
    # ------------------------------------------------------------------

    private def validate_signal!(signal : Symbol) : Nil
      case signal
      when :traces, :metrics, :logs, :profiles
        nil
      else
        raise Error.new("Unsupported OTLP signal: #{signal.inspect} (expected :traces, :metrics, :logs, or :profiles)")
      end
    end

    private def wrap_proto_errors(&)
      yield
    rescue ex : ::Protobuf::Error
      raise Error.new("Failed to decode OTLP Protobuf payload: #{ex.message}", cause: ex)
    end

    private def expect_wire_type(actual : UInt8, expected : UInt8, field_name : String) : Nil
      if actual != expected
        raise Error.new("Unexpected Protobuf wire type #{actual} for #{field_name} (expected #{expected})")
      end
    end

    # ------------------------------------------------------------------
    # Private Helpers: Common (AnyValue, KeyValue, Resource, Scope)
    # ------------------------------------------------------------------

    private def encode_any_value_body(w : ::Protobuf::FastWriterRef, val : AnyValue) : Nil
      case raw = val.raw
      when Nil
        # Unset/empty AnyValue: emit zero fields.
      when String
        w.write_string_field(1, raw, emit_empty: true)
      when Bool
        w.write_bool_field(2, raw, emit_default: true)
      when Int64
        w.write_int64_field(3, raw, emit_default: true)
      when Float64
        w.write_double_field(4, raw, emit_default: true)
      when Array(AnyValue)
        w.write_message(5) do
          raw.each do |elem|
            w.write_message(1) { encode_any_value_body(w, elem) }
          end
        end
      when Hash(String, AnyValue)
        w.write_message(6) do
          raw.each do |k, v|
            encode_key_value_field(w, 1, KeyValue.new(k, v))
          end
        end
      when Bytes
        w.write_bytes_field(7, raw, emit_empty: true)
      end
    end

    private def decode_any_value(r : ::Protobuf::SliceReader) : AnyValue
      result : AnyValue::Raw = nil
      r.each_field do |fn, wt|
        case fn
        when 1 then result = r.read_string
        when 2 then result = r.read_bool
        when 3 then result = r.read_int64
        when 4 then result = r.read_double
        when 5
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "AnyValue.array_value")
          arr = [] of AnyValue
          ar = r.read_sub_reader
          ar.each_field do |afn, awt|
            if afn == 1 && awt == ::Protobuf::WIRE_LEN
              arr << decode_any_value(ar.read_sub_reader)
            else
              ar.skip_field(awt, afn)
            end
          end
          result = arr
        when 6
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "AnyValue.kvlist_value")
          hash = {} of String => AnyValue
          kr = r.read_sub_reader
          kr.each_field do |kfn, kwt|
            if kfn == 1 && kwt == ::Protobuf::WIRE_LEN
              kv = decode_key_value(kr.read_sub_reader)
              hash[kv.key] = kv.value
            else
              kr.skip_field(kwt, kfn)
            end
          end
          result = hash
        when 7 then result = r.read_bytes
        else        r.skip_field(wt, fn)
        end
      end
      AnyValue.new(result)
    end

    private def encode_key_value_field(w : ::Protobuf::FastWriterRef, field_num : Int32, kv : KeyValue) : Nil
      w.write_message(field_num) do
        w.write_string_field(1, kv.key)
        unless kv.value.empty?
          w.write_message(2) { encode_any_value_body(w, kv.value) }
        end
      end
    end

    private def decode_key_value(r : ::Protobuf::SliceReader) : KeyValue
      key = ""
      val = AnyValue.new
      r.each_field do |fn, wt|
        case fn
        when 1 then key = r.read_string
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "KeyValue.value")
          val = decode_any_value(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end
      KeyValue.new(key, val)
    end

    private def encode_entity_ref(w : ::Protobuf::FastWriterRef, ref : EntityRef) : Nil
      w.write_string_field(1, ref.schema_url)
      w.write_string_field(2, ref.type)
      ref.id_keys.each { |k| w.write_string_field(3, k, emit_empty: true) }
      ref.description_keys.each { |k| w.write_string_field(4, k, emit_empty: true) }
    end

    private def decode_entity_ref(r : ::Protobuf::SliceReader) : EntityRef
      schema_url = ""
      type = ""
      id_keys = [] of String
      description_keys = [] of String
      r.each_field do |fn, wt|
        case fn
        when 1 then schema_url = r.read_string
        when 2 then type = r.read_string
        when 3 then id_keys << r.read_string
        when 4 then description_keys << r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      EntityRef.new(schema_url, type, id_keys, description_keys)
    end

    private def encode_resource(w : ::Protobuf::FastWriterRef, resource : Resource) : Nil
      resource.attributes.each { |kv| encode_key_value_field(w, 1, kv) }
      w.write_uint32_field(2, resource.dropped_attributes_count)
      resource.entity_refs.each do |ref|
        w.write_message(3) { encode_entity_ref(w, ref) }
      end
    end

    private def decode_resource(r : ::Protobuf::SliceReader) : Resource
      attrs = [] of KeyValue
      dropped = 0_u32
      entity_refs = [] of EntityRef
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Resource.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 2 then dropped = r.read_uint32
        when 3
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Resource.entity_refs")
          entity_refs << decode_entity_ref(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end
      Resource.new(attrs, dropped, entity_refs)
    end

    private def encode_scope(w : ::Protobuf::FastWriterRef, scope : InstrumentationScope) : Nil
      w.write_string_field(1, scope.name)
      w.write_string_field(2, scope.version)
      scope.attributes.each { |kv| encode_key_value_field(w, 3, kv) }
      w.write_uint32_field(4, scope.dropped_attributes_count)
    end

    private def decode_scope(r : ::Protobuf::SliceReader) : InstrumentationScope
      name = ""
      version = ""
      attrs = [] of KeyValue
      dropped = 0_u32
      r.each_field do |fn, wt|
        case fn
        when 1 then name = r.read_string
        when 2 then version = r.read_string
        when 3
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "InstrumentationScope.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 4 then dropped = r.read_uint32
        else        r.skip_field(wt, fn)
        end
      end
      InstrumentationScope.new(name, version, attrs, dropped)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Traces
    # ------------------------------------------------------------------

    private def encode_resource_spans(w : ::Protobuf::FastWriterRef, rs : ResourceSpans) : Nil
      if res = rs.resource
        w.write_message(1) { encode_resource(w, res) }
      end
      rs.scope_spans.each do |ss|
        w.write_message(2, 2) { encode_scope_spans(w, ss) }
      end
      w.write_string_field(3, rs.schema_url)
    end

    private def decode_resource_spans(r : ::Protobuf::SliceReader) : ResourceSpans
      resource : Resource? = nil
      scope_spans = [] of ScopeSpans
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceSpans.resource")
          resource = decode_resource(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceSpans.scope_spans")
          scope_spans << decode_scope_spans(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ResourceSpans.new(resource, scope_spans, schema_url)
    end

    private def encode_scope_spans(w : ::Protobuf::FastWriterRef, ss : ScopeSpans) : Nil
      if sc = ss.scope
        w.write_message(1) { encode_scope(w, sc) }
      end
      ss.spans.each do |sp|
        w.write_message(2, 2) { encode_span(w, sp) }
      end
      w.write_string_field(3, ss.schema_url)
    end

    private def decode_scope_spans(r : ::Protobuf::SliceReader) : ScopeSpans
      scope : InstrumentationScope? = nil
      spans = [] of Span
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeSpans.scope")
          scope = decode_scope(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeSpans.spans")
          spans << decode_span(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ScopeSpans.new(scope, spans, schema_url)
    end

    private def encode_span(w : ::Protobuf::FastWriterRef, sp : Span) : Nil
      w.write_bytes_field(1, sp.trace_id)
      w.write_bytes_field(2, sp.span_id)
      w.write_string_field(3, sp.trace_state)
      w.write_bytes_field(4, sp.parent_span_id)
      w.write_string_field(5, sp.name)
      w.write_int32_field(6, sp.kind.value)
      w.write_fixed64_field(7, sp.start_time_unix_nano)
      w.write_fixed64_field(8, sp.end_time_unix_nano)
      sp.attributes.each { |kv| encode_key_value_field(w, 9, kv) }
      w.write_uint32_field(10, sp.dropped_attributes_count)
      sp.events.each do |ev|
        w.write_message(11) { encode_span_event(w, ev) }
      end
      w.write_uint32_field(12, sp.dropped_events_count)
      sp.links.each do |lk|
        w.write_message(13) { encode_span_link(w, lk) }
      end
      w.write_uint32_field(14, sp.dropped_links_count)
      if st = sp.status
        w.write_message(15) do
          w.write_string_field(2, st.message)
          w.write_int32_field(3, st.code.value)
        end
      end
      w.write_fixed32_field(16, sp.flags)
    end

    private def decode_span(r : ::Protobuf::SliceReader) : Span
      trace_id = Bytes.empty
      span_id = Bytes.empty
      trace_state = ""
      parent_span_id = Bytes.empty
      flags = 0_u32
      name = ""
      kind = SpanKind::Unspecified
      start_ns = 0_u64
      end_ns = 0_u64
      attributes = [] of KeyValue
      dropped_attrs = 0_u32
      events = [] of SpanEvent
      dropped_events = 0_u32
      links = [] of SpanLink
      dropped_links = 0_u32
      status : SpanStatus? = nil

      r.each_field do |fn, wt|
        case fn
        when 1 then trace_id = r.read_bytes
        when 2 then span_id = r.read_bytes
        when 3 then trace_state = r.read_string
        when 4 then parent_span_id = r.read_bytes
        when 5 then name = r.read_string
        when 6 then kind = SpanKind.from_value?(r.read_int32) || SpanKind::Unspecified
        when 7 then start_ns = r.read_fixed64
        when 8 then end_ns = r.read_fixed64
        when 9
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Span.attributes")
          attributes << decode_key_value(r.read_sub_reader)
        when 10 then dropped_attrs = r.read_uint32
        when 11
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Span.events")
          events << decode_span_event(r.read_sub_reader)
        when 12 then dropped_events = r.read_uint32
        when 13
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Span.links")
          links << decode_span_link(r.read_sub_reader)
        when 14 then dropped_links = r.read_uint32
        when 15
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Span.status")
          msg = ""
          code = StatusCode::Unset
          sr = r.read_sub_reader
          sr.each_field do |sfn, swt|
            case sfn
            when 2 then msg = sr.read_string
            when 3 then code = StatusCode.from_value?(sr.read_int32) || StatusCode::Unset
            else        sr.skip_field(swt, sfn)
            end
          end
          status = SpanStatus.new(msg, code)
        when 16 then flags = r.read_fixed32
        else         r.skip_field(wt, fn)
        end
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

    private def encode_span_event(w : ::Protobuf::FastWriterRef, ev : SpanEvent) : Nil
      w.write_fixed64_field(1, ev.time_unix_nano)
      w.write_string_field(2, ev.name)
      ev.attributes.each { |kv| encode_key_value_field(w, 3, kv) }
      w.write_uint32_field(4, ev.dropped_attributes_count)
    end

    private def decode_span_event(r : ::Protobuf::SliceReader) : SpanEvent
      time_ns = 0_u64
      name = ""
      attrs = [] of KeyValue
      dropped = 0_u32
      r.each_field do |fn, wt|
        case fn
        when 1 then time_ns = r.read_fixed64
        when 2 then name = r.read_string
        when 3
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "SpanEvent.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 4 then dropped = r.read_uint32
        else        r.skip_field(wt, fn)
        end
      end
      SpanEvent.new(time_ns, name, attrs, dropped)
    end

    private def encode_span_link(w : ::Protobuf::FastWriterRef, lk : SpanLink) : Nil
      w.write_bytes_field(1, lk.trace_id)
      w.write_bytes_field(2, lk.span_id)
      w.write_string_field(3, lk.trace_state)
      lk.attributes.each { |kv| encode_key_value_field(w, 4, kv) }
      w.write_uint32_field(5, lk.dropped_attributes_count)
      w.write_fixed32_field(6, lk.flags)
    end

    private def decode_span_link(r : ::Protobuf::SliceReader) : SpanLink
      trace_id = Bytes.empty
      span_id = Bytes.empty
      trace_state = ""
      attrs = [] of KeyValue
      dropped = 0_u32
      flags = 0_u32
      r.each_field do |fn, wt|
        case fn
        when 1 then trace_id = r.read_bytes
        when 2 then span_id = r.read_bytes
        when 3 then trace_state = r.read_string
        when 4
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "SpanLink.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 5 then dropped = r.read_uint32
        when 6 then flags = r.read_fixed32
        else        r.skip_field(wt, fn)
        end
      end
      SpanLink.new(trace_id, span_id, trace_state, attrs, dropped, flags)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Metrics
    # ------------------------------------------------------------------

    private def encode_resource_metrics(w : ::Protobuf::FastWriterRef, rm : ResourceMetrics) : Nil
      if res = rm.resource
        w.write_message(1) { encode_resource(w, res) }
      end
      rm.scope_metrics.each do |sm|
        w.write_message(2, 2) { encode_scope_metrics(w, sm) }
      end
      w.write_string_field(3, rm.schema_url)
    end

    private def decode_resource_metrics(r : ::Protobuf::SliceReader) : ResourceMetrics
      resource : Resource? = nil
      scope_metrics = [] of ScopeMetrics
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceMetrics.resource")
          resource = decode_resource(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceMetrics.scope_metrics")
          scope_metrics << decode_scope_metrics(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ResourceMetrics.new(resource, scope_metrics, schema_url)
    end

    private def encode_scope_metrics(w : ::Protobuf::FastWriterRef, sm : ScopeMetrics) : Nil
      if sc = sm.scope
        w.write_message(1) { encode_scope(w, sc) }
      end
      sm.metrics.each do |m|
        w.write_message(2, 2) { encode_metric(w, m) }
      end
      w.write_string_field(3, sm.schema_url)
    end

    private def decode_scope_metrics(r : ::Protobuf::SliceReader) : ScopeMetrics
      scope : InstrumentationScope? = nil
      metrics = [] of Metric
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeMetrics.scope")
          scope = decode_scope(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeMetrics.metrics")
          metrics << decode_metric(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ScopeMetrics.new(scope, metrics, schema_url)
    end

    private def encode_metric(w : ::Protobuf::FastWriterRef, m : Metric) : Nil
      w.write_string_field(1, m.name)
      w.write_string_field(2, m.description)
      w.write_string_field(3, m.unit)
      case data = m.data
      when Gauge
        w.write_message(5, 2) do
          data.data_points.each do |dp|
            w.write_message(1) { encode_number_data_point(w, dp) }
          end
        end
      when Sum
        w.write_message(7, 2) do
          data.data_points.each do |dp|
            w.write_message(1) { encode_number_data_point(w, dp) }
          end
          w.write_int32_field(2, data.aggregation_temporality.value)
          w.write_bool_field(3, data.is_monotonic?)
        end
      when Histogram
        w.write_message(9, 2) do
          data.data_points.each do |dp|
            w.write_message(1) { encode_histogram_data_point(w, dp) }
          end
          w.write_int32_field(2, data.aggregation_temporality.value)
        end
      when ExponentialHistogram
        w.write_message(10, 2) do
          data.data_points.each do |dp|
            w.write_message(1) { encode_exp_histogram_data_point(w, dp) }
          end
          w.write_int32_field(2, data.aggregation_temporality.value)
        end
      when Summary
        w.write_message(11, 2) do
          data.data_points.each do |dp|
            w.write_message(1) { encode_summary_data_point(w, dp) }
          end
        end
      end
      m.metadata.each { |kv| encode_key_value_field(w, 12, kv) }
    end

    private def decode_metric(r : ::Protobuf::SliceReader) : Metric
      name = ""
      description = ""
      unit = ""
      data : MetricData = Gauge.new
      metadata = [] of KeyValue

      r.each_field do |fn, wt|
        case fn
        when 1 then name = r.read_string
        when 2 then description = r.read_string
        when 3 then unit = r.read_string
        when 5
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.gauge")
          data = decode_gauge(r.read_sub_reader)
        when 7
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.sum")
          data = decode_sum(r.read_sub_reader)
        when 9
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.histogram")
          data = decode_histogram(r.read_sub_reader)
        when 10
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.exponential_histogram")
          data = decode_exp_histogram(r.read_sub_reader)
        when 11
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.summary")
          data = decode_summary(r.read_sub_reader)
        when 12
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Metric.metadata")
          metadata << decode_key_value(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end

      Metric.new(name, description, unit, data, metadata)
    end

    private def encode_exemplar(w : ::Protobuf::FastWriterRef, ex : Exemplar) : Nil
      w.write_fixed64_field(2, ex.time_unix_nano)
      case v = ex.value
      when Int64
        w.write_sfixed64_field(6, v, emit_default: true)
      when Float64
        w.write_double_field(3, v, emit_default: true)
      end
      w.write_bytes_field(4, ex.span_id)
      w.write_bytes_field(5, ex.trace_id)
      ex.filtered_attributes.each { |kv| encode_key_value_field(w, 7, kv) }
    end

    private def decode_exemplar(r : ::Protobuf::SliceReader) : Exemplar
      filtered_attrs = [] of KeyValue
      time_ns = 0_u64
      value : Int64 | Float64 = 0.0
      span_id = Bytes.empty
      trace_id = Bytes.empty

      r.each_field do |fn, wt|
        case fn
        when 2 then time_ns = r.read_fixed64
        when 3 then value = r.read_double
        when 4 then span_id = r.read_bytes
        when 5 then trace_id = r.read_bytes
        when 6 then value = r.read_sfixed64
        when 7
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Exemplar.filtered_attributes")
          filtered_attrs << decode_key_value(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end

      Exemplar.new(filtered_attrs, time_ns, value, span_id, trace_id)
    end

    private def encode_number_data_point(w : ::Protobuf::FastWriterRef, dp : NumberDataPoint) : Nil
      w.write_fixed64_field(2, dp.start_time_unix_nano)
      w.write_fixed64_field(3, dp.time_unix_nano)
      case v = dp.value
      when Int64
        w.write_sfixed64_field(6, v, emit_default: true)
      when Float64
        w.write_double_field(4, v, emit_default: true)
      end
      dp.exemplars.each do |ex|
        w.write_message(5) { encode_exemplar(w, ex) }
      end
      dp.attributes.each { |kv| encode_key_value_field(w, 7, kv) }
      w.write_uint32_field(8, dp.flags)
    end

    private def decode_number_data_point(r : ::Protobuf::SliceReader) : NumberDataPoint
      attrs = [] of KeyValue
      start_ns = 0_u64
      time_ns = 0_u64
      value : Int64 | Float64 = 0.0
      exemplars = [] of Exemplar
      flags = 0_u32

      r.each_field do |fn, wt|
        case fn
        when 2 then start_ns = r.read_fixed64
        when 3 then time_ns = r.read_fixed64
        when 4 then value = r.read_double
        when 5
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "NumberDataPoint.exemplars")
          exemplars << decode_exemplar(r.read_sub_reader)
        when 6 then value = r.read_sfixed64
        when 7
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "NumberDataPoint.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 8 then flags = r.read_uint32
        else        r.skip_field(wt, fn)
        end
      end

      NumberDataPoint.new(attrs, start_ns, time_ns, value, exemplars, flags)
    end

    private def decode_gauge(r : ::Protobuf::SliceReader) : Gauge
      dps = [] of NumberDataPoint
      r.each_field do |fn, wt|
        if fn == 1 && wt == ::Protobuf::WIRE_LEN
          dps << decode_number_data_point(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end
      Gauge.new(dps)
    end

    private def decode_sum(r : ::Protobuf::SliceReader) : Sum
      dps = [] of NumberDataPoint
      temporality = AggregationTemporality::Unspecified
      is_monotonic = false
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Sum.data_points")
          dps << decode_number_data_point(r.read_sub_reader)
        when 2 then temporality = AggregationTemporality.from_value?(r.read_int32) || AggregationTemporality::Unspecified
        when 3 then is_monotonic = r.read_bool
        else        r.skip_field(wt, fn)
        end
      end
      Sum.new(dps, temporality, is_monotonic)
    end

    private def encode_histogram_data_point(w : ::Protobuf::FastWriterRef, dp : HistogramDataPoint) : Nil
      w.write_fixed64_field(2, dp.start_time_unix_nano)
      w.write_fixed64_field(3, dp.time_unix_nano)
      w.write_fixed64_field(4, dp.count)
      if s = dp.sum
        w.write_double_field(5, s, emit_default: true)
      end
      w.write_packed_fixed64_field(6, dp.bucket_counts)
      w.write_packed_double_field(7, dp.explicit_bounds)
      dp.exemplars.each do |ex|
        w.write_message(8) { encode_exemplar(w, ex) }
      end
      dp.attributes.each { |kv| encode_key_value_field(w, 9, kv) }
      w.write_uint32_field(10, dp.flags)
      if mn = dp.min
        w.write_double_field(11, mn, emit_default: true)
      end
      if mx = dp.max
        w.write_double_field(12, mx, emit_default: true)
      end
    end

    private def decode_histogram(r : ::Protobuf::SliceReader) : Histogram
      dps = [] of HistogramDataPoint
      temporality = AggregationTemporality::Unspecified
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Histogram.data_points")
          dps << decode_histogram_data_point(r.read_sub_reader)
        when 2 then temporality = AggregationTemporality.from_value?(r.read_int32) || AggregationTemporality::Unspecified
        else        r.skip_field(wt, fn)
        end
      end
      Histogram.new(dps, temporality)
    end

    private def decode_histogram_data_point(r : ::Protobuf::SliceReader) : HistogramDataPoint
      attrs = [] of KeyValue
      start_ns = 0_u64
      time_ns = 0_u64
      count = 0_u64
      sum : Float64? = nil
      bucket_counts = [] of UInt64
      explicit_bounds = [] of Float64
      exemplars = [] of Exemplar
      flags = 0_u32
      min : Float64? = nil
      max : Float64? = nil

      r.each_field do |fn, wt|
        case fn
        when 2 then start_ns = r.read_fixed64
        when 3 then time_ns = r.read_fixed64
        when 4 then count = r.read_fixed64
        when 5 then sum = r.read_double
        when 6 then r.read_packed_fixed64s(wt, into: bucket_counts)
        when 7 then r.read_packed_doubles(wt, into: explicit_bounds)
        when 8
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "HistogramDataPoint.exemplars")
          exemplars << decode_exemplar(r.read_sub_reader)
        when 9
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "HistogramDataPoint.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 10 then flags = r.read_uint32
        when 11 then min = r.read_double
        when 12 then max = r.read_double
        else         r.skip_field(wt, fn)
        end
      end

      HistogramDataPoint.new(attrs, start_ns, time_ns, count, sum, bucket_counts, explicit_bounds, exemplars, flags, min, max)
    end

    private def encode_exp_histogram_buckets(w : ::Protobuf::FastWriterRef, buckets : ExponentialHistogramBuckets) : Nil
      w.write_sint32_field(1, buckets.offset)
      w.write_packed_uint64_field(2, buckets.bucket_counts)
    end

    private def decode_exp_histogram_buckets(r : ::Protobuf::SliceReader) : ExponentialHistogramBuckets
      offset = 0
      counts = [] of UInt64
      r.each_field do |fn, wt|
        case fn
        when 1 then offset = r.read_sint32
        when 2 then r.read_packed_uint64s(wt, into: counts)
        else        r.skip_field(wt, fn)
        end
      end
      ExponentialHistogramBuckets.new(offset, counts)
    end

    private def encode_exp_histogram_data_point(w : ::Protobuf::FastWriterRef, dp : ExponentialHistogramDataPoint) : Nil
      dp.attributes.each { |kv| encode_key_value_field(w, 1, kv) }
      w.write_fixed64_field(2, dp.start_time_unix_nano)
      w.write_fixed64_field(3, dp.time_unix_nano)
      w.write_fixed64_field(4, dp.count)
      if s = dp.sum
        w.write_double_field(5, s, emit_default: true)
      end
      w.write_sint32_field(6, dp.scale)
      w.write_fixed64_field(7, dp.zero_count)
      if dp.positive.offset != 0 || !dp.positive.bucket_counts.empty?
        w.write_message(8) { encode_exp_histogram_buckets(w, dp.positive) }
      end
      if dp.negative.offset != 0 || !dp.negative.bucket_counts.empty?
        w.write_message(9) { encode_exp_histogram_buckets(w, dp.negative) }
      end
      w.write_uint32_field(10, dp.flags)
      dp.exemplars.each do |ex|
        w.write_message(11) { encode_exemplar(w, ex) }
      end
      if mn = dp.min
        w.write_double_field(12, mn, emit_default: true)
      end
      if mx = dp.max
        w.write_double_field(13, mx, emit_default: true)
      end
      w.write_double_field(14, dp.zero_threshold)
    end

    private def decode_exp_histogram(r : ::Protobuf::SliceReader) : ExponentialHistogram
      dps = [] of ExponentialHistogramDataPoint
      temporality = AggregationTemporality::Unspecified
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ExponentialHistogram.data_points")
          dps << decode_exp_histogram_data_point(r.read_sub_reader)
        when 2 then temporality = AggregationTemporality.from_value?(r.read_int32) || AggregationTemporality::Unspecified
        else        r.skip_field(wt, fn)
        end
      end
      ExponentialHistogram.new(dps, temporality)
    end

    private def decode_exp_histogram_data_point(r : ::Protobuf::SliceReader) : ExponentialHistogramDataPoint
      attrs = [] of KeyValue
      start_ns = 0_u64
      time_ns = 0_u64
      count = 0_u64
      sum : Float64? = nil
      scale = 0
      zero_count = 0_u64
      positive = ExponentialHistogramBuckets.new
      negative = ExponentialHistogramBuckets.new
      flags = 0_u32
      exemplars = [] of Exemplar
      min : Float64? = nil
      max : Float64? = nil
      zero_threshold = 0.0

      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ExponentialHistogramDataPoint.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 2 then start_ns = r.read_fixed64
        when 3 then time_ns = r.read_fixed64
        when 4 then count = r.read_fixed64
        when 5 then sum = r.read_double
        when 6 then scale = r.read_sint32
        when 7 then zero_count = r.read_fixed64
        when 8
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ExponentialHistogramDataPoint.positive")
          positive = decode_exp_histogram_buckets(r.read_sub_reader)
        when 9
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ExponentialHistogramDataPoint.negative")
          negative = decode_exp_histogram_buckets(r.read_sub_reader)
        when 10 then flags = r.read_uint32
        when 11
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ExponentialHistogramDataPoint.exemplars")
          exemplars << decode_exemplar(r.read_sub_reader)
        when 12 then min = r.read_double
        when 13 then max = r.read_double
        when 14 then zero_threshold = r.read_double
        else         r.skip_field(wt, fn)
        end
      end

      ExponentialHistogramDataPoint.new(
        attrs, start_ns, time_ns, count, sum, scale, zero_count,
        positive, negative, flags, exemplars, min, max, zero_threshold,
      )
    end

    private def encode_summary_data_point(w : ::Protobuf::FastWriterRef, dp : SummaryDataPoint) : Nil
      w.write_fixed64_field(2, dp.start_time_unix_nano)
      w.write_fixed64_field(3, dp.time_unix_nano)
      w.write_fixed64_field(4, dp.count)
      w.write_double_field(5, dp.sum)
      dp.quantile_values.each do |qv|
        w.write_message(6) do
          w.write_double_field(1, qv.quantile)
          w.write_double_field(2, qv.value)
        end
      end
      dp.attributes.each { |kv| encode_key_value_field(w, 7, kv) }
      w.write_uint32_field(8, dp.flags)
    end

    private def decode_summary(r : ::Protobuf::SliceReader) : Summary
      dps = [] of SummaryDataPoint
      r.each_field do |fn, wt|
        if fn == 1 && wt == ::Protobuf::WIRE_LEN
          dps << decode_summary_data_point(r.read_sub_reader)
        else
          r.skip_field(wt, fn)
        end
      end
      Summary.new(dps)
    end

    private def decode_summary_data_point(r : ::Protobuf::SliceReader) : SummaryDataPoint
      attrs = [] of KeyValue
      start_ns = 0_u64
      time_ns = 0_u64
      count = 0_u64
      sum = 0.0
      quantiles = [] of QuantileValue
      flags = 0_u32

      r.each_field do |fn, wt|
        case fn
        when 2 then start_ns = r.read_fixed64
        when 3 then time_ns = r.read_fixed64
        when 4 then count = r.read_fixed64
        when 5 then sum = r.read_double
        when 6
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "SummaryDataPoint.quantile_values")
          q = 0.0
          v = 0.0
          qr = r.read_sub_reader
          qr.each_field do |qfn, qwt|
            case qfn
            when 1 then q = qr.read_double
            when 2 then v = qr.read_double
            else        qr.skip_field(qwt, qfn)
            end
          end
          quantiles << QuantileValue.new(q, v)
        when 7
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "SummaryDataPoint.attributes")
          attrs << decode_key_value(r.read_sub_reader)
        when 8 then flags = r.read_uint32
        else        r.skip_field(wt, fn)
        end
      end

      SummaryDataPoint.new(attrs, start_ns, time_ns, count, sum, quantiles, flags)
    end

    # ------------------------------------------------------------------
    # Private Helpers: Logs
    # ------------------------------------------------------------------

    private def encode_resource_logs(w : ::Protobuf::FastWriterRef, rl : ResourceLogs) : Nil
      if res = rl.resource
        w.write_message(1) { encode_resource(w, res) }
      end
      rl.scope_logs.each do |sl|
        w.write_message(2, 2) { encode_scope_logs(w, sl) }
      end
      w.write_string_field(3, rl.schema_url)
    end

    private def decode_resource_logs(r : ::Protobuf::SliceReader) : ResourceLogs
      resource : Resource? = nil
      scope_logs = [] of ScopeLogs
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceLogs.resource")
          resource = decode_resource(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceLogs.scope_logs")
          scope_logs << decode_scope_logs(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ResourceLogs.new(resource, scope_logs, schema_url)
    end

    private def encode_scope_logs(w : ::Protobuf::FastWriterRef, sl : ScopeLogs) : Nil
      if sc = sl.scope
        w.write_message(1) { encode_scope(w, sc) }
      end
      sl.log_records.each do |lr|
        w.write_message(2, 2) { encode_log_record(w, lr) }
      end
      w.write_string_field(3, sl.schema_url)
    end

    private def decode_scope_logs(r : ::Protobuf::SliceReader) : ScopeLogs
      scope : InstrumentationScope? = nil
      log_records = [] of LogRecord
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeLogs.scope")
          scope = decode_scope(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeLogs.log_records")
          log_records << decode_log_record(r.read_sub_reader)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ScopeLogs.new(scope, log_records, schema_url)
    end

    private def encode_log_record(w : ::Protobuf::FastWriterRef, lr : LogRecord) : Nil
      w.write_fixed64_field(1, lr.time_unix_nano)
      w.write_int32_field(2, lr.severity_number.value)
      w.write_string_field(3, lr.severity_text)
      if body = lr.body
        w.write_message(5) { encode_any_value_body(w, body) }
      end
      lr.attributes.each { |kv| encode_key_value_field(w, 6, kv) }
      w.write_uint32_field(7, lr.dropped_attributes_count)
      w.write_fixed32_field(8, lr.flags)
      w.write_bytes_field(9, lr.trace_id)
      w.write_bytes_field(10, lr.span_id)
      w.write_fixed64_field(11, lr.observed_time_unix_nano)
      w.write_string_field(12, lr.event_name)
    end

    private def decode_log_record(r : ::Protobuf::SliceReader) : LogRecord
      time_ns = 0_u64
      observed_ns = 0_u64
      severity_number = SeverityNumber::Unspecified
      severity_text = ""
      body : AnyValue? = nil
      attributes = [] of KeyValue
      dropped_attrs = 0_u32
      flags = 0_u32
      trace_id = Bytes.empty
      span_id = Bytes.empty
      event_name = ""

      r.each_field do |fn, wt|
        case fn
        when 1 then time_ns = r.read_fixed64
        when 2 then severity_number = SeverityNumber.from_value?(r.read_int32) || SeverityNumber::Unspecified
        when 3 then severity_text = r.read_string
        when 5
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "LogRecord.body")
          body = decode_any_value(r.read_sub_reader)
        when 6
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "LogRecord.attributes")
          attributes << decode_key_value(r.read_sub_reader)
        when  7 then dropped_attrs = r.read_uint32
        when  8 then flags = r.read_fixed32
        when  9 then trace_id = r.read_bytes
        when 10 then span_id = r.read_bytes
        when 11 then observed_ns = r.read_fixed64
        when 12 then event_name = r.read_string
        else         r.skip_field(wt, fn)
        end
      end

      LogRecord.new(
        time_unix_nano: time_ns,
        observed_time_unix_nano: observed_ns,
        severity_number: severity_number,
        severity_text: severity_text,
        body: body,
        attributes: attributes,
        dropped_attributes_count: dropped_attrs,
        flags: flags,
        trace_id: trace_id,
        span_id: span_id,
        event_name: event_name,
      )
    end

    # ------------------------------------------------------------------
    # Private Helpers: Profiles (v0.31 encode + v0.31 & legacy decode)
    # ------------------------------------------------------------------

    private def encode_profiles_dictionary(w : ::Protobuf::FastWriterRef, dict : ProfilesDictionary) : Nil
      dict.mapping_table.each do |m|
        w.write_message(1) do
          w.write_uint64_field(1, m.memory_start)
          w.write_uint64_field(2, m.memory_limit)
          w.write_uint64_field(3, m.file_offset)
          w.write_int32_field(4, m.filename_strindex)
          w.write_packed_int32_field(5, m.attribute_indices)
        end
      end
      dict.location_table.each do |loc|
        w.write_message(2) do
          w.write_int32_field(1, loc.mapping_index)
          w.write_uint64_field(2, loc.address)
          loc.lines.each do |ln|
            w.write_message(3) do
              w.write_int32_field(1, ln.function_index)
              w.write_int64_field(2, ln.line)
              w.write_int64_field(3, ln.column)
            end
          end
          w.write_packed_int32_field(4, loc.attribute_indices)
        end
      end
      dict.function_table.each do |fn_entry|
        w.write_message(3) do
          w.write_int32_field(1, fn_entry.name_strindex)
          w.write_int32_field(2, fn_entry.system_name_strindex)
          w.write_int32_field(3, fn_entry.filename_strindex)
          w.write_int64_field(4, fn_entry.start_line)
        end
      end
      dict.link_table.each do |lk|
        w.write_message(4) do
          w.write_bytes_field(1, lk.trace_id)
          w.write_bytes_field(2, lk.span_id)
        end
      end
      dict.string_table.each do |s|
        w.write_string_field(5, s, emit_empty: true)
      end
      dict.attribute_table.each do |kvu|
        w.write_message(6) do
          w.write_int32_field(1, kvu.key_strindex)
          unless kvu.value.empty?
            w.write_message(2) { encode_any_value_body(w, kvu.value) }
          end
          w.write_int32_field(3, kvu.unit_strindex)
        end
      end
      dict.stack_table.each do |st|
        w.write_message(7) do
          w.write_packed_int32_field(1, st.location_indices)
        end
      end
    end

    private def decode_profiles_dictionary(r : ::Protobuf::SliceReader) : ProfilesDictionary
      mappings = [] of ProfileMapping
      locations = [] of ProfileLocation
      functions = [] of ProfileFunction
      links = [] of ProfileLink
      strings = [] of String
      raw_attrs = [] of {Int32, String?, AnyValue, Int32}
      stacks = [] of ProfileStack

      r.each_field do |fn, wt|
        case fn
        when 1 # mapping_table
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.mapping_table")
          ms = 0_u64
          ml = 0_u64
          fo = 0_u64
          fi = 0
          ai = [] of Int32
          mr = r.read_sub_reader
          mr.each_field do |mfn, mwt|
            case mfn
            when 1 then ms = mr.read_uint64
            when 2 then ml = mr.read_uint64
            when 3 then fo = mr.read_uint64
            when 4 then fi = mr.read_int32
            when 5 then mr.read_packed_int32s(mwt, into: ai)
            else        mr.skip_field(mwt, mfn)
            end
          end
          mappings << ProfileMapping.new(ms, ml, fo, fi, ai)
        when 2 # location_table
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.location_table")
          midx = 0
          addr = 0_u64
          lines = [] of ProfileLine
          ai = [] of Int32
          lr = r.read_sub_reader
          lr.each_field do |lfn, lwt|
            case lfn
            when 1 then midx = lr.read_int32
            when 2 then addr = lr.read_uint64
            when 3
              expect_wire_type(lwt, ::Protobuf::WIRE_LEN, "ProfileLocation.lines")
              fidx = 0
              ln = 0_i64
              col = 0_i64
              lnr = lr.read_sub_reader
              lnr.each_field do |lnfn, lnwt|
                case lnfn
                when 1 then fidx = lnr.read_int32
                when 2 then ln = lnr.read_int64
                when 3 then col = lnr.read_int64
                else        lnr.skip_field(lnwt, lnfn)
                end
              end
              lines << ProfileLine.new(fidx, ln, col)
            when 4 then lr.read_packed_int32s(lwt, into: ai)
            else        lr.skip_field(lwt, lfn)
            end
          end
          locations << ProfileLocation.new(midx, addr, lines, ai)
        when 3 # function_table
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.function_table")
          ni = 0
          si = 0
          fi = 0
          sl = 0_i64
          fr = r.read_sub_reader
          fr.each_field do |ffn, fwt|
            case ffn
            when 1 then ni = fr.read_int32
            when 2 then si = fr.read_int32
            when 3 then fi = fr.read_int32
            when 4 then sl = fr.read_int64
            else        fr.skip_field(fwt, ffn)
            end
          end
          functions << ProfileFunction.new(ni, si, fi, sl)
        when 4 # link_table
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.link_table")
          tid = Bytes.empty
          sid = Bytes.empty
          lkr = r.read_sub_reader
          lkr.each_field do |lkfn, lkwt|
            case lkfn
            when 1 then tid = lkr.read_bytes
            when 2 then sid = lkr.read_bytes
            else        lkr.skip_field(lkwt, lkfn)
            end
          end
          links << ProfileLink.new(tid, sid)
        when 5 # string_table
          strings << r.read_string
        when 6 # attribute_table (v0.31 KeyValueAndUnit OR legacy KeyValue)
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.attribute_table")
          key_idx = 0
          legacy_key : String? = nil
          val = AnyValue.new
          unit_idx = 0
          ar = r.read_sub_reader
          ar.each_field do |afn, awt|
            case afn
            when 1
              if awt == ::Protobuf::WIRE_LEN
                legacy_key = ar.read_string
              else
                key_idx = ar.read_int32
              end
            when 2
              expect_wire_type(awt, ::Protobuf::WIRE_LEN, "KeyValueAndUnit.value")
              val = decode_any_value(ar.read_sub_reader)
            when 3 then unit_idx = ar.read_int32
            else        ar.skip_field(awt, afn)
            end
          end
          raw_attrs << {key_idx, legacy_key, val, unit_idx}
        when 7 # stack_table (v0.31+)
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ProfilesDictionary.stack_table")
          locs = [] of Int32
          sr = r.read_sub_reader
          sr.each_field do |sfn, swt|
            if sfn == 1
              sr.read_packed_int32s(swt, into: locs)
            else
              sr.skip_field(swt, sfn)
            end
          end
          stacks << ProfileStack.new(locs)
        else
          r.skip_field(wt, fn)
        end
      end

      # Resolve any legacy inline-string KeyValue entries by interning into string_table.
      attributes = Array(KeyValueAndUnit).new(raw_attrs.size)
      raw_attrs.each do |(key_idx, legacy_key, val, unit_idx)|
        resolved_idx = if lk = legacy_key
                         intern_profile_string(strings, lk)
                       else
                         key_idx
                       end
        attributes << KeyValueAndUnit.new(resolved_idx, val, unit_idx)
      end

      ProfilesDictionary.new(mappings, locations, functions, links, strings, attributes, stacks)
    end

    private def intern_profile_string(strings : Array(String), value : String) : Int32
      strings << "" if strings.empty?
      return 0 if value.empty?
      if existing = strings.index(value)
        return existing
      end
      idx = strings.size
      strings << value
      idx
    end

    private def encode_value_type(w : ::Protobuf::FastWriterRef, vt : ProfileValueType) : Nil
      w.write_int32_field(1, vt.type_strindex)
      w.write_int32_field(2, vt.unit_strindex)
      w.write_int32_field(3, vt.aggregation_temporality.value)
    end

    private def decode_value_type(r : ::Protobuf::SliceReader) : ProfileValueType
      ti = 0
      ui = 0
      temp = AggregationTemporality::Unspecified
      r.each_field do |fn, wt|
        case fn
        when 1 then ti = r.read_int32
        when 2 then ui = r.read_int32
        when 3 then temp = AggregationTemporality.from_value?(r.read_int32) || AggregationTemporality::Unspecified
        else        r.skip_field(wt, fn)
        end
      end
      ProfileValueType.new(ti, ui, temp)
    end

    private def encode_resource_profiles(w : ::Protobuf::FastWriterRef, rp : ResourceProfiles) : Nil
      if res = rp.resource
        w.write_message(1) { encode_resource(w, res) }
      end
      rp.scope_profiles.each do |sp|
        w.write_message(2, 2) { encode_scope_profiles(w, sp) }
      end
      w.write_string_field(3, rp.schema_url)
    end

    private def decode_resource_profiles(
      r : ::Protobuf::SliceReader,
      has_stack_table : Bool,
      stack_table : Array(ProfileStack),
    ) : ResourceProfiles
      resource : Resource? = nil
      scope_profiles = [] of ScopeProfiles
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceProfiles.resource")
          resource = decode_resource(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ResourceProfiles.scope_profiles")
          scope_profiles << decode_scope_profiles(r.read_sub_reader, has_stack_table, stack_table)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ResourceProfiles.new(resource, scope_profiles, schema_url)
    end

    private def encode_scope_profiles(w : ::Protobuf::FastWriterRef, sp : ScopeProfiles) : Nil
      if sc = sp.scope
        w.write_message(1) { encode_scope(w, sc) }
      end
      sp.profiles.each do |prof|
        w.write_message(2, 2) { encode_profile(w, prof) }
      end
      w.write_string_field(3, sp.schema_url)
    end

    private def decode_scope_profiles(
      r : ::Protobuf::SliceReader,
      has_stack_table : Bool,
      stack_table : Array(ProfileStack),
    ) : ScopeProfiles
      scope : InstrumentationScope? = nil
      profiles = [] of Profile
      schema_url = ""
      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeProfiles.scope")
          scope = decode_scope(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "ScopeProfiles.profiles")
          profiles << decode_profile(r.read_sub_reader, has_stack_table, stack_table)
        when 3 then schema_url = r.read_string
        else        r.skip_field(wt, fn)
        end
      end
      ScopeProfiles.new(scope, profiles, schema_url)
    end

    private def encode_profile(w : ::Protobuf::FastWriterRef, prof : Profile) : Nil
      prof.sample_types.each do |vt|
        w.write_message(1) { encode_value_type(w, vt) }
      end
      prof.samples.each do |samp|
        w.write_message(2) { encode_profile_sample(w, samp) }
      end
      w.write_fixed64_field(3, prof.time_unix_nano)
      w.write_uint64_field(4, prof.duration_nano)
      if pt = prof.period_type
        w.write_message(5) { encode_value_type(w, pt) }
      end
      w.write_int64_field(6, prof.period)
      w.write_bytes_field(8, prof.profile_id)
      w.write_uint32_field(9, prof.dropped_attributes_count)
      w.write_string_field(10, prof.original_payload_format)
      w.write_bytes_field(11, prof.original_payload)
      w.write_packed_int32_field(12, prof.attribute_indices)
    end

    private def encode_profile_sample(w : ::Protobuf::FastWriterRef, samp : ProfileSample) : Nil
      w.write_int32_field(1, samp.stack_index)
      w.write_packed_int64_field(2, samp.values)
      w.write_packed_int32_field(3, samp.attribute_indices)
      w.write_int32_field(4, samp.link_index)
      w.write_packed_fixed64_field(5, samp.timestamps_unix_nano)
    end

    private def decode_profile(
      r : ::Protobuf::SliceReader,
      has_stack_table : Bool,
      stack_table : Array(ProfileStack),
    ) : Profile
      sample_types = [] of ProfileValueType
      sample_blobs = [] of Bytes
      legacy_loc_indices = [] of Int32
      time_unix_nano = 0_u64
      duration_nano = 0_u64
      period_type : ProfileValueType? = nil
      period = 0_i64
      profile_id = Bytes.empty
      dropped_attrs = 0_u32
      original_payload_format = ""
      original_payload = Bytes.empty
      attr_indices = [] of Int32

      saw_v031 = has_stack_table
      saw_legacy = false

      r.each_field do |fn, wt|
        case fn
        when 1
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Profile.sample_type")
          sample_types << decode_value_type(r.read_sub_reader)
        when 2
          expect_wire_type(wt, ::Protobuf::WIRE_LEN, "Profile.samples")
          sample_blobs << r.read_slice
        when 3
          if wt == ::Protobuf::WIRE_FIXED64
            time_unix_nano = r.read_fixed64
            saw_v031 = true
          else
            r.read_packed_int32s(wt, into: legacy_loc_indices)
            saw_legacy = true
          end
        when 4
          if saw_v031 && !saw_legacy
            duration_nano = r.read_uint64
          elsif wt == ::Protobuf::WIRE_FIXED64
            time_unix_nano = r.read_fixed64
          else
            # Ambiguous only if neither field 3 nor stack_table was seen yet.
            # In v0.31, field 4 is duration_nano; in legacy, field 4 is time_nanos.
            if saw_legacy
              time_unix_nano = r.read_uint64
            else
              duration_nano = r.read_uint64
            end
          end
        when 5
          if wt == ::Protobuf::WIRE_LEN
            period_type = decode_value_type(r.read_sub_reader)
            saw_v031 = true
          else
            duration_nano = r.read_uint64
            saw_legacy = true
          end
        when 6
          if wt == ::Protobuf::WIRE_LEN
            period_type = decode_value_type(r.read_sub_reader)
            saw_legacy = true
          else
            period = r.read_int64
          end
        when 7
          if wt == ::Protobuf::WIRE_LEN || saw_v031
            r.skip_field(wt, fn)
          else
            period = r.read_int64
            saw_legacy = true
          end
        when 8
          if wt == ::Protobuf::WIRE_LEN && !saw_legacy
            profile_id = r.read_bytes
          else
            r.skip_field(wt, fn)
          end
        when 9
          if !saw_legacy
            dropped_attrs = r.read_uint32
          else
            r.skip_field(wt, fn)
          end
        when 10
          if saw_legacy
            profile_id = r.read_bytes
          else
            original_payload_format = r.read_string
          end
        when 11
          if saw_legacy
            dropped_attrs = r.read_uint32
          else
            original_payload = r.read_bytes
          end
        when 12
          if saw_legacy
            original_payload_format = r.read_string
          else
            r.read_packed_int32s(wt, into: attr_indices)
          end
        when 13
          if saw_legacy
            original_payload = r.read_bytes
          else
            r.skip_field(wt, fn)
          end
        when 14
          r.read_packed_int32s(wt, into: attr_indices)
          saw_legacy = true
        else
          r.skip_field(wt, fn)
        end
      end

      use_v031_samples = saw_v031 && !saw_legacy
      samples = Array(ProfileSample).new(sample_blobs.size)
      sample_blobs.each do |sb|
        samples << decode_profile_sample(
          ::Protobuf::SliceReader.new(sb),
          use_v031_samples,
          legacy_loc_indices,
          stack_table,
        )
      end

      Profile.new(
        sample_types: sample_types,
        samples: samples,
        time_unix_nano: time_unix_nano,
        duration_nano: duration_nano,
        period_type: period_type,
        period: period,
        profile_id: profile_id,
        dropped_attributes_count: dropped_attrs,
        original_payload_format: original_payload_format,
        original_payload: original_payload,
        attribute_indices: attr_indices,
      )
    end

    private def decode_profile_sample(
      r : ::Protobuf::SliceReader,
      v031 : Bool,
      legacy_loc_indices : Array(Int32),
      stack_table : Array(ProfileStack),
    ) : ProfileSample
      if v031
        stack_index = 0
        values = [] of Int64
        attr_indices = [] of Int32
        link_index = 0
        timestamps = [] of UInt64

        r.each_field do |fn, wt|
          case fn
          when 1 then stack_index = r.read_int32
          when 2 then r.read_packed_int64s(wt, into: values)
          when 3 then r.read_packed_int32s(wt, into: attr_indices)
          when 4 then link_index = r.read_int32
          when 5
            if wt == ::Protobuf::WIRE_LEN || wt == ::Protobuf::WIRE_FIXED64
              r.read_packed_fixed64s(wt, into: timestamps)
            else
              timestamps << r.read_uint64
            end
          else
            r.skip_field(wt, fn)
          end
        end

        ProfileSample.new(stack_index, values, attr_indices, link_index, timestamps)
      else
        loc_start = 0
        loc_len = 0
        direct_locs = [] of Int32
        values = [] of Int64
        attr_indices = [] of Int32
        link_index = 0
        timestamps = [] of UInt64

        r.each_field do |fn, wt|
          case fn
          when 1
            if wt == ::Protobuf::WIRE_LEN
              r.read_packed_int32s(wt, into: direct_locs)
            else
              v = r.read_int32
              loc_start = v
              direct_locs << v
            end
          when 2 then loc_len = r.read_int32
          when 3 then r.read_packed_int64s(wt, into: values)
          when 4 then r.read_packed_int32s(wt, into: attr_indices)
          when 5 then link_index = r.read_int32
          when 6
            if wt == ::Protobuf::WIRE_FIXED64
              timestamps << r.read_fixed64
            else
              r.read_packed_uint64s(wt, into: timestamps)
            end
          else
            r.skip_field(wt, fn)
          end
        end

        resolved_locs = if loc_len > 0 && !legacy_loc_indices.empty?
                          slice_end = Math.min(loc_start + loc_len, legacy_loc_indices.size)
                          loc_start < slice_end ? legacy_loc_indices[loc_start...slice_end] : [] of Int32
                        elsif direct_locs.size > 1
                          direct_locs
                        elsif loc_len == 0 && legacy_loc_indices.empty? && !direct_locs.empty? && direct_locs[0] > 0
                          direct_locs
                        else
                          [] of Int32
                        end

        stack_index = 0
        unless resolved_locs.empty?
          stack_table << ProfileStack.new if stack_table.empty?
          stack_index = stack_table.size
          stack_table << ProfileStack.new(resolved_locs)
        end

        ProfileSample.new(stack_index, values, attr_indices, link_index, timestamps)
      end
    end
  end
end
